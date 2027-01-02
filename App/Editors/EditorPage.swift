import SwiftUI
import GarlicCore

/// A save to look into and change.
struct EditorRequest: Identifiable {
    let id = UUID()
    let game: String
    /// The decrypted copy.
    let copy: UUID
    /// Nil opens the newest file.
    let path: String?
}

/// One file of a save: the controls of the game's editor, or every byte of it.
struct EditorPage: View {
    private enum Tab { case editor, advanced }
    @ObservedObject var model: Model
    @ObservedObject var library: SaveLibraryStore
    @ObservedObject var store: EditorStore
    let request: EditorRequest
    let look: PadLook
    /// Opens the upload window in place of the editor.
    let upload: (SendChoice) -> Void
    /// The save has to be encrypted before it can be exported, which the pages of the app show.
    let encrypt: (SaveEntry) -> Void
    let close: () -> Void
    @StateObject private var hex: EditorModel
    @StateObject private var session = EditorSession()
    @StateObject private var place = EditorPlace()
    @State private var info: EditorInfo?
    /// A box holds something that is not one of the changes yet.
    @State private var typed = false
    @State private var copy: UUID
    @State private var path = ""
    @State private var tab = Tab.editor
    @State private var ready = false
    /// Why the controls cannot be used for this file.
    @State private var refused: String?
    @State private var problem: String?
    @State private var question: AppQuestion?
    @State private var panel: EditorModel.Panel?
    @State private var choosing = false
    @State private var next: (@MainActor () -> Void)?
    /// The save was made by a version of the game the editor does not know, and somebody goes on anyway.
    @State private var warned = false
    @State private var width: CGFloat = 1194
    @State private var height: CGFloat = 834
    @State private var keyboard = false
    /// What was exported, for the share window.
    @State private var share: SaveExportRequest?

    init(model: Model, library: SaveLibraryStore, store: EditorStore, request: EditorRequest, look: PadLook, upload: @escaping (SendChoice) -> Void, encrypt: @escaping (SaveEntry) -> Void, close: @escaping () -> Void) {
        self.model = model
        self.library = library
        self.store = store
        self.request = request
        self.look = look
        self.upload = upload
        self.encrypt = encrypt
        self.close = close
        _copy = State(initialValue: request.copy)
        _hex = StateObject(wrappedValue: EditorModel(copy: request.copy))
    }
    private var padding: CGFloat { width < 700 ? 20 : 40 }
    private var roomy: Bool { width >= 1000 }

    // MARK: What is open

    private var game: GameEntries? { model.gameEntries().first { $0.id == request.game } }
    private func entry(_ copy: UUID) -> SaveEntry? { game?.entries.first { $0.editable?.id == copy } }
    private var file: SaveFile? { library.files[copy]?.first { $0.path == path } }
    private var name: String { path.split(separator: "/").last.map(String.init) ?? path }
    private var dirty: Bool { tab == .editor ? session.changes > 0 || typed : hex.bytes?.unsaved == true }
    /// The keyboard leaves less room, and the controls need it.
    private var tight: Bool { tab == .editor && keyboard && height < 560 }
    /// The keyboard belongs to the search in an open box. The page stays as it is below it. Otherwise the line the box hangs on could go, and the box with it.
    private var still: Bool { choosing || place.picks }

    private func address() async throws -> URL { try SaveFiles.url(path, in: try await model.shelves.folder(of: copy)) }
    /// The files of a save, once somebody has looked at its folder.
    private func files(_ copy: UUID) async -> [SaveFile] {
        model.listFiles(copy)
        for _ in 0..<200 where library.files[copy] == nil && !library.missing.contains(copy) { try? await Task.sleep(nanoseconds: 60_000_000) }
        return library.present(copy)
    }
    private func start() async {
        info = await store.open(request.game)
        await go(request.copy, request.path, tab: nil)
    }
    /// The editor on GitHub is newer than the one this save was opened with. As long as nothing was changed, the page goes on with it.
    private func renew() async {
        guard store.newer != nil, ready, !dirty, place.typing.owner == nil, question == nil, session.draft == nil else { return }
        store.takeNewer()
        place.path = []
        if tab == .editor {
            ready = false
            await show(.editor)
            ready = true
        } else {
            info = await store.prepare(request.game)
            refused = info == nil || info?.fits(name) == true ? nil : Self.other
        }
    }
    private static let other = "The editor of this game is not made for this file."
    /// Opens another file. Without a path it is the newest one of the save.
    private func go(_ copy: UUID, _ path: String?, tab wanted: Tab?) async {
        ready = false
        problem = nil
        let files = await files(copy), entry = entry(copy)
        guard let file = files.first(where: { $0.path == path }) ?? entry.flatMap({ store.newest(files, of: $0) }) ?? files.first else {
            problem = "The files of this save are missing."
            ready = true
            return
        }
        self.copy = copy
        self.path = file.path
        if let entry { store.look([(file, entry)], model: model) }
        await show(info?.fits(file.name) == true ? wanted ?? .editor : .advanced)
        ready = true
        await renew()
    }
    /// Reads the file again for one of the two tabs, because the other one may have changed it.
    private func show(_ next: Tab) async {
        panel = nil
        do {
            let url = try await address()
            refused = info == nil || info?.fits(name) == true ? nil : Self.other
            // It had to stop, or another game was open before, or there is a newer one.
            if next == .editor, let info = await store.prepare(request.game) ?? info {
                self.info = info
                let game = request.game
                await session.open(url, key: copy.uuidString + "|" + path, info: info, engine: store.engine) { [store] in await store.prepare(game) != nil }
                if case .closed(let words) = session.state { refused = words } else { tab = .editor; return }
            }
            tab = .advanced
            hex.open(url, copy: copy, path: path, title: entry(copy)?.title ?? name)
        } catch { problem = error.localizedDescription }
    }

    // MARK: Leaving and saving

    /// Asks first when something is not saved.
    private func leave(_ go: @escaping @MainActor () -> Void) {
        Task {
            if tab == .editor { await place.typing.settle() }
            guard dirty else { return go() }
            question = AppQuestion(title: "Save Your Changes?", message: "\(name) has changes that are not saved.", answers: [
                .init(title: "Save", detail: "You can still undo them later.") { save(go) },
                .init(title: "Don't Save", detail: "The changes are lost.", final: true) { if tab == .editor { session.drop() }; go() }])
        }
    }
    private func save(_ then: @escaping @MainActor () -> Void = {}) {
        guard tab == .editor else {
            guard hex.save() else { return }
            model.refreshLibrary()
            return then()
        }
        Task {
            // What is still in a box counts too.
            await place.typing.settle()
            guard session.notice == nil else { return }
            let write: @MainActor () -> Void = { Task { if await session.save(model) { then() } } }
            var reasons: [String] = []
            if !session.warning.isEmpty, !warned { reasons.append(session.warning + (session.warning.hasSuffix(".") ? "" : ".")) }
            let alarms = session.alarms
            if alarms > 0 { reasons.append(alarms == 1 ? "1 value is outside of what the game allows, or was never tried in the game." : "\(alarms) values are outside of what the game allows, or were never tried in the game.") }
            guard !reasons.isEmpty else { return write() }
            question = AppQuestion(title: "Save Anyway?", message: reasons.joined(separator: " ") + " The original from your PS5 stays as it is.", answers: [.init(title: "Save") { warned = true; write() }])
        }
    }
    /// The app ended before these were saved.
    private func offer(_ draft: EditorDraft) {
        question = AppQuestion(title: "Restore Unsaved Changes?", message: (draft.count == 1 ? "1 change to \(name) was" : "\(draft.count) changes to \(name) were") + " not saved when the app closed.", answers: [
            .init(title: "Restore", detail: "You can look at them before you save.") { Task { await session.takeDraft(true) } },
            .init(title: "Discard", detail: "The changes are lost.", final: true) { Task { await session.takeDraft(false) } }])
    }

    // MARK: Uploading and exporting

    /// The save with its edits, as long as they are not on the PS5.
    private var unsent: (entry: SaveEntry, version: GameVersion)? {
        guard !dirty, ready, problem == nil, let entry = entry(copy), entry.waiting, let version = game?.versions.first(where: { $0.entries.contains { $0.id == entry.id } }) else { return nil }
        return (entry, version)
    }
    private var exportLines: [PanelLine] {
        var lines = [PanelLine("Export This File", "", "doc") { leave { model.exportFile(path, of: copy) } }]
        // The save has the name its page has. It can have many files.
        if let entry = entry(copy) { lines.append(PanelLine("Export This Save", entry.title, "folder") { leave { question = model.exportQuestion(entry) { encrypt($0) } } }) }
        return lines
    }
    private func offerExport() {
        guard share == nil, question == nil, !model.readyExports.isEmpty else { return }
        let made = model.readyExports.removeFirst()
        model.sharedFolder = made.folder
        share = made
    }

    // MARK: Top

    private var back: some View {
        Button { leave(close) } label: {
            HStack(spacing: 7) {
                Image(systemName: "chevron.left").font(.system(size: 15, weight: .medium))
                // The hex editor has more buttons.
                if width >= 500 || tab == .editor { Text(verbatim: entry(copy)?.title ?? "Saves").font(.callout).lineLimit(1).truncationMode(.middle) }
            }.accessibilityElement(children: .ignore).accessibilityLabel(Text(verbatim: entry(copy)?.title ?? "Saves")).foregroundStyle(.secondary).padding(.trailing, 12).frame(minHeight: 44).contentShape(Rectangle())
        }.buttonStyle(.plain).hoverEffect(.highlight).keyboardShortcut("[", modifiers: .command)
    }
    private func half(_ title: LocalizedStringKey, _ value: Tab) -> some View {
        let off = value == .editor && refused != nil
        return Button { if tab != value { leave { Task { ready = false; await show(value); ready = true } } } } label: {
            Text(title).font(.subheadline.weight(.medium)).foregroundStyle(tab == value ? Color.primary : Color.secondary).opacity(off ? 0.5 : 1)
                .frame(maxWidth: .infinity, minHeight: 40).background { if tab == value { Capsule().fill(Color.primary.opacity(0.16)) } }.contentShape(Capsule())
        }.buttonStyle(.plain).disabled(off || !ready).accessibilityAddTraits(tab == value ? .isSelected : [])
    }
    private var tabs: some View { HStack(spacing: 0) { half("Editor", .editor); half("Advanced", .advanced) }.padding(3).background(Capsule().fill(look.raised)).animation(Motion.come, value: tab) }
    /// GarlicSaves works on this save, so it stays as it is.
    private var locked: Bool { model.isLocked(copy) }
    private var saveWords: LocalizedStringKey {
        guard tab == .editor, session.changes > 0, width >= 700 else { return "Save" }
        return session.changes == 1 ? "Save 1 Change" : "Save \(session.changes) Changes"
    }
    private func step(forward: Bool) { Task { await place.typing.settle(); await session.undo(forward: forward) } }
    /// Undo and Redo are only there when there is something for them to do. Save is, too. Once everything is saved, the upload takes its place.
    private var buttons: some View {
        let undo = session.sheet?.undo ?? 0, redo = session.sheet?.redo ?? 0
        return HStack(spacing: width < 500 ? 4 : 10) {
            if tab == .editor {
                if undo > 0 || redo > 0 || dirty {
                    HStack(spacing: 18) {
                        PillButton(title: "Undo", look: look, style: .plain) { step(forward: false) }.keyboardShortcut("z", modifiers: .command).disabled(undo == 0 && !typed)
                        PillButton(title: "Redo", look: look, style: .plain) { step(forward: true) }.keyboardShortcut("z", modifiers: [.command, .shift]).disabled(redo == 0)
                    }.padding(.trailing, 6)
                }
            } else {
                if width - 2 * padding < HexEditor.room {
                    IconButton(symbol: "number", name: "Value") { panel = panel == .value ? nil : .value }
                    IconButton(symbol: "magnifyingglass", name: "Search") { panel = panel == .search ? nil : .search }
                }
                if hex.bytes?.canUndo == true || hex.bytes?.canRedo == true {
                    HStack(spacing: 18) {
                        PillButton(title: "Undo", look: look, style: .plain) { hex.undo() }.keyboardShortcut("z", modifiers: .command).disabled(hex.bytes?.canUndo != true)
                        PillButton(title: "Redo", look: look, style: .plain) { hex.redo() }.keyboardShortcut("z", modifiers: [.command, .shift]).disabled(hex.bytes?.canRedo != true)
                    }.padding(.trailing, 6)
                }
            }
            if dirty { PillButton(title: saveWords, look: look, style: .filled) { save() }.keyboardShortcut("s", modifiers: .command).disabled(locked || session.working) }
            else if let unsent { PillButton(title: "Upload to PS5", look: look, style: .filled) { upload(model.sending(unsent.entry, unsent.version)) } }
            PanelButton(look: look, lines: { exportLines }) { open in
                ZStack {
                    if model.offering > 0 { ProgressView() } else { Image(systemName: "square.and.arrow.up").font(.system(size: 17)).foregroundStyle(.secondary) }
                }.frame(width: 44, height: 44).background(Circle().fill(open ? look.soft : .clear)).contentShape(Circle()).accessibilityLabel(Text("Export"))
            }.disabled(!ready || problem != nil || model.offering > 0).padding(.trailing, -8)
        }.comes(dirty).comes(unsent == nil)
    }
    private var top: some View {
        VStack(spacing: 10) {
            ZStack {
                HStack(spacing: 10) { back; Spacer(minLength: 8); buttons.fixedSize().layoutPriority(1) }
                if info != nil, roomy { tabs.frame(width: 300) }
            }
            if info != nil, !roomy { tabs }
        }
    }

    // MARK: The file

    private var about: String {
        let summary = file.flatMap { file in entry(copy).flatMap { store.summary(file, of: $0) } }
        var parts = [summary?.detail ?? "", summary == nil ? "" : name, file.map { model.size($0.bytes) } ?? ""]
        if let date = file?.date { parts.append("saved " + model.when(date, inside: true)) }
        return parts.filter { !$0.isEmpty }.joined(separator: ", ")
    }
    private var title: String { file.flatMap { file in entry(copy).flatMap { store.summary(file, of: $0)?.name } } ?? name }
    private var box: some View {
        Button { choosing = true } label: {
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: title.isEmpty ? " " : title).font(.headline).lineLimit(1).truncationMode(.middle)
                    Text(verbatim: about.isEmpty ? " " : about).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.down").font(.system(size: 13, weight: .semibold)).foregroundStyle(.secondary).accessibilityHidden(true)
            }.foregroundStyle(Color.primary).padding(.horizontal, 22).frame(minHeight: 64).background(RoundedRectangle(cornerRadius: Corner.card).fill(look.raised)).contentShape(Rectangle())
        }
        .buttonStyle(.plain).disabled(!ready).accessibilityHint(Text("Opens another file"))
        .popover(isPresented: $choosing, arrowEdge: .top) {
            EditorFileBox(model: model, library: library, store: store, game: request.game, copy: copy, path: path, look: look) { copy, path in
                next = { leave { Task { await go(copy, path, tab: tab == .advanced && refused == nil ? .advanced : nil) } } }
                choosing = false
            }
            .frame(width: min(560, max(300, width - 60))).presentationBackground(look.raised)
            .onDisappear { if let go = next { next = nil; Task { go() } } }
        }
    }

    // MARK: Controls

    private var current: EditorSheet.Group? { session.sheet.flatMap { sheet in sheet.groups.first { $0.name == place.group } ?? sheet.groups.first } }
    private func choose(_ group: EditorSheet.Group) { place.path = []; place.group = group.name }
    private var version: some View { Text(verbatim: info?.words ?? "").font(.footnote).foregroundStyle(.secondary) }
    private func names(_ groups: [EditorSheet.Group]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    let icons = groups.contains { $0.icon != nil }
                    ForEach(Array(groups.enumerated()), id: \.element.id) { index, group in
                        let on = group.name == current?.name, area = group.area ?? "", last = index > 0 ? groups[index - 1].area ?? "" : ""
                        if area != last {
                            if area.isEmpty { Color.clear.frame(height: 12) } else { Text(verbatim: area).font(.footnote).foregroundStyle(.secondary).padding(.horizontal, 14).padding(.top, index == 0 ? 6 : 16).padding(.bottom, 4).accessibilityAddTraits(.isHeader) }
                        }
                        Button { choose(group) } label: {
                            HStack(spacing: 12) {
                                if icons { Image(systemName: EditorIcon.symbol(group.icon) ?? "circle").font(.system(size: 15)).foregroundStyle(on ? look.accent : Color.secondary).frame(width: 22).opacity(EditorIcon.symbol(group.icon) == nil ? 0 : 1).accessibilityHidden(true) }
                                Text(verbatim: group.name).font(.subheadline.weight(.medium)).multilineTextAlignment(.leading)
                                Spacer(minLength: 8)
                                if group.changes > 0 { Text(verbatim: String(group.changes)).font(.subheadline).monospacedDigit().foregroundStyle(look.accent) }
                            }.padding(.horizontal, 14).padding(.vertical, 6).frame(minHeight: 46).background { if on { RoundedRectangle(cornerRadius: Corner.row).fill(look.soft) } }.contentShape(Rectangle())
                        }.buttonStyle(.plain).hoverEffect(.highlight).accessibilityAddTraits(on ? .isSelected : [])
                    }
                }.padding(10)
            }.scrollBounceBehavior(.basedOnSize)
            version.padding(.horizontal, 24).padding(.vertical, 16)
        }.frame(width: 236).modifier(PanelCard(look: look))
    }
    /// Without room for the list, the groups are a menu.
    private func menu(_ groups: [EditorSheet.Group]) -> some View {
        HStack(spacing: 14) {
            PanelButton(look: look, lines: {
                groups.enumerated().map { index, group in
                    // Without a symbol it stays in line with the others.
                    PanelLine(group.name, "", groups.contains { $0.icon != nil } ? EditorIcon.symbol(group.icon) ?? "circle" : nil, apart: index > 0 && (groups[index - 1].area ?? "") != (group.area ?? ""), mark: group.name == current?.name ? .tick : nil) { choose(group) }
                }
            }) { open in PickLabel(title: current?.name ?? "", open: open, look: look, height: 44) }
            Spacer(minLength: 0)
            version
        }
    }
    @ViewBuilder private var controls: some View {
        switch session.state {
        case .opening: ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        case .closed(let words):
            ContentUnavailableView { Label("The editor stopped", systemImage: "slider.horizontal.3") } description: { Text(verbatim: words) } actions: {
                PillButton(title: "Open Again", look: look, style: .filled) { Task { ready = false; await show(.editor); ready = true } }
            }.frame(maxHeight: .infinity)
        case .open:
            if let sheet = session.sheet, let group = current {
                let page = EditorGroupPage(kit: EditorKit(session: session, place: place, look: look, width: width, ask: { question = $0 }), group: group)
                if width >= 760 { HStack(spacing: 14) { if sheet.groups.count > 1 { names(sheet.groups) }; page } }
                else { VStack(spacing: 12) { menu(sheet.groups); page } }
            } else { Text("This editor has nothing for this file.").foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity) }
        }
    }
    private func line(_ words: String, orange: Bool) -> some View {
        Text(verbatim: words).font(.footnote).foregroundStyle(orange ? Tone.orange : Color.secondary).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 22)
    }
    var body: some View {
        VStack(spacing: 14) {
            top
            if !tight || still { box }
            if ready, tab == .editor, !session.warning.isEmpty { line(session.warning, orange: true) }
            if ready, dirty, locked { line("This save is still being worked on. You can save your changes when its job is done.", orange: true) }
            if ready, tab == .advanced, let refused { line(refused, orange: false) }
            // Editor and Advanced fade into each other.
            ZStack {
                if !ready { ProgressView().transition(.opacity) }
                else if let problem { ContentUnavailableView { Label("This save cannot be opened", systemImage: "doc") } description: { Text(verbatim: problem) } }
                else if tab == .editor { controls.transition(.opacity) }
                else { HexEditor(model: model, editor: hex, look: look, panel: $panel) { question = $0 }.transition(.opacity) }
            }.frame(maxWidth: .infinity, maxHeight: .infinity).comes(ready)
        }
        .padding(.horizontal, padding).padding(.top, 14).padding(.bottom, 16)
        .background(look.ground.ignoresSafeArea()).tint(look.accent)
        .ignoresSafeArea(.keyboard, edges: still ? .bottom : [])
        .onGeometryChange(for: CGSize.self) { space in space.size } action: { size in width = size.width; height = size.height }
        .background { EditorTapAway(typing: place.typing).frame(width: 0, height: 0) }
        .onReceive(place.typing.$isEdited) { typed = $0 }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in keyboard = true }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in keyboard = false }
        .task { await start() }
        .onDisappear { store.close() }
        .onChange(of: store.newer) { _, _ in Task { await renew() } }
        // Refine Search goes on with another save.
        .onChange(of: hex.copy) { _, now in if tab == .advanced, now != copy { copy = now; path = hex.path; model.listFiles(now) } }
        .onChange(of: session.notice) { _, notice in if let notice { question = .notice("Editor", notice); session.notice = nil } }
        .onChange(of: session.draft != nil) { _, there in if there, let draft = session.draft { offer(draft) } }
        .asks($question, look)
        .onChange(of: model.readyExports.count, initial: true) { _, count in if count > 0 { offerExport() } }
        .onChange(of: question == nil) { _, free in if free { offerExport() } }
        // The pages of the app lie below the editor and cannot show a window now.
        .sheet(item: $share, onDismiss: { model.cleanUp() }) { request in
            ShareWindow(file: request.file) { done in share = nil; model.sharedFolder = nil; model.finishExport(request, done: done) }.presentationDetents([.medium, .large]).ignoresSafeArea()
        }
        .asks(Binding(get: { model.fileNotice.map { .notice($0.title, $0.message, id: $0.id) } }, set: { if $0 == nil { model.fileNotice = nil } }), look)
    }
}

/// The symbols a group of an editor can have.
enum EditorIcon {
    private static let all = ["bag": "bag", "bolt": "bolt", "book": "book", "car": "car", "chart": "chart.bar", "clock": "clock", "coin": "dollarsign.circle", "fight": "figure.fencing", "fire": "flame", "flag": "flag",
                              "flask": "flask", "food": "fork.knife", "gem": "diamond", "heart": "heart", "home": "house", "horse": "figure.equestrian.sports", "key": "key", "leaf": "leaf", "lock": "lock", "magic": "wand.and.stars",
                              "map": "map", "music": "music.note", "paw": "pawprint", "people": "person.2", "person": "person", "save": "internaldrive", "settings": "gearshape", "shield": "shield", "ship": "sailboat",
                              "shirt": "tshirt", "star": "star", "target": "target", "tools": "hammer", "trophy": "trophy", "world": "globe"]
    /// Nil for one that only a later version of the app knows.
    static func symbol(_ name: String?) -> String? { name.flatMap { all[$0] } }
    #if DEBUG
    /// The ones this system does not have. A test looks at them.
    static var missing: [String] { all.values.filter { UIImage(systemName: $0) == nil } }
    #endif
}

/// The files of the save, the newest first, and the other saves that came with it.
private struct EditorFileBox: View {
    @ObservedObject var model: Model
    @ObservedObject var library: SaveLibraryStore
    @ObservedObject var store: EditorStore
    let game: String
    let copy: UUID
    let path: String
    let look: PadLook
    let choose: (UUID, String?) -> Void
    @State private var search = ""
    @State private var open: String?

    private var version: GameVersion? { model.gameEntries().first { $0.id == game }?.versions.first { $0.entries.contains { $0.editable?.id == copy } } }
    private func heading(_ words: LocalizedStringKey) -> some View { Text(words).font(.footnote).foregroundStyle(.secondary).padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 4) }
    private func row(_ file: SaveFile, _ entry: SaveEntry, inside: Bool = false) -> some View {
        let summary = store.summary(file, of: entry), date = file.date.map { model.when($0, inside: true) } ?? ""
        let details = [summary?.detail ?? "", summary == nil ? "" : file.name, summary == nil ? model.size(file.bytes) : "", date].filter { !$0.isEmpty }
        return Button { choose(copy, file.path) } label: {
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 3) {
                    if !inside || summary == nil { Text(verbatim: summary?.name ?? file.name).font(.callout.weight(.medium)).lineLimit(1).truncationMode(.middle) }
                    Text(verbatim: details.joined(separator: ", ")).font(inside && summary != nil ? .subheadline : .footnote).foregroundStyle(inside && summary != nil ? Color.primary : Color.secondary).lineLimit(1)
                }
                Spacer(minLength: 8)
                if file.path == path { Text("Open").font(.footnote.weight(.medium)).foregroundStyle(look.accent) } else { FileState(file: file, look: look).font(.footnote.weight(.medium)) }
            }.foregroundStyle(Color.primary).padding(.leading, inside ? 40 : 16).padding(.trailing, 16).padding(.vertical, 6).frame(minHeight: inside ? 46 : 56).contentShape(Rectangle())
        }.buttonStyle(.plain).hoverEffect(.highlight).accessibilityAddTraits(file.path == path ? .isSelected : [])
    }
    /// The older ones, together by what they are about.
    @ViewBuilder private func older(_ files: [SaveFile], _ entry: SaveEntry) -> some View {
        let names = files.map { store.summary($0, of: entry)?.name }
        if names.contains(where: { $0 != nil }) {
            let order = names.reduce(into: [String]()) { list, name in let name = name ?? "Other Files"; if !list.contains(name) { list.append(name) } }
            heading("Older")
            ForEach(order, id: \.self) { name in
                let mine = zip(files, names).filter { ($0.1 ?? "Other Files") == name }.map(\.0), on = open == name
                Button { withAnimation(Motion.glide) { open = on ? nil : name } } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary).rotationEffect(.degrees(on ? 90 : 0)).accessibilityHidden(true)
                        Text(verbatim: name).font(.callout.weight(.medium)).lineLimit(1)
                        Spacer(minLength: 8)
                        Text(verbatim: mine.count == 1 ? "1 file" : "\(mine.count) files").font(.footnote).foregroundStyle(.secondary)
                    }.foregroundStyle(Color.primary).padding(.horizontal, 16).frame(minHeight: 46).contentShape(Rectangle())
                }.buttonStyle(.plain).hoverEffect(.highlight)
                if on { ForEach(mine) { row($0, entry, inside: true) } }
            }
        } else if !files.isEmpty {
            heading("Older")
            ForEach(files) { row($0, entry) }
        }
    }
    private func other(_ entry: SaveEntry, _ work: EntryWork?) -> some View {
        HStack(spacing: 10) {
            Button { if let copy = entry.editable { choose(copy.id, nil) } } label: {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 10) {
                        Text(verbatim: entry.title).font(.callout.weight(.medium)).lineLimit(1)
                        if entry.isBackup { BackupTag(look: look) }
                    }.foregroundStyle(entry.editable == nil ? Color.secondary : Color.primary)
                    EntryStatus(model: model, progress: model.workProgress, entry: entry, work: work, brief: true).font(.footnote).foregroundStyle(.secondary)
                }.frame(maxWidth: .infinity, minHeight: 58, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(.plain).disabled(entry.editable == nil)
            if entry.editable == nil, work == nil, let original = entry.original { PillButton(title: "Decrypt", look: look, height: ButtonHeight.row) { model.decrypt([original.id]) }.disabled(model.decryptObstacle(entry) != nil) }
        }.padding(.horizontal, 16)
    }
    /// About as high as what is in it, so a few files do not stand in an empty box.
    private func height(_ files: Int, _ saves: Int) -> CGFloat {
        let own = CGFloat(min(files, 5)) * 58 + (files > 5 ? 320 : 0), others = saves > 1 ? CGFloat(saves - 1) * 60 + 52 : 0
        return max(120, own + others + 24)
    }
    var body: some View {
        let version = version, entry = version?.entries.first { $0.editable?.id == copy }, files = entry.map { store.ordered(library.present(copy), of: $0) } ?? []
        let words = search.trimmingCharacters(in: .whitespaces), work = model.entryWork(), full = min(600, height(files.count, version?.entries.count ?? 1))
        VStack(spacing: 0) {
            if files.count > 5 { EditorSearch(hint: store.info(for: game)?.summary == true ? "Search by name or file" : "Search by file", text: $search, look: look).padding(.horizontal, 14).padding(.top, 14).padding(.bottom, 2) }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if let entry {
                        if words.isEmpty {
                            if files.count > 5 { heading("Newest") }
                            ForEach(files.prefix(5)) { row($0, entry) }
                            older(Array(files.dropFirst(5)), entry)
                        } else {
                            let found = files.filter { file in WordSearch.finds(words, in: [file.name, store.summary(file, of: entry)?.name ?? "", store.summary(file, of: entry)?.detail ?? ""]) }
                            if found.isEmpty { Text("Nothing found").font(.subheadline).foregroundStyle(.secondary).frame(maxWidth: .infinity, minHeight: 80) }
                            ForEach(found) { row($0, entry) }
                        }
                    }
                    if words.isEmpty, let others = version?.entries.filter({ $0.editable?.id != copy }), !others.isEmpty {
                        EditorDivider(look: look).padding(.horizontal, 16).padding(.top, 8)
                        heading("Other saves from this date")
                        ForEach(others) { other($0, work[$0.id]) }
                    }
                }.padding(.vertical, 8)
            }.scrollBounceBehavior(.basedOnSize)
        }
        // Above the keyboard there is less room. The search stays, and the list gets shorter.
        .frame(minHeight: 120, idealHeight: full, maxHeight: full, alignment: .top)
        .onAppear { if let entry { store.look(files.map { ($0, entry) }, model: model) } }
    }
}
