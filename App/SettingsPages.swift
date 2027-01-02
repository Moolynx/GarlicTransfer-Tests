import SwiftUI
import UIKit
import GarlicCore

/// Every page of the settings.
enum SettingsPage: Hashable {
    case garlicSaves, accounts, console, appearance, customTheme
    case storage, background, about, credits, legal, findAccountID, setup
    case document(LegalDocument)

    /// The line in the list on the left that this page belongs to.
    var home: SettingsPage {
        switch self {
        case .findAccountID: return .accounts
        case .setup: return .console
        case .customTheme: return .appearance
        case .credits, .legal, .document: return .about
        case .garlicSaves, .accounts, .console, .appearance, .storage, .background, .about: return self
        }
    }
    /// What has to be opened on top of that line to get to this page.
    var path: [SettingsPage] { self == home ? [] : [self] }
}

/// The settings: a list on the left, the chosen page on the right. The app passes in
/// the Storage page, which has a file of its own.
@MainActor struct SettingsView<Storage: View>: View {
    @ObservedObject var model: Model
    let look: PadLook
    @Binding var page: SettingsPage
    @Binding var path: [SettingsPage]
    /// Opened for `page`, so a narrow window starts with it and not with the list.
    var showsPage = false
    let back: () -> Void
    @ViewBuilder let storage: () -> Storage

    private var blocks: [SettingsBlock] {
        let used = model.library.storage.reduce(Int64(0)) { $0 + $1.total }
        let console = model.isPaired ? "Paired" : model.selectedConsole == nil ? "Not Found" : "Not Paired"
        return [
            SettingsBlock(id: "accounts", title: "Accounts", lines: [
                SettingsLine(page: .garlicSaves, title: "GarlicSaves", symbol: "cloud", value: model.garlicSavesSummary),
                SettingsLine(page: .accounts, title: "PSN Accounts", symbol: "person", value: String(model.accounts.accounts.count))
            ]),
            SettingsBlock(id: "ps5", title: "PS5", lines: [
                SettingsLine(page: .console, title: "My PS5", symbol: "gamecontroller", value: console)
            ]),
            SettingsBlock(id: "look", title: "Display", lines: [
                SettingsLine(page: .appearance, title: "Appearance", symbol: "paintbrush")
            ]),
            SettingsBlock(id: "saves", title: "Saves", lines: [
                SettingsLine(page: .storage, title: "Storage", symbol: "internaldrive", value: used == 0 ? "" : model.size(used)),
                SettingsLine(page: .background, title: "Background Work", symbol: "clock", value: model.switches.inBackground ? "On" : "Off")
            ]),
            SettingsBlock(id: "about", title: "About", lines: [
                SettingsLine(page: .about, title: "About", symbol: "info.circle", value: AppBuild.version)
            ])
        ]
    }

    private func open(_ next: SettingsPage) {
        page = next.home
        path = next.path
    }

    @ViewBuilder private func content(_ page: SettingsPage) -> some View {
        switch page {
        case .garlicSaves: GarlicSavesPage(model: model, look: look)
        case .accounts: PSNAccountsPage(model: model, look: look)
        case .findAccountID: FindAccountIDPage(model: model, look: look)
        case .console: MyPS5Page(model: model, look: look, signIn: { open(.garlicSaves) })
        case .setup: SetupPage(model: model, look: look, signIn: { open(.garlicSaves) }, pair: { path = [] })
        case .storage: storage()
        case .background: BackgroundPage(model: model, look: look)
        default: morePages(page)
        }
    }
    @ViewBuilder private func morePages(_ page: SettingsPage) -> some View {
        switch page {
        case .appearance: AppearancePage(model: model, look: look)
        case .customTheme: CustomThemePage(model: model, look: look)
        case .credits: CreditsPage(look: look)
        case .legal: LegalPage(look: look)
        case .document(let document): LegalDocumentView(document: document, look: look) { path.append(.document($0)) }
        default: AboutPage(look: look)
        }
    }

    var body: some View {
        PadSettingsFrame(blocks: blocks, page: page, look: look, showsPage: showsPage, deep: !path.isEmpty, choose: { open($0) }, back: back) {
            NavigationStack(path: $path) {
                content(page).navigationBarTitleDisplayMode(.inline)
                    .navigationDestination(for: SettingsPage.self) { next in content(next).navigationBarTitleDisplayMode(.inline) }
            }.id(page)
        }
        .task {
            model.measureStorage()
            await model.checkAccount()
        }
    }
}

// MARK: - Parts

/// A part of a card that needs more than one line. Rows with one line are a SettingRow.
private struct SettingPart<Content: View>: View {
    let look: PadLook
    var first = false
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12, content: content)
            .frame(maxWidth: .infinity, alignment: .leading).padding(18)
            .overlay(alignment: .top) { if !first { Rectangle().fill(look.line).frame(height: 1).padding(.horizontal, 18) } }
    }
}

/// Buttons next to each other, or below each other where there is no room.
private struct ButtonRow<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12, content: content)
            VStack(alignment: .leading, spacing: 10, content: content)
        }
    }
}

/// A row with something wide at its end, which goes below the name in a narrow window.
private struct WideRow<End: View>: View {
    let title: LocalizedStringKey
    var detail: LocalizedStringKey?
    let look: PadLook
    var first = false
    var width: CGFloat = 270
    @ViewBuilder let end: () -> End
    @State private var room: CGFloat = 700

    var body: some View {
        Group {
            if room > width + 260 {
                SettingRow(title: title, detail: detail, look: look, first: first) { end().frame(width: width) }
            } else {
                SettingPart(look: look, first: first) {
                    Text(title).font(.callout)
                    if let detail { Text(detail).font(.footnote).foregroundStyle(.secondary) }
                    end().frame(maxWidth: width)
                }
            }
        }
        .onGeometryChange(for: CGFloat.self) { space in space.size.width } action: { value in room = value }
    }
}

/// Small print below a card.
private struct SettingNote: View {
    let text: Text
    init(_ key: LocalizedStringKey) { text = Text(key) }

    var body: some View {
        text.font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 4).padding(.top, -10)
    }
}

/// Behind a row that leaves the app.
private struct OutsideMark: View {
    var body: some View {
        Image(systemName: "arrow.up.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary).accessibilityHidden(true)
    }
}

// MARK: - GarlicSaves

@MainActor private struct GarlicSavesPage: View {
    @AppStorage("privacyMode") private var privacyMode = false
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.ask) private var ask
    @ObservedObject var model: Model
    let look: PadLook
    @StateObject private var approval = ApprovalPage()
    /// The code was asked for in Privacy Mode. Without it nobody can tell whether the page is right.
    @State private var showsCode = false
    @State private var height: CGFloat = 600

    private var state: LocalizedStringKey {
        switch model.accountState {
        case .confirmed: return "Signed in"
        case .checking: return "Checking your account…"
        case .silent: return "GarlicSaves did not answer, so your account could not be checked."
        case .signedOut, .refused: return ""
        }
    }
    private var name: String {
        guard let signIn = model.signIn else { return "" }
        let name = model.garlicAccount?.name ?? signIn.name ?? ""
        return privacyMode && !name.isEmpty ? "Hidden" : name
    }

    // MARK: Signed in

    private var account: some View {
        SettingsColumn(title: "GarlicSaves", look: look) {
            SettingCard(look: look) {
                Link(destination: GarlicPages.dashboard) {
                    SettingRow(title: "Account", detail: state, look: look, first: true) {
                        HStack(spacing: 9) {
                            Text(verbatim: name).font(.subheadline).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                            OutsideMark()
                        }
                    }
                }.hoverEffect(.highlight).accessibilityHint(Text("Opens your page on the GarlicSaves website"))
            }
            if let account = model.garlicAccount { PriorityCard(account: account, cloud: model.cloud, look: look) }
            SettingCard(look: look) {
                SettingPart(look: look, first: true) {
                    PillButton(title: "Sign Out", look: look) { ask(model.signOutQuestion) }.disabled(!model.canSignOut)
                    Text(model.canSignOut ? "To use another account, sign out first. Your saves stay on this \(Here.device)." : "You can sign out when the current work is done.").font(.footnote).foregroundStyle(.secondary)
                }
            }
        }.buttonStyle(.plain)
    }

    // MARK: Signing in

    private var waiting: some View {
        VStack(spacing: 16) {
            if let code = model.signInCode {
                Text("Open the page and approve this \(Here.device). It should show the same code. The page closes automatically when you are done.").font(.callout).foregroundStyle(.secondary)
                if privacyMode && !showsCode {
                    PillButton(title: "Show the Code", look: look) { showsCode = true }
                } else {
                    Text(verbatim: code.code).font(.system(.title, design: .monospaced).weight(.semibold)).textSelection(.enabled)
                }
            }
            HStack(spacing: 10) {
                ProgressView().controlSize(.small)
                Text(model.signInCode == nil ? "Asking GarlicSaves…" : "Waiting for your approval").font(.footnote).foregroundStyle(.secondary)
            }
            if let code = model.signInCode {
                PillButton(title: "Open the Approval Page", look: look, style: .filled, height: ButtonHeight.main) { approval.open(code.page) }
            }
            PillButton(title: "Cancel", look: look, style: .plain) { model.cancelSignIn() }
        }
    }
    @ViewBuilder private var start: some View {
        let refused = model.accountState == .refused
        Text(refused ? "GarlicSaves signed you out. Your saves are kept." : "Sign in to GarlicSaves to decrypt and encrypt your saves.").font(.subheadline).foregroundStyle(.secondary)
        PillButton(title: "Sign In", look: look, style: .filled, height: ButtonHeight.main) { model.startSignIn() }.disabled(model.working).padding(.top, 14)
        if model.working { Text("You can sign in when the current work is done.").font(.footnote).foregroundStyle(.secondary) }
        if let words = model.signInProblem { Text(verbatim: model.shown(words, privacy: privacyMode)).font(.footnote).foregroundStyle(Tone.orange) }
    }
    /// Without an account there is only one thing to do here.
    private var empty: some View {
        ScrollView {
            VStack(spacing: 10) {
                Image(systemName: "cloud").font(.system(size: 44, weight: .light)).foregroundStyle(.secondary).padding(.bottom, 6).accessibilityHidden(true)
                Text(model.signingIn ? "Sign In to GarlicSaves" : "Not Signed In").font(.title2.weight(.semibold)).accessibilityAddTraits(.isHeader)
                if model.signingIn { waiting } else { start }
            }
            .multilineTextAlignment(.center).frame(maxWidth: 420).padding(.horizontal, 24).padding(.bottom, 60)
            .frame(maxWidth: .infinity, minHeight: height)
        }
        .scrollBounceBehavior(.basedOnSize)
        .onGeometryChange(for: CGFloat.self) { space in space.size.height } action: { value in height = value }
        .background(look.ground.ignoresSafeArea()).navigationTitle("GarlicSaves").navigationBarTitleDisplayMode(.inline)
    }

    var body: some View {
        Group { if model.signedIn { account } else { empty } }
            // Approved, refused or cancelled: nobody needs the page any more.
            .onChange(of: model.signInCode) { _, code in
                guard code == nil else { return }
                approval.close()
                showsCode = false
            }
            .onDisappear { approval.close() }
            .task(id: "\(scenePhase) \(model.signedIn)") {
                guard scenePhase == .active, model.signedIn else { return }
                await model.checkAccount(force: true)
                await model.cloud.checkSpace(age: 60)
                while !Task.isCancelled {
                    do { try await Task.sleep(nanoseconds: 60_000_000_000) } catch { return }
                    await model.checkAccount()
                }
            }
    }
}

// MARK: - PSN Accounts

@MainActor private struct PSNAccountsPage: View {
    @AppStorage("privacyMode") private var privacyMode = false
    @ObservedObject var model: Model
    let look: PadLook
    @State private var editing: AccountDraft?

    private func edit(_ saved: PSNAccount) {
        editing = AccountDraft(id: saved.id, name: saved.name, accountID: saved.accountID)
    }
    private func words(_ saved: PSNAccount, standard: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Text(verbatim: model.name(of: saved, privacy: privacyMode)).font(.callout).foregroundStyle(Color.primary)
                    .lineLimit(1).truncationMode(.middle)
                if standard {
                    Text("Default").font(.caption.weight(.medium)).foregroundStyle(.secondary).lineLimit(1).fixedSize()
                        .padding(.horizontal, 8).padding(.vertical, 3).background(Capsule().fill(look.soft))
                }
            }
            Text(verbatim: privacyMode ? "Hidden in Privacy Mode" : saved.accountID).font(.system(.footnote, design: .monospaced))
                .foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.7)
        }
    }
    private func row(_ saved: PSNAccount) -> some View {
        let standard = saved.id == model.accounts.defaultID
        return Button { edit(saved) } label: {
            HStack(spacing: 8) {
                words(saved, standard: standard)
                Spacer(minLength: 0)
                SettingValue(value: "")
            }.frame(maxWidth: .infinity, minHeight: 64, alignment: .leading).contentShape(Rectangle())
        }
        .hoverEffect(.highlight).padding(.horizontal, 18)
        .overlay(alignment: .bottom) { Rectangle().fill(look.line).frame(height: 1).padding(.horizontal, 18) }
    }

    var body: some View {
        SettingsColumn(title: "PSN Accounts", look: look) {
            SettingCard(look: look) {
                ForEach(model.accounts.accounts) { saved in row(saved) }
                Button { editing = AccountDraft() } label: {
                    SettingRow(title: "Add an Account", look: look, first: true) { Image(systemName: "plus").foregroundStyle(.secondary).accessibilityHidden(true) }
                }
            }.disabled(!model.canSaveAccounts)
            SettingNote("A save only loads for the account it was encrypted for. The default account is chosen for you, and you can still pick another one each time.")
            if let error = model.accountsProblem {
                Text(verbatim: model.shown(error, privacy: privacyMode)).font(.footnote).foregroundStyle(Tone.orange).padding(.horizontal, 4)
            }
            if !model.consoleUsers.isEmpty { ConsoleUsers(model: model, look: look) }
            SettingCard(look: look) {
                NavigationLink(value: SettingsPage.findAccountID) {
                    SettingRow(title: "Find an Account ID", look: look, first: true) { SettingValue(value: "") }
                }
            }
        }
        .buttonStyle(.plain)
        .sheet(item: $editing) { draft in AccountEditorView(draft: draft, model: model, look: look).modifier(AskRoom(look: look)) }
    }
}

/// Who has saves on the PS5, with the ID each save needs to belong to them.
private struct ConsoleUsers: View {
    @AppStorage("privacyMode") private var privacyMode = false
    @ObservedObject var model: Model
    let look: PadLook
    @State private var problem: String?

    private func add(_ user: PS5User, _ id: String) {
        do { try model.saveAccount(id: nil, name: String(user.name.prefix(80)), accountID: id) } catch { problem = error.localizedDescription }
    }
    private func row(_ number: Int, _ user: PS5User) -> some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: privacyMode ? "User \(number)" : user.name).font(.callout.weight(.medium))
                Group {
                    if privacyMode { Text("Hidden") }
                    else if let id = user.account { Text(verbatim: id).monospaced().textSelection(.enabled) }
                    else { Text("No account ID known") }
                }.font(.footnote).foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            if !privacyMode, let id = user.account {
                IconButton(symbol: "doc.on.doc", name: "Copy Account ID") { UIPasteboard.general.string = id }
                if model.accounts.accounts.contains(where: { $0.accountID.lowercased() == id.lowercased() }) { Text("Added").font(.subheadline).foregroundStyle(.secondary) }
                else { PillButton(title: "Add", look: look, height: ButtonHeight.row) { add(user, id) }.disabled(!model.canSaveAccounts) }
            }
        }.padding(.leading, 18).padding(.trailing, 12).frame(minHeight: 64).overlay(alignment: .bottom) { Rectangle().fill(look.line).frame(height: 1).padding(.horizontal, 18) }
    }

    var body: some View {
        Text("On Your PS5").font(.footnote.weight(.medium)).foregroundStyle(.secondary).padding(.horizontal, 4).padding(.bottom, -12).accessibilityAddTraits(.isHeader)
        SettingCard(look: look) { ForEach(Array(model.consoleUsers.enumerated()), id: \.element.id) { index, user in row(index + 1, user) } }
        SettingNote("The users of your PS5 when it was last connected. Add yours, so your saves are assigned to the right account.")
        if let problem { Text(verbatim: problem).font(.footnote).foregroundStyle(Tone.orange).padding(.horizontal, 4) }
    }
}

// MARK: - My PS5

@MainActor private struct MyPS5Page: View {
    @AppStorage("privacyMode") private var privacyMode = false
    @Environment(\.openURL) private var openURL
    @ObservedObject var model: Model
    let look: PadLook
    let signIn: () -> Void
    @Environment(\.ask) private var ask
    @State private var typing = false

    // MARK: The PS5s

    private func facts(_ console: NearbyPS5) -> String {
        [console.version.map { "System version " + $0.dropFirst("system version ".count) }, privacyMode ? nil : console.address].compactMap { $0 }.joined(separator: ", ")
    }
    private func head(_ console: NearbyPS5, only: Bool) -> some View {
        let used = model.isSelected(console), paired = console.isPaired
        return HStack(spacing: 14) {
            if !only {
                Image(systemName: used ? "largecircle.fill.circle" : "circle").font(.system(size: 20))
                    .foregroundStyle(used ? Color.primary : Color.secondary).accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: PS5Name.shown(console.name, privacy: privacyMode)).font(.callout.weight(.medium))
                    .foregroundStyle(Color.primary).lineLimit(2)
                Text(verbatim: facts(console)).font(.footnote).foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            Text(paired ? "Paired" : "Not Paired").font(.subheadline).foregroundStyle(paired ? Tone.green : Color.secondary).fixedSize()
        }.frame(minHeight: 44).contentShape(Rectangle())
    }
    @ViewBuilder private func buttons(_ console: NearbyPS5) -> some View {
        let paired = console.isPaired
        if !model.signedIn {
            Text("Sign in to GarlicSaves before you pair your PS5.").font(.footnote).foregroundStyle(Tone.orange)
        }
        ButtonRow {
            if model.signedIn {
                PillButton(title: paired ? "Pair Again" : "Pair", look: look, style: paired ? .soft : .filled) { model.pairConsole() }
                    .disabled(!model.canManageConsoles)
            } else {
                PillButton(title: "Sign In", look: look, style: .filled, action: signIn)
            }
            if paired { PillButton(title: "Forget", look: look) {
                ask(AppQuestion(title: "Forget This PS5?", message: "Your saves and accounts stay on this \(Here.device).", answers: [
                    .init(title: "Forget", detail: "You have to pair it again before you can import or upload saves.", final: true) { model.forget(console) }]))
            }.disabled(!model.canManageConsoles) }
        }
    }
    private func part(_ console: NearbyPS5, first: Bool, only: Bool) -> some View {
        SettingPart(look: look, first: first) {
            Button { model.choose(console) } label: { head(console, only: only) }
                .disabled(!model.canManageConsoles).accessibilityAddTraits(model.isSelected(console) ? .isSelected : [])
            if model.isSelected(console), model.transferKind != .pair { buttons(console) }
        }
    }

    /// What the search came to, in everyday words.
    private var status: String {
        if model.searching { return "Searching for your PS5…" }
        if !model.consoles.isEmpty { return "Choose the PS5 you want to use." }
        return model.shown(model.searchWords, privacy: privacyMode)
    }
    @ViewBuilder private var nothing: some View {
        HStack(spacing: 10) {
            if model.searching { ProgressView().controlSize(.small) }
            Text(verbatim: status).font(.callout.weight(.medium))
        }
        if !model.searching, model.consoles.isEmpty {
            Text("Turn your PS5 on and make sure this \(Here.device) is on the same network. If it is, allow this app to use the local network.")
                .font(.footnote).foregroundStyle(.secondary)
            PillButton(title: "Open This App's Permissions", look: look) {
                if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
            }
        }
    }
    private var consoles: some View {
        let found = model.consoles, choose = model.selectedConsole == nil
        return SettingCard(look: look) {
            if choose { SettingPart(look: look, first: true) { nothing } }
            ForEach(found, id: \.host) { console in
                part(console, first: !choose && console.host == found.first?.host, only: found.count == 1 && !choose)
            }
        }
    }

    // MARK: Pairing

    private var pairingStep: String {
        let step = model.transferStep
        // The way to the menu is already above it.
        return step.isEmpty || step.contains("Data Transfer") ? "Waiting for your PS5" : model.shown(step, privacy: privacyMode)
    }
    private var pairing: some View {
        SettingCard(look: look) {
            SettingPart(look: look, first: true) {
                Text("Pairing Your PS5").font(.callout.weight(.semibold)).accessibilityAddTraits(.isHeader)
                Text("On your PS5 open Settings, System, System Software, Data Transfer, then choose GarlicTransfer Pairing.").font(.callout)
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text(verbatim: pairingStep).font(.footnote).foregroundStyle(.secondary)
                }
                PillButton(title: "Stop", look: look) { model.stopTransfer() }.disabled(model.transferStopped)
            }
        }
    }
    private func trouble(_ problem: PlainProblem) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            WindowNote(text: Text(verbatim: problem.title + "\n" + model.shown(problem.advice, privacy: privacyMode)), look: look)
            HStack(spacing: 20) {
                if problem.priorityHelps { GetPriority(look: look) }
                PillButton(title: "Dismiss", look: look, style: .plain) { model.transferProblem = nil }
            }.padding(.horizontal, 4)
        }
    }

    // MARK: Searching and transfers

    private func search(_ title: LocalizedStringKey, _ detail: LocalizedStringKey, first: Bool = false, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            SettingRow(title: title, detail: detail, look: look, first: first) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
            }
        }.hoverEffect(.highlight).disabled(!model.canManageConsoles)
    }
    private func lookThere() {
        guard !model.typedAddress.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        model.search(.address)
    }
    private var address: some View {
        SettingPart(look: look) {
            Button { withAnimation(Motion.glide) { typing.toggle() } } label: {
                HStack {
                    Text("Enter Its Address").font(.callout).foregroundStyle(Color.primary)
                    Spacer(minLength: 8)
                    Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                        .rotationEffect(.degrees(typing ? 90 : 0)).accessibilityHidden(true)
                }.contentShape(Rectangle())
            }.accessibilityValue(Text(typing ? "Open" : "Closed"))
            if typing {
                Text("Your PS5 shows it in Settings, Network, Connection Status, View Connection Status.").font(.footnote).foregroundStyle(.secondary)
                PrivateField("Such as 192.168.1.20", text: $model.typedAddress)
                    .keyboardType(.numbersAndPunctuation).autocorrectionDisabled().onSubmit { lookThere() }
                    .padding(.horizontal, 16).frame(minHeight: 48).background(RoundedRectangle(cornerRadius: Corner.row).fill(look.soft))
                PillButton(title: "Search This Address", look: look) { lookThere() }.disabled(!model.canManageConsoles)
            }
        }
    }
    private var searches: some View {
        SettingCard(look: look) {
            search("Search Again", "For the PS5 you used last", first: true) { model.search(.again) }
            search("Search the Whole Network", "Finds every PS5 at home") { model.search(.everywhere) }
            address
            SettingRow(title: "Reconnect Automatically", detail: "Finds your PS5 again when you open the app. No saves are moved.", look: look) {
                Toggle("Reconnect Automatically", isOn: $model.switches.findPS5).labelsHidden()
            }
        }
    }
    private var transfers: some View {
        SettingCard(look: look) {
            WideRow(title: "Transfer Type", detail: "Usually 3. Change it only if your PS5 reports a different model.",
                    look: look, first: true, width: 170) {
                Picker("Transfer Type", selection: $model.transferHardware) {
                    Text(verbatim: "1").tag(UInt32(1))
                    Text(verbatim: "2").tag(UInt32(2))
                    Text(verbatim: "3").tag(UInt32(3))
                }.pickerStyle(.segmented).labelsHidden()
            }
        }.disabled(model.transferring)
    }

    var body: some View {
        SettingsColumn(title: "My PS5", look: look) {
            if model.transferKind == .pair { pairing } else if let problem = model.transferProblem { trouble(problem) }
            consoles
            SettingCard(look: look) {
                NavigationLink(value: SettingsPage.setup) {
                    SettingRow(title: "Check My Setup", detail: "Checks your network, your PS5 and GarlicSaves, and shows what to do", look: look, first: true) { SettingValue(value: "") }
                }
            }
            searches
            transfers
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Appearance

@MainActor private struct AppearancePage: View {
    @ObservedObject private var icons = AppIconStore.shared
    @ObservedObject private var pictures = GameCovers.shared
    @AppStorage("downloadGameCovers") private var covers = true
    @AppStorage("ipadTextScale") private var textScale = 0.0
    @ObservedObject var model: Model
    let look: PadLook

    /// As many next to each other as fit.
    private func choices<Content: View>(_ side: CGFloat, @ViewBuilder _ content: () -> Content) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: side, maximum: side), spacing: 2)], alignment: .leading, spacing: 2, content: content)
    }

    // MARK: Themes

    private func ring(_ on: Bool) -> some View { Circle().strokeBorder(on ? Color.primary : Color.clear, lineWidth: 2) }
    private func theme(_ theme: Theme) -> some View {
        let on = !model.looks.isOwn && model.looks.theme == theme
        return Button { model.looks.use(theme) } label: {
            ZStack {
                Circle().fill(theme.button)
                // The only one with light pages.
                if theme == .white { Circle().fill(theme.ground(.light)).padding(6) }
            }.frame(width: 32, height: 32).padding(5).overlay { ring(on) }.frame(width: 46, height: 46).contentShape(Rectangle())
        }.hoverEffect(.highlight).accessibilityLabel(Text("\(theme.name) theme")).accessibilityAddTraits(on ? .isSelected : [])
    }
    private var custom: some View {
        let on = model.looks.isOwn
        return NavigationLink(value: SettingsPage.customTheme) {
            Image(systemName: on ? "pencil" : "plus").font(.system(size: 14, weight: .semibold)).foregroundStyle(on ? look.onButton : Color.primary)
                .frame(width: 32, height: 32).background(Circle().fill(on ? look.button : look.soft)).padding(5).overlay { ring(on) }.frame(width: 46, height: 46).contentShape(Rectangle())
        }.hoverEffect(.highlight).accessibilityLabel(Text("Custom Theme")).accessibilityAddTraits(on ? .isSelected : [])
    }

    // MARK: The page

    private func icon(_ icon: AppIcon) -> some View {
        let on = icon == icons.icon
        return Button { icons.choose(icon) } label: {
            Image(icon.preview).resizable().interpolation(.high).scaledToFit().frame(width: 46, height: 46)
                .clipShape(RoundedRectangle(cornerRadius: Corner.small, style: .continuous)).padding(5)
                .overlay { RoundedRectangle(cornerRadius: Corner.row, style: .continuous).strokeBorder(on ? Color.primary : Color.clear, lineWidth: 2) }
                .frame(width: 58, height: 58).contentShape(Rectangle())
        }.hoverEffect(.highlight).accessibilityLabel(Text("\(icon.title) icon")).accessibilityAddTraits(on ? .isSelected : [])
    }
    private var size: some View {
        HStack(spacing: 12) {
            Text(verbatim: "A").font(.system(size: 13)).accessibilityHidden(true)
            Slider(value: $textScale, in: -2...3, step: 1).tint(look.accent).accessibilityLabel(Text("Text Size"))
            Text(verbatim: "A").font(.system(size: 22)).accessibilityHidden(true)
        }
    }

    var body: some View {
        SettingsColumn(title: "Appearance", look: look) {
            SettingCard(look: look) {
                WideRow(title: "Mode", look: look, first: true) {
                    Picker("Mode", selection: Binding(get: { model.looks.mode }, set: { model.looks.choose($0) })) {
                        ForEach(Looks.Mode.allCases, id: \.self) { mode in Text(verbatim: mode.rawValue).tag(mode) }
                    }.pickerStyle(.segmented).labelsHidden()
                }
                WideRow(title: "Theme", detail: LocalizedStringKey(model.looks.name), look: look, width: 430) {
                    choices(46) {
                        ForEach(Theme.allCases, id: \.self) { theme($0) }
                        custom
                    }
                }
                WideRow(title: "App Icon", detail: LocalizedStringKey(icons.icon.title), look: look, width: 358) { choices(58) { ForEach(AppIcon.allCases) { icon($0) } } }
            }
            if let problem = icons.problem { SettingNote(LocalizedStringKey(problem)) }
            SettingCard(look: look) {
                WideRow(title: "Text Size", detail: textScale == 0 ? "System default" : LocalizedStringKey(String(format: "%+d", Int(textScale))), look: look, first: true) { size }
            }
            SettingCard(look: look) {
                SettingRow(title: "Game Covers", detail: "From PlayStation, kept on this \(Here.device)", look: look, first: true) { Toggle("Game Covers", isOn: $covers).labelsHidden() }
                SettingRow(title: "Refresh Covers", detail: "Downloads all covers again", look: look) {
                    PillButton(title: pictures.refreshing ? "Refreshing…" : "Refresh", look: look, height: ButtonHeight.row) { pictures.refresh(model.librarySaves().map(\.gameID) + model.gamesOnPS5) }
                        .disabled(!covers || pictures.refreshing)
                }
            }
        }.buttonStyle(.plain)
    }
}

@MainActor private struct CustomThemePage: View {
    @Environment(\.colorScheme) private var scheme
    @ObservedObject var model: Model
    let look: PadLook

    /// A little of the app in the chosen colours.
    private var sample: some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text("Main Save").font(.callout.weight(.medium))
                Text("Edited, 2 files").font(.footnote).foregroundStyle(look.accent)
            }
            Spacer(minLength: 12)
            Text("Upload to PS5").font(.subheadline.weight(.semibold)).foregroundStyle(look.onButton).lineLimit(1).minimumScaleFactor(0.7)
                .padding(.horizontal, 18).frame(height: ButtonHeight.row).background(Capsule().fill(look.button))
        }
        .padding(16).background(RoundedRectangle(cornerRadius: Corner.row).fill(look.raised))
        .padding(18).background(RoundedRectangle(cornerRadius: Corner.card).fill(look.ground))
        .overlay { RoundedRectangle(cornerRadius: Corner.card).strokeBorder(Color.primary.opacity(0.18), lineWidth: 1) }
        .accessibilityHidden(true)
    }
    private func row(_ title: LocalizedStringKey, _ detail: LocalizedStringKey, first: Bool = false, _ colour: Color, _ part: Looks.Part) -> some View {
        SettingRow(title: title, detail: detail, look: look, first: first) {
            ColorPicker(title, selection: Binding(get: { colour }, set: { model.looks.use($0, for: part, on: scheme) }), supportsOpacity: false).labelsHidden()
        }
    }

    var body: some View {
        SettingsColumn(title: "Custom Theme", look: look) {
            sample
            SettingCard(look: look) {
                row("Accent", "Icons, links and selected items", first: true, look.accent, .accent)
                row("Buttons", "The main button on each page", look.button, .button)
                row("Background", "The page behind the cards", look.ground, .ground)
                row("Cards", "Panels and rows", look.raised, .card)
            }
            if model.looks.isOwn {
                SettingCard(look: look) {
                    Button { model.looks.use(model.looks.theme) } label: { SettingRow(title: "Go Back to \(model.looks.theme.name)", look: look, first: true) { EmptyView() } }
                }
            }
        }.buttonStyle(.plain)
    }
}

// MARK: - Background Work

@MainActor private struct BackgroundPage: View {
    @ObservedObject var model: Model
    let look: PadLook

    private func row(_ title: LocalizedStringKey, _ detail: LocalizedStringKey, first: Bool = false, _ on: Binding<Bool>) -> some View {
        SettingRow(title: title, detail: detail, look: look, first: first) { Toggle(title, isOn: on).labelsHidden() }
    }

    var body: some View {
        SettingsColumn(title: "Background Work", look: look) {
            SettingCard(look: look) {
                row("Keep the Screen On", "While the app is working", first: true, $model.switches.keepAwake)
                row("Continue in the Background", "When you leave the app or lock the \(Here.device)", $model.switches.inBackground).disabled(model.working)
                row("Notify When Done", "When you are in another app", $model.switches.notify)
            }
            SettingNote("\(Here.system) decides how long an app may continue in the background. Keep this app open while saves are transferred to or from your PS5.")
            SettingCard(look: look) {
                row("Start Right Away", "Begin as soon as you choose what to decrypt or encrypt", first: true, $model.switches.startAtOnce)
                row("Resume After an Interruption", "Finish what was left when you open the app again", $model.switches.carryOn)
            }
            SettingNote("Transfers with your PS5 are never restarted automatically.")
        }
    }
}

// MARK: - About

@MainActor private struct AboutPage: View {
    @ObservedObject private var icons = AppIconStore.shared
    let look: PadLook

    private var head: some View {
        HStack(spacing: 16) {
            Image(icons.icon.preview).resizable().scaledToFit().frame(width: 60, height: 60)
                .clipShape(RoundedRectangle(cornerRadius: Corner.row, style: .continuous)).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text("GarlicTransfer").font(.title3.weight(.semibold))
                Text(verbatim: "Version " + AppBuild.display).font(.subheadline).foregroundStyle(.secondary).textSelection(.enabled)
            }
            Spacer(minLength: 0)
        }.padding(.horizontal, 4)
    }

    var body: some View {
        SettingsColumn(title: "About", look: look) {
            head
            SettingCard(look: look) {
                NavigationLink(value: SettingsPage.credits) { SettingRow(title: "Credits", look: look, first: true) { SettingValue(value: "") } }
                NavigationLink(value: SettingsPage.legal) { SettingRow(title: "Licences and Privacy", look: look) { SettingValue(value: "") } }
                Link(destination: ProjectLinks.home) {
                    SettingRow(title: "Source Code and Contact", detail: "Open source on GitHub", look: look) { OutsideMark() }
                }
            }
            SettingNote("This is an unofficial app. Sony has not made or approved it.")
        }.buttonStyle(.plain)
    }
}

@MainActor private struct CreditsPage: View {
    let look: PadLook

    private struct Credit: Identifiable {
        let name: String
        let work: String
        let address: String
        var id: String { address }
    }
    private static let app = [
        Credit(name: "earthonion and contributors", work: "GarlicTransfer, which this app is built on, and its icon", address: "https://github.com/earthonion/GarlicTransfer"),
        Credit(name: "GarlicSaves", work: "Decrypts, encrypts and re-signs the saves", address: "https://garlicsaves.com"),
        Credit(name: "Rival99900", work: "The idea for how pairing works", address: "https://github.com/earthonion/GarlicTransfer/pull/113"),
        Credit(name: "NotHGM", work: "The idea for how the PS5 finds this \(Here.device) sooner, from Save Garage", address: "https://github.com/NotHGM/save-garage"),
        Credit(name: "m2k7m", work: "The idea for changing a save's region, from ReRegion", address: "https://github.com/m2k7m/re-region-web")
    ]
    private static let resources = [
        Credit(name: "SkillerCMP", work: "The five characters among the app icons",
               address: "https://github.com/earthonion/GarlicTransfer/commit/bce8004bc61f646191acbf1bd00cc7456b8370c8"),
        Credit(name: "andshrew", work: "PlayStation-Titles, the names and regions of the games", address: "https://github.com/andshrew/PlayStation-Titles"),
        Credit(name: "SharpEmu", work: "The list of game covers", address: "https://github.com/sharpemu/sharpemu-site")
    ]

    private func row(_ credit: Credit, first: Bool) -> some View {
        Link(destination: URL(string: credit.address) ?? ProjectLinks.home) {
            HStack(spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: credit.name).font(.callout).foregroundStyle(Color.primary)
                    Text(verbatim: credit.work).font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.leading)
                }
                Spacer(minLength: 8)
                OutsideMark()
            }
            .padding(.horizontal, 18).padding(.vertical, 8).frame(minHeight: 60).contentShape(Rectangle())
            .overlay(alignment: .top) { if !first { Rectangle().fill(look.line).frame(height: 1).padding(.horizontal, 18) } }
        }
    }

    var body: some View {
        SettingsColumn(title: "Credits", look: look) {
            SettingCard(look: look) { ForEach(Self.app) { credit in row(credit, first: credit.id == Self.app.first?.id) } }
            SettingCard(look: look) {
                ForEach(Self.resources) { credit in row(credit, first: credit.id == Self.resources.first?.id) }
            }
            SettingNote("Game covers, names and logos belong to their owners and are only here so you can recognise your games. PlayStation and PS5 are trademarks of Sony.")
        }.buttonStyle(.plain)
    }
}

@MainActor private struct LegalPage: View {
    let look: PadLook

    private func row(_ document: LegalDocument, first: Bool = false) -> some View {
        NavigationLink(value: SettingsPage.document(document)) { SettingRow(title: document.title, look: look, first: first) { SettingValue(value: "") } }
    }

    var body: some View {
        SettingsColumn(title: "Licences and Privacy", look: look) {
            SettingCard(look: look) {
                row(.privacy, first: true)
                row(.terms)
                row(.security)
            }
            SettingNote("Deleting something in this app doesn't delete it at GarlicSaves. That is done on their website.")
            SettingCard(look: look) {
                row(.licence, first: true)
                row(.notices)
                row(.titles)
            }
        }.buttonStyle(.plain)
    }
}
