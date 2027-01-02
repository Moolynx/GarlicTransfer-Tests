import SwiftUI
import GarlicCore

// The windows about accounts: adding one, finding its ID, and choosing who saves are for.

// MARK: - Parts

private extension View {
    /// The box around something to type.
    func typingBox(_ look: PadLook) -> some View {
        padding(.horizontal, 16).frame(minHeight: 50).background(RoundedRectangle(cornerRadius: Corner.row).fill(look.soft))
    }
}

/// A small heading inside a window.
private struct WindowLabel: View {
    let text: LocalizedStringKey
    init(_ text: LocalizedStringKey) { self.text = text }

    var body: some View {
        Text(text).font(.footnote.weight(.medium)).foregroundStyle(.secondary).accessibilityAddTraits(.isHeader)
    }
}

/// The main button of a window, below everything else.
private struct WindowButton: View {
    let title: LocalizedStringKey
    var detail: LocalizedStringKey?
    let look: PadLook
    let action: () -> Void

    var body: some View {
        VStack(spacing: 12) {
            PillButton(title: title, look: look, style: .filled, height: ButtonHeight.main, wide: true, action: action)
            if let detail {
                Text(detail).font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            }
        }.padding(.horizontal, 26).padding(.top, 12).padding(.bottom, 22)
    }
}

/// Where an Account ID is typed. Other programs may write the same ID back to front,
/// so that one is shown below it to compare.
@MainActor private struct AccountIDField: View {
    @AppStorage("privacyMode") private var privacyMode = false
    @Binding var text: String
    let look: PadLook

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            PrivateField("16-character Account ID", text: accountDigits($text)).font(.system(.callout, design: .monospaced))
                .textInputAutocapitalization(.never).autocorrectionDisabled().typingBox(look)
            if !privacyMode, let turned = AccountID.reversed(text.trimmingCharacters(in: .whitespacesAndNewlines)) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Some programs show this ID reversed, as")
                    Text(verbatim: turned).monospaced().textSelection(.enabled)
                }.font(.footnote).foregroundStyle(.secondary).padding(.horizontal, 4)
            }
        }
    }
}

/// The saved accounts to choose from, and a box for the ID of anybody else.
@MainActor private struct AccountChoices: View {
    @AppStorage("privacyMode") private var privacyMode = false
    @ObservedObject var model: Model
    let look: PadLook
    /// Nothing means that the ID is typed.
    @Binding var chosen: UUID?
    @Binding var typed: String

    private func row(_ name: String, _ detail: String?, id: UUID?) -> some View {
        let on = chosen == id
        return Button { chosen = id } label: {
            HStack(spacing: 14) {
                Image(systemName: on ? "largecircle.fill.circle" : "circle").font(.system(size: 20))
                    .foregroundStyle(on ? Color.primary : Color.secondary).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: name).font(.callout.weight(.medium)).foregroundStyle(Color.primary).lineLimit(1).truncationMode(.middle)
                    if let detail {
                        Text(verbatim: detail).font(.system(.caption, design: .monospaced)).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.7)
                    }
                }
                Spacer(minLength: 0)
            }.padding(.horizontal, 16).frame(minHeight: 54).contentShape(Rectangle())
        }.buttonStyle(.plain).hoverEffect(.highlight).accessibilityAddTraits(on ? .isSelected : [])
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !model.accounts.accounts.isEmpty {
                VStack(spacing: 0) {
                    ForEach(model.accounts.accounts) { saved in
                        row(model.name(of: saved, privacy: privacyMode), privacyMode ? nil : saved.accountID, id: saved.id)
                    }
                    row("Another Account", nil, id: nil)
                }.background(RoundedRectangle(cornerRadius: Corner.card).fill(look.soft.opacity(0.6))).clipShape(RoundedRectangle(cornerRadius: Corner.card))
            }
            if chosen == nil { AccountIDField(text: $typed, look: look) }
        }
    }
}

// MARK: - Adding and changing an account

/// What the account window starts with. Without an ID it adds a new account.
struct AccountDraft: Identifiable {
    var id: UUID?
    var name = ""
    var accountID = ""
}

@MainActor struct AccountEditorView: View {
    let draft: AccountDraft
    @ObservedObject var model: Model
    let look: PadLook
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var accountID = ""
    @State private var problem: String?
    @State private var finding = false
    @Environment(\.ask) private var ask

    private var title: LocalizedStringKey {
        if finding { return "Find an Account ID" }
        return draft.id == nil ? "Add an Account" : "Change Account"
    }
    private func save() {
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            problem = "Type a name first. Only you see it."
            return
        }
        guard AccountID.valid(accountID.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            problem = "An Account ID has 16 characters, only numbers and the letters a to f."
            return
        }
        do {
            try model.saveAccount(id: draft.id, name: name, accountID: accountID)
            dismiss()
        } catch { problem = error.localizedDescription }
    }

    private var form: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    WindowLabel("Name")
                    PrivateField("Such as your PSN name", text: $name).font(.callout).autocorrectionDisabled().typingBox(look)
                    WindowLabel("Account ID").padding(.top, 8)
                    AccountIDField(text: $accountID, look: look)
                    PillButton(title: "How Do I Find It?", look: look, style: .plain) { finding = true }.padding(.horizontal, 4)
                    if let words = problem ?? model.accountsProblem { WindowNote(text: Text(verbatim: words), look: look) }
                    if let id = draft.id {
                        HStack(spacing: 10) {
                            if model.accounts.defaultID == id { Text("This is your default account.").font(.subheadline).foregroundStyle(.secondary) }
                            else { PillButton(title: "Make Default", look: look) { model.setDefaultAccount(id) } }
                            Spacer(minLength: 0)
                            Button("Delete", role: .destructive) {
                                ask(AppQuestion(title: "Delete This Account?", message: "Your saves stay unchanged.", answers: [
                                    .init(title: "Delete", detail: "It is only taken off this list.", final: true) { model.removeAccount(id); dismiss() }]))
                            }.foregroundStyle(Tone.red).font(.subheadline.weight(.medium)).frame(minHeight: 44)
                        }.disabled(!model.canSaveAccounts).padding(.top, 14)
                    }
                }.padding(.horizontal, 26).padding(.vertical, 8)
            }
            WindowButton(title: "Save", detail: model.canSaveAccounts || model.accountsProblem != nil ? nil : "You can save it when the work is done.", look: look) { save() }
                .disabled(!model.canSaveAccounts)
        }
    }
    private var help: some View {
        ScrollView {
            AccountIDHelp(model: model, look: look, button: "Use") { found in
                if name.isEmpty { name = found.name }
                accountID = found.accountID
                problem = nil
                finding = false
            }.padding(.horizontal, 26).padding(.top, 8).padding(.bottom, 26)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            WindowTitle(title: title, close: { dismiss() }) {
                if finding { PillButton(title: "Back", look: look, style: .plain) { finding = false } }
            }
            if finding { help } else { form }
        }
        .background(look.raised.ignoresSafeArea()).modifier(WindowSize())
        .onAppear {
            name = draft.name
            accountID = draft.accountID
        }
    }
}

// MARK: - Finding an Account ID

/// The settings page with the ways to find an Account ID.
@MainActor struct FindAccountIDPage: View {
    @ObservedObject var model: Model
    let look: PadLook
    @State private var editing: AccountDraft?

    var body: some View {
        SettingsColumn(title: "Find an Account ID", look: look) {
            AccountIDHelp(model: model, look: look, button: "Add") { found in editing = found }
        }.sheet(item: $editing) { draft in AccountEditorView(draft: draft, model: model, look: look).modifier(AskRoom(look: look)) }
    }
}

/// The users this app has met on a PS5, and how to find an ID without one.
@MainActor private struct AccountIDHelp: View {
    @AppStorage("privacyMode") private var privacyMode = false
    @ObservedObject var model: Model
    let look: PadLook
    /// What the button beside a user says.
    let button: LocalizedStringKey
    let use: (AccountDraft) -> Void

    private struct User: Identifiable {
        let id: String
        let name: String
    }
    /// Everybody whose saves came from a PS5 together with their Account ID.
    private var users: [User] {
        var names: [String: String] = [:]
        for file in model.downloads {
            guard let id = file.account, AccountID.belongsToSomebody(id) else { continue }
            names[id] = file.userName
        }
        return names.map { User(id: $0.key, name: $0.value) }.sorted { (a: User, b: User) -> Bool in
            let order = a.name.localizedStandardCompare(b.name)
            return order == .orderedSame ? a.id < b.id : order == .orderedAscending
        }
    }
    private func row(_ user: User, number: Int) -> some View {
        let known = model.accounts.accounts.contains { $0.accountID.lowercased() == user.id }
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: privacyMode ? "User \(number)" : user.name).font(.callout.weight(.medium)).lineLimit(1).truncationMode(.middle)
                Text(verbatim: privacyMode ? "Hidden in Privacy Mode" : user.id).font(.system(.caption, design: .monospaced))
                    .foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.7).textSelection(.enabled)
            }
            Spacer(minLength: 0)
            if known { Text("Added").font(.subheadline).foregroundStyle(.secondary) }
            else { PillButton(title: button, look: look, height: ButtonHeight.row) { use(AccountDraft(name: user.name, accountID: user.id)) } }
        }.padding(.horizontal, 16).frame(minHeight: 62)
    }
    private func way(_ title: LocalizedStringKey, _ text: LocalizedStringKey) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.callout.weight(.medium)).accessibilityAddTraits(.isHeader)
            Text(text).font(.subheadline).foregroundStyle(.secondary)
        }.fixedSize(horizontal: false, vertical: true)
    }

    var body: some View {
        let users = users
        VStack(alignment: .leading, spacing: 22) {
            Text("An Account ID identifies the owner of a save. It is not your PSN name. It has 16 characters, such as 0123456789abcdef.")
                .font(.callout).fixedSize(horizontal: false, vertical: true)
            way("From Your PS5", "Import one of your saves from the PS5. Every user whose saves you imported is listed here.")
            if !users.isEmpty {
                VStack(spacing: 0) {
                    ForEach(Array(users.enumerated()), id: \.element.id) { index, user in row(user, number: index + 1) }
                }.background(RoundedRectangle(cornerRadius: Corner.card).fill(look.soft.opacity(0.6)))
            }
            way("From a Decrypted Save", "Open the menu of the save and choose Details. The Account ID is at the bottom.")
            way("From a PS4", """
                Copy a save to a USB stick in the settings of the PS4. Open the stick on a computer, then the folders PS4 and SAVEDATA. \
                The folder in there has the Account ID as its name.
                """)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Who saves are for

/// Saves that need an account before they can be encrypted.
struct HandoffDraft: Identifiable {
    let id = UUID()
    /// The decrypted saves. All of them are ticked at first.
    let saves: Set<UUID>
    /// Open the upload window when the encrypted saves are ready.
    var thenUpload = false
}

/// One save in the list of the window.
private struct HandoffSave: Identifiable {
    let id: UUID
    let file: String
    let kind: String
    let game: String
    let gameID: String
    let ownerKey: String
    let owner: String
    /// The account in the save itself.
    let account: String?
    /// Saves that came together.
    let batch: String
    let date: Date?
}

/// Saves of one game and one user that came together.
private struct HandoffGroup: Identifiable {
    let id: String
    let first: HandoffSave
    let saves: [HandoffSave]
    var ids: Set<UUID> { Set(saves.map(\.id)) }
    var date: Date? { saves.compactMap(\.date).min() }
    /// Accounts are only named when they are not all the same.
    var mixed: Bool { Set(saves.compactMap(\.account)).count > 1 }
}

/// Finds the saves the window is about.
@MainActor private struct HandoffList {
    let model: Model
    let draft: HandoffDraft
    let originals: [UUID: PS5File]

    init(_ model: Model, _ draft: HandoffDraft) {
        self.model = model
        self.draft = draft
        originals = Dictionary(model.downloads.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    private func original(of item: WorkItem) -> PS5File? { originals[model.rootSave(item.id)] }
    private func fileDate(_ url: URL?) -> Date? {
        (try? url?.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
    }

    private func save(_ item: WorkItem) -> HandoffSave {
        let source = original(of: item)
        var account: String?
        if let known = item.owner, AccountID.belongsToSomebody(known) { account = known.lowercased() }
        let ownerKey: String, owner: String
        if let source {
            ownerKey = "console:" + source.user
            owner = source.userName
        } else if let account {
            ownerKey = "account:" + account
            owner = model.accounts.accounts.first { $0.accountID.lowercased() == account }?.name ?? account
        } else {
            ownerKey = "unknown:" + item.id.uuidString
            owner = "Unknown user"
        }
        let gameID = model.gameID(of: item.id)
        let together = item.batch.uuidString + ":" + (source.map(\.session.uuidString) ?? "imported")
        return HandoffSave(id: item.id, file: item.slot, kind: "Decrypted",
                           game: gameID.map { GameTitles.name($0) } ?? "Saves from Files", gameID: gameID ?? "imported", ownerKey: ownerKey, owner: owner,
                           account: account, batch: together, date: item.finished ?? fileDate(model.result(of: item)))
    }
    var saves: [HandoffSave] { model.items.filter { $0.isDone && $0.operation == .decrypt && draft.saves.contains($0.id) }.map { save($0) } }

    static func groups(_ saves: [HandoffSave]) -> [HandoffGroup] {
        let parts: [String: [HandoffSave]] = Dictionary(grouping: saves) { (save: HandoffSave) -> String in
            [save.kind, save.gameID, save.ownerKey, save.batch].joined(separator: "|")
        }
        let groups = parts.compactMap { (id: String, saves: [HandoffSave]) -> HandoffGroup? in
            let sorted = saves.sorted { $0.file.localizedStandardCompare($1.file) == .orderedAscending }
            return sorted.first.map { HandoffGroup(id: id, first: $0, saves: sorted) }
        }
        return groups.sorted { (a: HandoffGroup, b: HandoffGroup) -> Bool in
            if a.first.game != b.first.game { return a.first.game.localizedStandardCompare(b.first.game) == .orderedAscending }
            if a.first.ownerKey != b.first.ownerKey { return a.first.ownerKey < b.first.ownerKey }
            let x = a.date ?? .distantPast, y = b.date ?? .distantPast
            return x == y ? a.id < b.id : x > y
        }
    }
}

/// Who the saves are for, and which saves.
@MainActor struct ChooseAccountWindow: View {
    @AppStorage("privacyMode") private var privacyMode = false
    let draft: HandoffDraft
    @ObservedObject var model: Model
    let look: PadLook
    /// The chosen saves and the Account ID they are for.
    let submit: ([UUID], String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var ticked: Set<UUID> = []
    @State private var closed: Set<String> = []
    @State private var chosen: UUID?
    @State private var typed = ""
    /// The person picked the account, so the app stops suggesting one.
    @State private var decided = false
    @State private var suggested = ""

    // MARK: The account

    private var target: String {
        if let saved = model.accounts.accounts.first(where: { $0.id == chosen }) { return saved.accountID }
        return typed.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }
    /// The accounts the ticked saves came from, as far as the saves tell.
    private func owners(_ saves: [HandoffSave]) -> Set<String> { Set(saves.filter { ticked.contains($0.id) }.compactMap(\.account)) }
    private func suggest(_ id: UUID?, _ text: String = "") {
        chosen = id
        suggested = text
        typed = text
    }
    /// Starts with the account the saves came from, until the person picks another.
    private func suggestAccount(_ saves: [HandoffSave]) {
        guard !decided else { return }
        let found = owners(saves), standard = model.accounts.defaultID
        guard found.count == 1, let owner = found.first else { return suggest(standard) }
        if let saved = model.accounts.accounts.first(where: { $0.accountID.lowercased() == owner }) {
            suggest(saved.id)
        } else if let standard, !ticked.allSatisfy({ model.cameFromConsole($0) }) {
            // Somebody else made this save. It is most likely meant for this person now.
            suggest(standard)
        } else {
            suggest(nil, owner)
        }
    }
    @ViewBuilder private func account(_ saves: [HandoffSave]) -> some View {
        let found = owners(saves)
        WindowLabel("Who Is It For?")
        AccountChoices(model: model, look: look, chosen: Binding(get: { chosen }, set: { id in
            chosen = id
            decided = true
        }), typed: $typed)
        if found.count > 1 {
            WindowNote(text: Text("These saves come from different accounts. All of them will be for the one you choose here."), look: look)
        } else if let owner = found.first, AccountID.valid(target), owner != target.lowercased() {
            WindowNote(text: Text("This save came from another account. It will only load on the one you choose here."), look: look)
        }
    }

    // MARK: The saves

    private func toggle(_ ids: Set<UUID>) {
        if ids.isSubset(of: ticked) { ticked.subtract(ids) } else { ticked.formUnion(ids) }
    }
    private func about(_ group: HandoffGroup, user: Int) -> String {
        let owner = privacyMode ? "User \(user)" : group.first.owner
        return [group.first.kind, owner, date(group) ?? ""].filter { !$0.isEmpty }.joined(separator: ", ")
    }
    private func date(_ group: HandoffGroup) -> String? { group.date.map { model.when($0) } }
    private func head(_ group: HandoffGroup, user: Int) -> some View {
        let state = SaveTicks.state(group.ids, ticked: ticked, available: group.ids), open = !closed.contains(group.id)
        return HStack(spacing: 10) {
            SaveTickButton(state: state, name: group.first.game, look: look) { toggle(group.ids) }
            CoverPicture(titleID: group.first.gameID, accent: look.accent, enabled: look.covers, width: 34, height: 42, corner: Corner.small,
                               picture: model.library.pictures[group.first.gameID])
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: group.first.game).font(.subheadline.weight(.semibold)).lineLimit(2)
                Text(verbatim: about(group, user: user)).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
            Spacer(minLength: 4)
            Text(verbatim: "\(group.ids.intersection(ticked).count)/\(group.saves.count)").font(.caption).foregroundStyle(.secondary).monospacedDigit().fixedSize()
                .accessibilityLabel(Text("\(group.ids.intersection(ticked).count) of \(group.saves.count) selected"))
            OpenArrow(open: open, name: group.first.game) {
                if open { closed.insert(group.id) } else { closed.remove(group.id) }
            }
        }
    }
    private func row(_ save: HandoffSave, account: Bool) -> some View {
        let name = model.saveName(save.id, file: save.file)
        return HStack(spacing: 10) {
            SaveTickButton(state: ticked.contains(save.id) ? .on : .off, name: name, look: look) { toggle([save.id]) }
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: name).font(.subheadline).lineLimit(1).truncationMode(.middle)
                if account, !privacyMode, let id = save.account {
                    Text(verbatim: id).font(.system(.caption2, design: .monospaced)).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
        }.padding(.leading, 18).contentShape(Rectangle()).onTapGesture { toggle([save.id]) }
    }
    private func card(_ group: HandoffGroup, user: Int) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            head(group, user: user)
            if !closed.contains(group.id) { ForEach(group.saves) { save in row(save, account: group.mixed) } }
        }.padding(.horizontal, 10).padding(.vertical, 8).background(RoundedRectangle(cornerRadius: Corner.card).fill(look.soft.opacity(0.6)))
    }
    @ViewBuilder private func list(_ saves: [HandoffSave]) -> some View {
        let all = Set(saves.map(\.id)), keys = Set(saves.map(\.ownerKey)).sorted()
        HStack {
            WindowLabel("Which Saves?")
            Spacer(minLength: 8)
            if saves.count > 1 {
                let full = all.isSubset(of: ticked)
                PillButton(title: full ? "Select None" : "Select All", look: look, style: .plain, height: ButtonHeight.row) { ticked = full ? [] : all }
            }
        }.padding(.top, 8)
        ForEach(HandoffList.groups(saves)) { group in card(group, user: (keys.firstIndex(of: group.first.ownerKey) ?? 0) + 1) }
    }

    // MARK: The window

    private var note: LocalizedStringKey {
        !draft.thenUpload && !model.startsAtOnce ? "They wait in Activity until you start them." : "Your edits are included. The untouched copies stay unchanged."
    }

    var body: some View {
        let saves = HandoffList(model, draft).saves, all = Set(saves.map(\.id)), count = all.intersection(ticked).count
        let ready = count > 0 && AccountID.valid(target) && model.canManageSaves
        VStack(spacing: 0) {
            WindowTitle(title: draft.thenUpload ? "Encrypt and Upload for…" : "Encrypt for…", close: { dismiss() }) { EmptyView() }
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    account(saves)
                    list(saves)
                }.padding(.horizontal, 26).padding(.vertical, 8)
            }
            WindowButton(title: count == 1 ? "Encrypt 1 Save" : "Encrypt \(count) Saves", detail: note, look: look) {
                submit(saves.filter { ticked.contains($0.id) }.map(\.id), target)
                dismiss()
            }.disabled(!ready)
        }
        .background(look.raised.ignoresSafeArea()).modifier(WindowSize())
        .onAppear { ticked = all; suggestAccount(saves) }
        .onChange(of: ticked) { _, _ in suggestAccount(saves) }
        .onChange(of: typed) { _, text in if text != suggested { decided = true } }
    }
}
