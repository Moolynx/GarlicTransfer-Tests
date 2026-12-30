import os, re, shutil
R = '/home/claude/garlictransfer-ios'
U = '/home/claude/uitest'
def rd(p): return open(R + p, encoding='utf-8').read()
def wr(p, s): open(R + p, 'w', encoding='utf-8').write(s)
def sub(s, a, b, count=1):
    assert s.count(a) >= 1, a[:120]
    assert count == 0 or s.count(a) == count, f'{s.count(a)}x {a[:120]}'
    return s.replace(a, b)
for f in ('UICheckSeed.swift', 'UICheck.swift', 'chain/Chain.swift'): shutil.copy(f'{U}/{f}', R + '/App/' + f.split('/')[-1])
wr('/App/FakePS5.swift', sub(rd('/Tests/GarlicCoreTests/FakePS5.swift'), 'import XCTest\n', '').replace('LinkWait(20)', 'LinkWait(300)').replace('                var wait = LinkWait(10)\n                let mine', '                var wait = LinkWait(300)\n                let mine'))
os.makedirs(R + '/TouchCheck', exist_ok=True); shutil.copy(U + '/TouchCheck.swift', R + '/TouchCheck/TouchCheck.swift')
shutil.copy(U + '/chain/server.py', R + '/TouchCheck/server.py')

s = rd('/Sources/GarlicCore/Service/GarlicSaves.swift')
wr('/Sources/GarlicCore/Service/GarlicSaves.swift', sub(s, 'URL(string: "https://garlicsaves.com")!', 'URL(string: "http://127.0.0.1:8099")!'))
s = rd('/Sources/GarlicCore/Files/CloudFile.swift')
wr('/Sources/GarlicCore/Files/CloudFile.swift', sub(s, 'part = 32 * 1024 * 1024', 'part = 4 * 1024 * 1024'))
s = rd('/App/Secrets.swift')
s = sub(s, '    static func load() -> SignIn? { ', '    static func load() -> SignIn? { UICheckSeed.active ? (UICheckSeed.screen == "start" ? nil : Chain.signIn) : ')
s = sub(s, '    static func load(_ host: String) -> Data? {\n', '    static func load(_ host: String) -> Data? {\n        if UICheckSeed.active { return UICheckSeed.screen == "start" ? nil : Data((0..<32).map { UInt8($0) }) }\n')
s = sub(s, '        lock.withLock {\n            let host = host.lowercased()\n', '        return lock.withLock { () -> Data? in\n            let host = host.lowercased()\n')
wr('/App/Secrets.swift', s)

p = '/App/PS5Transfers.swift'; s = rd(p)
V = '    static func meet(' in s
P = '    static func meet(' if V else '    private static func meet('
s = sub(s, P + '_ console: NearbyPS5) async throws -> Place {\n', P + '_ console: NearbyPS5) async throws -> Place {\n        if Chain.on { return try Chain.getting() }\n')
a = s.index('static func sendSaves('); b = s.index('else { place = try await meet(console) }', a)
s = s[:b] + 'else if Chain.on { place = try Chain.sending() } ' + s[b:]
if V: s = sub(s, 'let place = try await meet(console), doors = LinkPorch(', 'let place = try await Chain.on ? Chain.sending() : meet(console), doors = LinkPorch(')
if V: s = sub(s, 'var stands: Bool { ', 'var stands: Bool { Chain.on || ')
s = sub(s, '        var only: UInt32?\n', '        if UICheckSeed.active { return UICheckSeed.screen == "start" ? [] : [Chain.on ? Chain.console : UICheckSeed.console] }\n        var only: UInt32?\n')
wr(p, s)

p = '/App/WorkProgressStore.swift'; s = rd(p)
wr(p, sub(s, 'private(set) var traces', 'var traces'))
p = '/App/Model/Model.swift'; s = rd(p)
s = sub(s, '        try? Disk.makeFolder(home)\n', '        if UICheckSeed.active { do { try UICheckSeed.write(home, files.urls(for: .documentDirectory, in: .userDomainMask)[0]) } catch { Chain.note("WRONG seed \\(error)") } }\n        try? Disk.makeFolder(home)\n')
s = sub(s, '        library.load(from: home)\n', '        library.load(from: home)\n        UICheckSeed.animate(workProgress)\n')
wr(p, s)
p = '/App/Model/ModelConsoles.swift'; s = rd(p)
s = sub(s, '    var knowsPS5: Bool { ', '    var knowsPS5: Bool { (UICheckSeed.active && !Chain.on) || ')
s = s.replace('(UICheckSeed.active && !Chain.on) || selectedConsole.map { PS5Memory.exists($0.host, in: ps5Folder) } ?? false }', '(UICheckSeed.active && !Chain.on) || (selectedConsole.map { PS5Memory.exists($0.host, in: ps5Folder) } ?? false) }')
wr(p, s)
p = '/App/CommunityPage.swift'; s = rd(p)
s = sub(s, 'try await model.garlic.communitySaves(title:next,firstPageOnly:true).count', 'try await (UICheckSeed.pretends ? UICheckSeed.shared(next) : model.garlic.communitySaves(title:next,firstPageOnly:true)).count')
s = sub(s, 'try await model.garlic.communitySaves(title:value)', 'try await UICheckSeed.pretends ? UICheckSeed.shared(value) : model.garlic.communitySaves(title:value)')
s = sub(s, '                try await model.garlic.downloadCommunitySave(save,to:zip)', '                if UICheckSeed.pretends {try await UICheckSeed.slowly {self?.arrived=$0};try UICheckSeed.sharedZIP(zip,save.titleID)} else {try await model.garlic.downloadCommunitySave(save,to:zip)')
s = sub(s, 'try? await model.garlic.communitySaveSize(save)', 'try? await (UICheckSeed.pretends ? UICheckSeed.sizes[save.id] : model.garlic.communitySaveSize(save))')
i = s.index('try await model.garlic.downloadCommunitySave(save,to:zip)'); j = i; depth = 0; k = s.index('{', i); depth = 0
while True:
    if s[k] == '{': depth += 1
    if s[k] == '}':
        depth -= 1
        if depth == 0: break
    k += 1
s = s[:k + 1] + '}' + s[k + 1:]
wr(p, s)

open(R + '/App/Resources/PS5Regions.tsv', 'a', encoding='utf-8').write('\nPPSA12345\t99999999\tUS\tUnknown Game\nPPSA12346\t99999999\tEU\tUnknown Game\n')
p = '/App/AppShell.swift'; s = rd(p)
s = sub(s, '@main struct GarlicTransferApp: App {\n', '@main struct GarlicTransferApp: App {\n    @UIApplicationDelegateAdaptor(UICheckDelegate.self) private var uiCheckDelegate\n')
s = sub(s, '    // MARK: Body\n', '''    private func prepareUICheck() async {
        guard UICheckSeed.active else { return }
        let kcd = "PPSA21705", screen = UICheckSeed.screen
        if screen == "start" { try? await Task.sleep(nanoseconds: 1_500_000_000); if ProcessInfo.processInfo.arguments.contains("-uiGet") { open(.get) }; return }
        if Chain.on {
            model.selectedConsole = Chain.console
            if screen == "import" {
                var bytes = Data(count: 1_048_576); bytes[0] = 2; bytes.replaceSubrange(0x800..<0x808, with: Data("pfsSKKey".utf8))
                let file = FileManager.default.temporaryDirectory.appendingPathComponent("sdimg_playline7"); try? bytes.write(to: file)
                try? await Task.sleep(nanoseconds: 3_000_000_000); model.importPicked([file])
            }
            return
        }
        model.selectedConsole = UICheckSeed.console
        let onGame = ["game", "connected", "connectedwork", "trouble", "restore", "restoreplain", "gameold", "problem", "send", "sendnow", "sendold", "getting", "work", "worked", "failed", "paused", "steps", "sending", "sent", "stepsmany", "sendingmany", "region", "delete", "facts", "editor", "encrypt", "finished"]
        let settings: [String: SettingsPage] = ["settings": .appearance, "garlic": .garlicSaves, "accounts": .accounts, "console": .console, "storage": .storage, "oldcopies": .storage, "about": .about, "background": .background]
        let deep: [String: SettingsPage] = ["themes": .themes, "custom": .customTheme, "textsize": .textSize, "icons": .appIcon, "credits": .credits, "legal": .legal, "privacy": .document(.privacy), "terms": .document(.terms), "findid": .findAccountID]
        if onGame.contains(screen) { page = .game(kcd) }
        if screen == "community" { page = .community }
        model.knownGames[UICheckSeed.console.host] = [kcd, "PPSA21564", "PPSA14251"]
        if model.consoleUsers.isEmpty { model.consoleUsers = [PS5User(id: "0x1a2b3c4d", name: "Player One", uuid: nil, account: "81985529216486895")!] }\n        if ProcessInfo.processInfo.arguments.contains("-twoUsers") { model.consoleUsers.append(PS5User(id: "0x2b3c4d5e", name: "Guest", uuid: nil, account: "1311768467463790320")!) }
        if screen == "activity" { open(.activity) }
        if screen == "logpage" { page = .log }
        if screen == "exporting" || screen == "importing" {
            let out = screen == "exporting"
            model.localJob.begin(LocalJob(kind: out ? .exporting : .importing, name: out ? "Kingdom Come: Deliverance II" : "KCD2 saves.zip", about: out ? "4 saves, 2 GB" : "1.4 GB", game: out ? kcd : nil,
                rows: out ? [.init(id: 0, title: "Kuttenberg, main quest", bytes: 522_190_848), .init(id: 1, title: "Before Trosky", bytes: 531_628_032), .init(id: 2, title: "Playline 2", bytes: 525_336_576), .init(id: 3, title: "Playline 3", bytes: 536_870_912)]
                    : [.init(id: 0, title: "Copying from Files", bytes: 1_503_238_553), .init(id: 1, title: "Unpacking"), .init(id: 2, title: "Checking the saves")]))
            let meter = model.localJob.meter(); _ = meter(out ? 1_260_000_000 : 850_000_000)
        }
        if let next = settings[screen] { openSettings(next) }
        if let next = deep[screen] { openSettings(next.home); settingsPath = next.path }
        if ProcessInfo.processInfo.arguments.contains("-otherFolder") { GameRegions.shared.learn([kcd: "PPSA20539"]) }
        await UICheckSeed.edit(model)
        let saves = model.librarySaves()
        func edited() -> SaveEntry? { model.gameEntries().first { $0.id == kcd }?.tops.first { $0.edited != nil } }
        func pause() async { try? await Task.sleep(nanoseconds: 900_000_000) }
        switch screen {
        case "problem": model.uiCheckProblem()
        case "finished": model.finishedWork = FinishedWork(operation: .decrypt, saves: Set(saves.filter { $0.kind == .decrypted && $0.gameID == kcd }.map(\\.id).prefix(1)))
        case "send": send(SendChoice(kcd))
        case "sendmany": var many = SendChoice(); many.games = [kcd, "PPSA14251"]; send(many)
        case "setup": open(.setup)
        case "select", "selectlist": NotificationCenter.default.post(name: .init("uiSelect"), object: nil)
        case "sendnow", "sendold":
            if let game = model.gameEntries().first(where: { $0.id == kcd }), let version = (screen == "sendnow" ? game.current.last : game.earlier.first) { send(SendChoice(version)) }
        case "work", "getting":
            model.uiCheckWork()
            if screen == "work" { open(.work) } else { if let version = model.gameEntries().first(where: { $0.id == kcd })?.current.last { send(SendChoice(version)) } }
        case "worked", "failed":
            model.workRun = WorkRun(operation: .decrypt, items: model.line.batch(.decrypt).map(\\.id)); open(.work)
        case "steps", "sending", "sent", "stepsmany", "sendingmany":
            choice = SendChoice(kcd); lastKind = .send; model.uiCheckTransfer(screen); open(.send)
        case "waitbar", "bar": lastKind = screen == "bar" ? .get : .send; model.uiCheckTransfer(screen)
        case "connecting", "power", "pick", "pickcovers", "pickmore", "copying", "closing", "arrived", "getproblem", "connect":
            lastKind = .get; model.uiCheckTransfer(screen); open(.get)
        case "dashboard": await pause(); dashboard = true
        case "connected", "connectedwork":
            lastKind = .get; model.uiCheckTransfer("pickmore")
            if screen == "connectedwork" { model.uiCheckWork(coming: true); await pause(); open(.work) }
        case "trouble": model.uiCheckTrouble(); open(.work)
        case "accounts": model.uiCheckGames()
        case "restore", "restoreplain":
            if screen == "restore", let version = model.gameEntries().first(where: { $0.id == kcd })?.versions.first(where: { $0.entries.contains { $0.edited != nil } }) {
                model.backUpNow(version) { _ in }
                while model.busy { await pause() }
            }
            open(.backups(kcd))
        case "region": open(.region)
        case "delete": if let entry = edited() { question = model.question(deleting: entry) }
        case "facts": if let entry = edited() { open(.facts(entry)) }
        case "editor": if let save = saves.first(where: { $0.kind == .decrypted && $0.slot == "sdimg_playline0" }) { editing = EditorRequest(copy: save.id, path: "playline0.whs", title: model.title(of: save)) }
        case "encrypt": open(.account(HandoffDraft(operation: .encrypt, scopedIDs: Set(saves.filter { $0.kind == .decrypted && $0.slot.contains("playline") }.map(\\.id)), thenUpload: true)))
        case "resign": resign()
        case "communitysave":
            page = .community
            community.open(kcd, model: model); await pause()
            if let first = community.saves.first { community.chosen = first }
        default: break
        }
    }

    // MARK: Body
''')
s = sub(s, '        AnyView(pages)\n', '        AnyView(pages.task { await prepareUICheck() })\n')
wr(p, s)
p = '/App/Looks.swift'; s = rd(p)
wr(p, sub(s, '    static func load() -> Looks { ', '    static func load() -> Looks { if ProcessInfo.processInfo.arguments.contains("-light") { var light = Looks(); light.mode = .light; return light }; return '))
p = '/App/AppShell.swift'; s = rd(p)
s = sub(s, '        AnyView(pages.task { await prepareUICheck() })\n', '        AnyView(pages.frame(maxWidth: ProcessInfo.processInfo.arguments.contains("-narrow") ? 375 : .infinity).task { await prepareUICheck() })\n')
wr(p, s)
p = '/App/PullToRefresh.swift'; s = rd(p)
s = sub(s, '            scroll.contentOffset.y = goal\n', '            if UICheckSeed.active { Chain.note("list at \\(scroll.contentOffset.y), goes to \\(goal)") }\n            scroll.contentOffset.y = goal\n')
s = sub(s, '        let covers = stage == .covers\n', '        let covers = stage == .covers\n        if UICheckSeed.active { Chain.note("pulled, covers: \\(covers)") }\n')
s = sub(s, '    @Published private(set) var stage = Stage.idle\n', '    @Published private(set) var stage = Stage.idle { didSet { if UICheckSeed.active { Chain.note("stage \\(stage)") } } }\n')
wr(p, s)
p = '/App/GamesPage.swift'; s = rd(p)
s = sub(s, '        .task {await regions.read()}\n', '''        .task {await regions.read()}
        .onReceive(NotificationCenter.default.publisher(for:.init("uiSelect"))) {_ in picking=true;picked=Set(all.filter{["PPSA21705","PPSA14251"].contains($0.id)}.flatMap(\\.tops).map(\\.id))}
''')
wr(p, s)
p = '/App/FakePS5.swift'; s = rd(p)
wr(p, sub(s, 'for file in files {', 'for file in files where file.path.contains(entry == 45 ? "PPSA99999" : "PPSA12345") {'))
p = '/App/UploadWindow.swift'; s = rd(p)
wr(p, sub(s, '    @State private var preparing = false\n', '    @State private var preparing = UICheckSeed.screen == "getting"\n'))
p = '/App/PS5Windows.swift'; s = rd(p)
wr(p, sub(s, '.modifier(WindowSize(wide: model.getPhase == .choosing))', '.modifier(WindowSize(wide: model.getPhase == .choosing))\n        .task { if UICheckSeed.active, !Chain.on { asList = UICheckSeed.screen != "pickcovers"; try? await Task.sleep(nanoseconds: 1_000_000_000); if picked.isEmpty, UICheckSeed.screen != "pick" { picked = [1, 2] } } }'))
p = '/App/RegionWindow.swift'; s = rd(p)
wr(p, sub(s, '.task {await check.run();pickVersion()}', '.task {if !UICheckSeed.active {await check.run()};pickVersion()}'))
p = '/App/SaveEditor.swift'; s = rd(p)
wr(p, sub(s, '        .task {await load(editor.copy,editor.path,editor.title)}\n', '''        .task {
            await load(editor.copy,editor.path,editor.title)
            guard UICheckSeed.active,!Chain.on else{return}
            editor.query="12,450";editor.search()
        }
'''))
p = '/project.yml'; s = rd(p)
s = sub(s, '        UILaunchScreen: {}\n', '        UILaunchScreen: {}\n        UIRequiresFullScreen: true\n        NSAppTransportSecurity: {NSAllowsArbitraryLoads: true}\n')
s = re.sub(r'UISupportedInterfaceOrientations: \[.*\]', 'UISupportedInterfaceOrientations: [UIInterfaceOrientationPortrait, UIInterfaceOrientationLandscapeRight, UIInterfaceOrientationLandscapeLeft]', s)
s += '''
  TouchCheck:
    type: bundle.ui-testing
    platform: iOS
    sources: [{path: TouchCheck, excludes: ['*.py', '*.txt']}]
    dependencies:
      - target: GarlicTransfer
    settings:
      base:
        TEST_TARGET_NAME: GarlicTransfer
        PRODUCT_BUNDLE_IDENTIFIER: com.moolynx.garlictransfer.touchcheck
        GENERATE_INFOPLIST_FILE: YES
        SWIFT_VERSION: '5.0'
        TARGETED_DEVICE_FAMILY: '1,2'
        CODE_SIGN_IDENTITY: '-'
schemes:
  GarlicTransfer:
    build:
      targets:
        GarlicTransfer: all
  TouchCheck:
    build:
      targets:
        GarlicTransfer: all
        TouchCheck: [test]
    test:
      targets: [TouchCheck]
'''
wr(p, s)

# What the cloud and the windows do is told in the notes.
p = '/App/Model/ModelLog.swift'; s = rd(p)
wr(p, sub(s, '        logLines.append(line)\n', '        logLines.append(line)\n        if UICheckSeed.active, topic == "Cloud" || topic == "Work" || problem { Chain.note("log \\(topic): \\(words)") }\n'))
p = '/App/AppShell.swift'; s = rd(p)
wr(p, sub(s, '            .onChange(of: model.finishedWork) { _, work in\n', '            .onChange(of: window?.id) { _, id in if UICheckSeed.active { Chain.note("window \\(id ?? "none")") } }\n            .onChange(of: model.finishedWork) { _, work in\n'))
