import SwiftUI
import GarlicCore

/// Makes copies of saves for another account, for another region of their game, or both.
@MainActor struct RegionWindow: View {
    @AppStorage("privacyMode") private var privacyMode = false
    @ObservedObject var model: Model
    let look: PadLook
    /// Opened on the page of this game, so the window starts with it.
    var start: String?
    /// The work began.
    let begun: () -> Void
    @Environment(\.dismiss) private var dismiss
    @StateObject private var check = RegionCheck()
    @State private var gameID = ""
    @State private var picked: Set<UUID> = []

    private enum Target: Equatable { case same, version(String), typed }
    @State private var target = Target.same
    @State private var typed = ""
    @State private var sure = false
    @State private var key: KeySource?

    /// Nil stands for an ID that is typed.
    @State private var account: UUID?
    @State private var manual = ""
    /// Somebody picked the account, so the app stops suggesting one.
    @State private var decided = false

    // MARK: What there is

    /// A save that can be copied, and what the copy is made from.
    private struct Row: Identifiable {
        let entry: SaveEntry
        let version: GameVersion
        /// The decrypted save with its edits, or else the encrypted one.
        let source: UUID
        /// Whose it is now. Nil when nobody knows.
        let owner: String?
        let foreign: Bool
        var id: UUID { entry.id }
    }
    /// Earlier copies are left out.
    private var games: [GameEntries] { model.gameEntries().filter { !rows($0).isEmpty } }
    private func rows(_ game: GameEntries) -> [Row] {
        let work = model.entryWork()
        return game.current.flatMap { version in
            version.ordered.compactMap { entry -> Row? in
                guard work[entry.id] == nil, let source = entry.editable?.id ?? entry.original?.id ?? entry.result?.id, model.canSign(source) else { return nil }
                return Row(entry: entry, version: version, source: source, owner: model.signedFor(source), foreign: model.isForeign(version))
            }
        }
    }
    private var game: GameEntries? { games.first { $0.id == gameID } ?? games.first }
    private var chosen: [Row] { (game.map(rows) ?? []).filter { picked.contains($0.id) } }
    private var versions: [RegionNames.Entry] { game.map { GameTitles.regions.alternatives(for: $0.id) } ?? [] }

    // MARK: What was chosen

    /// The other version of the game. Nil for the same region.
    private var destination: String? {
        switch target {
        case .same: return nil
        case .version(let id): return id
        case .typed: return typed.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        }
    }
    /// The same, once there is no doubt about it. Its key is needed then.
    private var moved: String? {
        guard let destination, GameID.isPS5(destination), destination != game?.id, target != .typed || match == .matching || sure else { return nil }
        return destination
    }
    private var match: RegionMatch? {
        guard let game, let destination, GameID.isPS5(destination) else { return nil }
        return GameTitles.compare(destination, with: game.id)
    }
    private var accountID: String { (model.accounts.accounts.first { $0.id == account }?.accountID ?? manual.trimmingCharacters(in: .whitespacesAndNewlines)).lowercased() }
    /// The owner of the chosen saves, when it is the same one for all.
    private var owner: String? {
        let owners = Set(chosen.map(\.owner))
        return owners.count == 1 ? owners.first ?? nil : nil
    }
    /// Nothing about the copies would be different.
    private var pointless: Bool { target == .same && owner != nil && owner == accountID }
    private var ready: Bool {
        guard !chosen.isEmpty, AccountID.belongsToSomebody(accountID), model.canDecrypt, model.signedIn, !pointless else { return false }
        return target == .same || moved != nil && !lacksKey
    }
    private var lacksKey: Bool { moved.map { key == nil && model.regionKeys[$0] == nil } ?? false }
    private func choose(_ game: GameEntries) {
        let rows = rows(game)
        gameID = game.id
        target = .same
        typed = ""
        sure = false
        key = nil
        // Somebody else's save is what this is for most of the time. Otherwise the one that was edited last is the likely one.
        let likely = rows.first(where: \.foreign) ?? rows.filter { $0.entry.edited != nil }.max { ($0.entry.edited ?? .distantPast) < ($1.entry.edited ?? .distantPast) } ?? rows.first
        picked = Set([likely?.id].compactMap { $0 })
        suggest()
    }
    /// Starts with the user the saves belong to, or with the own account for saves of somebody else.
    private func suggest() {
        guard !decided else { return }
        if let owner, !chosen.contains(where: \.foreign) {
            if let saved = model.accounts.accounts.first(where: { $0.accountID.lowercased() == owner }) { account = saved.id } else { account = nil; manual = owner }
        } else { account = model.accounts.defaultID; manual = "" }
    }

    // MARK: Which saves

    private func heading(_ text: LocalizedStringKey) -> some View { Text(text).font(.footnote.weight(.medium)).foregroundStyle(.secondary).accessibilityAddTraits(.isHeader) }
    private func head(_ game: GameEntries) -> some View {
        HStack(spacing: 14) {
            CoverPicture(titleID: game.id, accent: look.accent, enabled: look.covers, width: 36, height: 45, corner: Corner.small, picture: model.library.pictures[game.id])
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: game.name).font(.callout.weight(.semibold)).lineLimit(1)
                Text(verbatim: about(game)).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 8)
            if games.count > 1 {
                PanelButton(look: look, inside: true, lines: { games.map { other in PanelLine(other.name, about(other), id: other.id, mark: other.id == game.id ? .tick : nil) { choose(other) } } }) { open in
                    PickLabel(title: "Other Game", open: open, filled: false, look: look, height: 44)
                }.fixedSize()
            }
        }
    }
    private func about(_ game: GameEntries) -> String {
        guard GameID.isPS5(game.id) else { return "From Files, encrypted" }
        return GameTitles.regions.entry(for: game.id).map { $0.region.versionName + ", " + game.id } ?? game.id
    }
    private func detail(_ row: Row) -> String {
        if let edited = row.entry.edited { return "Edited " + model.when(edited, inside: true) }
        let from: String
        switch row.version.source {
        case .console: from = row.foreign ? "From another account" : row.version.cloud ? "From cloud" : "From your PS5"
        case .files, .encrypted: from = row.foreign ? "From another account" : "From Files"
        case .community: from = "Shared save"
        case .region: from = "Region changed"
        case .account: from = "For another account"
        }
        return from + ", " + model.when(row.entry.downloaded, inside: true)
    }
    private func line(_ row: Row) -> some View {
        let on = picked.contains(row.id)
        return Button { if on { picked.remove(row.id) } else { picked.insert(row.id) } } label: {
            HStack(spacing: 14) {
                TickMark(state: on ? .on : .off, look: look, size: 22).accessibilityHidden(true)
                Text(verbatim: row.entry.title).font(.callout).lineLimit(1).truncationMode(.middle)
                if row.entry.isBackup { BackupTag(look: look) }
                Spacer(minLength: 8)
                Text(verbatim: detail(row)).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
            }.frame(minHeight: 40).contentShape(Rectangle())
        }.buttonStyle(.plain).hoverEffect(.highlight).accessibilityAddTraits(on ? .isSelected : [])
    }
    private func saves(_ game: GameEntries) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            head(game).padding(.bottom, 4)
            ForEach(rows(game)) { line($0) }
        }.padding(.horizontal, 16).padding(.vertical, 12).background(RoundedRectangle(cornerRadius: Corner.card).fill(look.soft.opacity(0.6)))
    }

    // MARK: Who it is for

    /// The user of the PS5 the saves are from, when the settings do not have the account.
    private var unsaved: (account: String, name: String)? {
        guard let owner, !chosen.contains(where: \.foreign), !model.accounts.accounts.contains(where: { $0.accountID.lowercased() == owner }) else { return nil }
        let name = chosen.first?.entry.owner ?? ""
        return (owner, privacyMode || name.isEmpty ? "The Same User as Now" : name)
    }
    private var accountName: String {
        if let saved = model.accounts.accounts.first(where: { $0.id == account }) { return model.name(of: saved, privacy: privacyMode) }
        if let unsaved, manual == unsaved.account { return unsaved.name }
        return "Another Account"
    }
    private var accountLines: [PanelLine] {
        func pick(_ id: UUID?, _ text: String) { account = id; manual = text; decided = true }
        var lines = model.accounts.accounts.map { saved in
            PanelLine(model.name(of: saved, privacy: privacyMode), privacyMode ? "" : saved.accountID, id: saved.id.uuidString, mark: account == saved.id ? .tick : nil) { pick(saved.id, "") }
        }
        if let unsaved { lines.append(PanelLine(unsaved.name, privacyMode ? "" : unsaved.account, id: "same", mark: account == nil && manual == unsaved.account ? .tick : nil) { pick(nil, unsaved.account) }) }
        let other = account == nil && manual != unsaved?.account
        return lines + [PanelLine("Another Account", "Type its ID", id: "other", apart: !lines.isEmpty, mark: other ? .tick : nil) { pick(nil, "") }]
    }
    @ViewBuilder private var people: some View {
        heading("Who Is It For?").padding(.top, 4)
        PanelButton(look: look, inside: true, lines: { accountLines }) { open in
            HStack {
                Text(verbatim: accountName).font(.callout.weight(.medium)).foregroundStyle(Color.primary).lineLimit(1)
                Spacer(minLength: 8)
                Image(systemName: "chevron.down").font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
            }.padding(.horizontal, 16).frame(minHeight: 52).background(RoundedRectangle(cornerRadius: Corner.row).fill(open ? Color.primary.opacity(0.18) : look.soft)).contentShape(Rectangle())
        }
        if account == nil, manual != unsaved?.account || manual.isEmpty {
            PrivateField("16-character Account ID", text: accountDigits($manual)).font(.system(.callout, design: .monospaced)).textInputAutocapitalization(.never).autocorrectionDisabled()
                .padding(.horizontal, 16).frame(minHeight: 50).background(RoundedRectangle(cornerRadius: Corner.row).fill(look.soft))
        }
        if pointless {
            Text(chosen.count == 1 ? "This save is for that account already. Choose another account or region." : "These saves are for that account already. Choose another account or region.")
                .font(.footnote).foregroundStyle(Tone.orange).fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: Which region

    private func option(_ title: String, _ value: Target, detail: String? = nil) -> some View {
        let on = target == value
        return Button { if !on { target = value; key = nil } } label: {
            HStack(spacing: 12) {
                Image(systemName: on ? "largecircle.fill.circle" : "circle").font(.system(size: 20)).foregroundStyle(on ? look.accent : Color.secondary).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: title).font(.subheadline.weight(.medium)).lineLimit(1)
                    if let detail { Text(verbatim: detail).font(.caption).foregroundStyle(.secondary) }
                }
                Spacer(minLength: 0)
            }.padding(.horizontal, 16).frame(minHeight: 50).background(RoundedRectangle(cornerRadius: Corner.row).fill(look.soft.opacity(on ? 1.6 : 0.8))).contentShape(Rectangle())
        }.buttonStyle(.plain).hoverEffect(.highlight).accessibilityAddTraits(on ? .isSelected : [])
    }
    @ViewBuilder private var checked: some View {
        switch check.state {
        case .checking: HStack(spacing: 8) { ProgressView().controlSize(.mini); Text("Checking the regions…") }
        case .checked: Text("Regions checked just now")
        case .offline: Text("Offline, using the saved list")
        }
    }
    @ViewBuilder private func regions(_ game: GameEntries) -> some View {
        let list = versions, counts = Dictionary(grouping: list, by: \.region).mapValues(\.count)
        HStack {
            heading("Which Region?")
            Spacer(minLength: 8)
            checked.font(.footnote).foregroundStyle(.secondary)
        }.padding(.top, 4)
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 176), spacing: 10)], spacing: 10) {
            option("Same Region", .same)
            // Some games have several IDs in one region. Only then do they matter.
            ForEach(list) { entry in option(entry.region.placeName, .version(entry.id), detail: (counts[entry.region] ?? 0) > 1 ? entry.id : nil) }
            option("Type an ID", .typed)
        }
        if target == .typed {
            TextField("Such as PPSA21881", text: $typed).font(.callout).textInputAutocapitalization(.characters).autocorrectionDisabled()
                .padding(.horizontal, 16).frame(height: 50).background(RoundedRectangle(cornerRadius: Corner.row).fill(look.soft)).onChange(of: typed) { _, _ in sure = false; key = nil }
            if list.isEmpty { Text("No other region of this game is in the list. The ID is on the game's page in the PlayStation Store.").font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            if destination == game.id { Text("This is the version you have. Choose a different ID.").font(.footnote).foregroundStyle(Tone.orange) } else if let match, match != .matching {
                Text(match == .differentGame ? "This ID looks like another game." : "This ID is not in the list.").font(.footnote).foregroundStyle(Tone.orange)
                Toggle("I checked this ID", isOn: $sure).font(.subheadline).tint(look.accent)
            }
        }
        if let moved { KeyField(model: model, look: look, game: moved, choice: $key).id(moved).padding(.top, 4) }
    }

    // MARK: The window

    private func down(_ place: ScrollViewProxy) {
        guard target != .same else { return }
        Task {
            try? await Task.sleep(nanoseconds: 100_000_000)
            withAnimation(Motion.glide) { place.scrollTo("end", anchor: .bottom) }
        }
    }
    private func go() {
        model.sign(chosen.map(\.source), for: accountID, region: destination, key: key)
        begun()
    }
    private var button: LocalizedStringKey {
        let count = chosen.count
        if target == .same { return count == 1 ? "Re-sign 1 Save" : "Re-sign \(count) Saves" }
        return count == 1 ? "Change Region of 1 Save" : "Change Region of \(count) Saves"
    }
    private var note: LocalizedStringKey {
        if !model.signedIn { return "Sign in to GarlicSaves first." }
        if lacksKey { return "Choose a save from that region first. Only its key goes into your copy." }
        return target == .same ? "This makes a new copy, and yours stays unchanged. It only loads on the account you choose." : "This makes a new copy, and yours stays unchanged. Some games do not load saves from another region."
    }
    var body: some View {
        VStack(spacing: 0) {
            WindowTitle(title: "Region / Re-sign", close: { dismiss() }) { EmptyView() }
            if let game {
                ScrollViewReader { place in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 12) {
                            heading("Which Saves?")
                            saves(game)
                            people
                            // Nobody knows which game saves from outside are for before they are decrypted.
                            if GameID.isPS5(game.id) { regions(game) }
                            Color.clear.frame(height: 1).id("end")
                        }.padding(.horizontal, 26).padding(.vertical, 8)
                    }
                    // What another region needs comes in below, where nobody would see it.
                    .onChange(of: target) { _, _ in down(place) }.onChange(of: moved) { _, _ in down(place) }
                }
                VStack(spacing: 14) {
                    PillButton(title: button, look: look, style: .filled, height: ButtonHeight.main, wide: true, action: go).disabled(!ready)
                    Text(note).font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                }.padding(.horizontal, 26).padding(.top, 12).padding(.bottom, 20)
            } else {
                ContentUnavailableView { Label("No Saves Yet", systemImage: "arrow.left.arrow.right") } description: { Text("Import a save first. Then you can make a copy of it for another account or region.") }.frame(maxHeight: .infinity)
            }
        }
        .background(look.raised.ignoresSafeArea()).modifier(WindowSize())
        .onAppear { if gameID.isEmpty, let first = games.first(where: { $0.id == start }) ?? games.first { choose(first) } }
        .onDisappear { model.pickingFiles = false }
        .onChange(of: picked) { _, _ in suggest() }
        .task { if !UICheckSeed.active { await check.run() } }
    }
}
