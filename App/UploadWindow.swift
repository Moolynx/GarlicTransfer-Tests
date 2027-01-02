import SwiftUI
import GarlicCore

/// Sending games to the PS5, each in one version: choosing them, getting them ready, the
/// steps at the PS5, and how far they are.
@MainActor struct UploadWindow: View {
    @AppStorage("privacyMode") private var privacyMode = false
    @ObservedObject var model: Model
    let look: PadLook
    @Binding var choice: SendChoice
    /// Nobody knows who these are for, so that is asked first.
    let askWho: (Set<UUID>) -> Void
    /// Closed while the saves were still being made ready, so the app has to come back.
    let hidWhilePreparing: () -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.ask) private var ask
    @State private var choosingGame = false
    @State private var moreCopies = false
    /// The game whose versions are listed again after one was picked.
    @State private var changing: String?
    /// The button was pressed here, so the upload begins as soon as every save is ready.
    @State private var goesOn = false
    @State private var lookingAtPS5 = false
    @State private var narrow = false
    @State private var check: AccountCheck?
    /// A save from the user's own region, for saves of another one.
    @State private var key: KeySource?
    @State private var looks = 0

    private struct AccountKey: Equatable {
        let host: String
        let account: String
        let looks: Int
    }
    /// Whether the PS5 has the user the saves belong to.
    private struct AccountCheck {
        let key: AccountKey
        let problem: String?
    }

    // MARK: What goes

    private var games: [GameEntries] {
        let all = model.gameEntries()
        return choice.games.compactMap { id in all.first { $0.id == id } }
    }
    private func version(_ game: GameEntries) -> GameVersion? {
        if game.versions.count == 1 { return game.versions[0] }
        if let known = choice.versions[game.id], let version = game.versions.first(where: { $0.id == known }) { return version }
        // Of several games the newest copies from the PS5 go, unless somebody picks others.
        return choice.games.count > 1 ? game.current.first { $0.source == .console } ?? game.current.first ?? game.versions.first : nil
    }
    private func plan(_ game: GameEntries) -> SendSet? {
        guard let version = version(game) else { return nil }
        var set = model.sendSet(game, version, back: choice.back[game.id] ?? [])
        set.chosen = choice.title
        return set
    }
    /// Nil while a version still has to be picked. It is also known by then whose saves they are.
    private var plans: [SendSet]? {
        let games = games, sets = games.compactMap { plan($0) }
        return games.isEmpty || sets.count < games.count ? nil : model.signed(sets, for: choice.account)
    }

    // MARK: What is still missing

    private func accountKey(_ sets: [SendSet]?) -> AccountKey? {
        guard let sets, model.isPaired, model.knowsPS5, let host = model.selectedConsole?.host,
              sets.accounts.count == 1, let account = sets.accounts.first, AccountID.belongsToSomebody(account) else { return nil }
        return AccountKey(host: host, account: account, looks: looks)
    }
    private func checking(_ key: AccountKey?) -> Bool { key != nil && check?.key != key }
    private func accountProblem(_ key: AccountKey?) -> String? { check.flatMap { $0.key == key ? $0.problem : nil } }

    private func checkAccount(_ key: AccountKey?) async {
        guard let key else { check = nil; return }
        let problem: String?
        switch await model.users(with: key.account, on: key.host) {
        case 1: problem = nil
        case 0: problem = "These saves are for a user the app hasn't seen on your PS5. Check your PS5 again."
        case nil: problem = "The app couldn't check the users of your PS5. Check your PS5 again."
        default: problem = "Two users of your PS5 have this account. The app can't tell which one is meant."
        }
        guard !Task.isCancelled else { return }
        check = AccountCheck(key: key, problem: problem)
    }
    /// The PS5 has to be seen once, for its users and what it knows about its games.
    private func mustLook(_ key: AccountKey?) -> Bool {
        model.isPaired && model.canDownload && model.keyObstacle == nil && (!model.knowsPS5 || accountProblem(key) != nil)
    }
    /// Edited saves have to be encrypted first, and those jobs wait in the queue.
    private func obstacle(_ sets: [SendSet]) -> String? { sets.isReady ? model.keyObstacle : model.queueObstacle }
    /// The first thing in the way, in words.
    private func reason(_ sets: [SendSet], _ key: AccountKey?) -> String? {
        if model.searching { return "Searching for your PS5…" }
        guard model.selectedConsole != nil else { return "Your PS5 was not found on your network. Turn it on, then search again." }
        if !model.isPaired { return "Pair your PS5 first." }
        if !model.signedIn { return "Sign in to GarlicSaves first." }
        if let obstacle = obstacle(sets) { return obstacle }
        if model.transferring { return model.consoleWaits ? "Disconnect from PS5 first." : "Your PS5 is busy with an import. Upload these when it is done." }
        if model.isLocked(sets.flatMap(\.parts).map(\.entry)) { return "One of these saves is still being worked on. Activity shows how far it is." }
        if sets.severalUsers { return "These games belong to different users of your PS5. Upload them one user at a time." }
        if sets.contains(where: { $0.title == nil }) { return sets.count == 1 ? "Choose the game these saves are for." : "The game of some saves is unknown. Upload those separately." }
        if missingKey(sets) != nil, self.key == nil { return "Pick a save from your own region first." }
        if !model.knowsPS5 { return "The app has to check your PS5 once before it can upload saves." }
        if sets.outside, sets.accounts.isEmpty { return "Choose the account these saves are for." }
        return accountProblem(key)
    }

    /// The user's version of a game that saves are changed to, while nobody knows its key.
    private func missingKey(_ sets: [SendSet]) -> String? { sets.isReady ? nil : sets.compactMap(\.moved).first { model.regionKeys[$0] == nil } }
    @ViewBuilder private func keyPart(_ sets: [SendSet]) -> some View {
        if let game = missingKey(sets), !preparing, !model.transferring { KeyField(model: model, look: look, game: game, choice: $key).id(game).padding(.vertical, 4) }
    }

    // MARK: Going on

    /// Everything there is of a game here. Saves from another region go to the user's own version of it.
    private func versions(_ title: String?, _ game: GameEntries) -> [GameVersion] {
        guard let title, title != game.id else { return game.versions }
        return game.versions + (model.gameEntries().first { $0.id == title }?.versions ?? [])
    }
    private var preparing: Bool { model.readying || goesOn }
    private func go(_ sets: [SendSet]) {
        model.dismissProblem()
        guard !sets.isReady else { return model.startUpload(sets) }
        // Edits go back to the account each save came from.
        let edited = sets.toEncrypt
        guard sets.outside || edited.allSatisfy({ model.originalAccount(of: [$0]) != nil }) else { return askWho(edited) }
        goesOn = true
        model.makeReady(sets, key: key) { trouble in
            guard trouble == nil else { goesOn = false; return }
            Task { await afterEncrypting() }
        }
        if !model.readying { goesOn = false }
    }
    /// Goes on by itself once every save is ready.
    private func afterEncrypting() async {
        defer { goesOn = false }
        for _ in 0..<80 {
            // The lists may need a moment to know the results.
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard goesOn else { return }
            guard let sets = plans, sets.isReady else { continue }
            let key = accountKey(sets)
            if checking(key) { continue }
            if reason(sets, key) == nil { model.startUpload(sets) }
            return
        }
    }

    // MARK: Parts of the page

    private var line: some View { Rectangle().fill(look.line).frame(height: 1) }
    private func heading(_ text: LocalizedStringKey) -> some View {
        Text(text).font(.footnote.weight(.medium)).foregroundStyle(.secondary).accessibilityAddTraits(.isHeader)
    }
    private func head(_ name: String, _ id: String, _ detail: Text) -> some View {
        HStack(spacing: 18) {
            CoverPicture(titleID: id, accent: look.accent, enabled: look.covers, width: 62, height: 78, corner: Corner.small, picture: model.library.pictures[id])
            VStack(alignment: .leading, spacing: 6) {
                Text(verbatim: name).font(.body.weight(.medium)).lineLimit(2)
                detail.font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
    }
    private func amount(_ set: SendSet) -> Text {
        let count = set.parts.count
        return (count == 1 ? Text("1 save") : Text("\(count) saves")) + Text(verbatim: ", " + model.size(set.bytes))
    }

    // MARK: Which version

    private func choice(_ version: GameVersion, _ game: GameEntries, on: Bool) -> some View {
        Button {
            if !on { choice.versions[game.id] = version.id; choice.back[game.id] = model.left(game, version, choice.ticked[game.id]) }
            changing = nil
        } label: {
            HStack(spacing: 14) {
                Image(systemName: on ? "largecircle.fill.circle" : "circle").font(.system(size: 21)).foregroundStyle(on ? look.accent : Color.secondary).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: model.moment(version.date)).font(.callout.weight(.medium)).foregroundStyle(Color.primary)
                    Text(verbatim: model.words(version, user: game.shared)).font(.footnote).foregroundStyle(.secondary)
                }.lineLimit(1)
                Spacer(minLength: 0)
            }.padding(.horizontal, 16).frame(minHeight: 60).contentShape(Rectangle())
        }.buttonStyle(.plain).hoverEffect(.highlight).disabled(preparing || model.transferring).accessibilityAddTraits(on ? .isSelected : [])
    }
    private func card(_ versions: [GameVersion], _ game: GameEntries, _ chosen: GameVersion?) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(versions.enumerated()), id: \.element.id) { index, item in
                choice(item, game, on: item.id == chosen?.id).overlay(alignment: .top) { if index > 0 { line.padding(.leading, 51) } }
            }
        }.background(RoundedRectangle(cornerRadius: Corner.card).fill(look.soft.opacity(0.6))).clipShape(RoundedRectangle(cornerRadius: Corner.card))
    }
    /// The version that was picked. The others make room for its saves.
    private func pickedVersion(_ version: GameVersion, _ game: GameEntries) -> some View {
        Button { changing = game.id } label: {
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: model.moment(version.date)).font(.callout.weight(.medium)).foregroundStyle(Color.primary)
                    Text(verbatim: model.words(version, user: game.shared)).font(.footnote).foregroundStyle(.secondary)
                }.lineLimit(1)
                Spacer(minLength: 0)
                Text("Change").font(.subheadline.weight(.medium)).foregroundStyle(Color.primary)
            }.padding(.horizontal, 16).frame(minHeight: 60).background(RoundedRectangle(cornerRadius: Corner.row).fill(look.soft.opacity(0.6))).contentShape(Rectangle())
        }.buttonStyle(.plain).hoverEffect(.highlight).disabled(preparing || model.transferring).accessibilityHint(Text("Shows all versions")).padding(.bottom, 20)
    }
    @ViewBuilder private func versions(_ game: GameEntries, _ chosen: GameVersion?) -> some View {
        let earlier = game.earlier
        // A long list starts with the newest ones, and the one that was chosen.
        let shown = moreCopies || earlier.count <= 4 ? earlier : earlier.enumerated().filter { $0.offset < 3 || $0.element.id == chosen?.id }.map(\.element)
        VStack(alignment: .leading, spacing: 10) {
            Text("Which Version?").font(.callout.weight(.semibold)).accessibilityAddTraits(.isHeader)
            if !game.current.isEmpty {
                heading("Current Copies")
                card(game.current, game, chosen)
            }
            if !shown.isEmpty {
                heading("Earlier Copies").padding(.top, 6)
                card(shown, game, chosen)
            }
            if shown.count < earlier.count { PillButton(title: "Show All \(earlier.count) Earlier Copies", look: look, style: .plain) { moreCopies = true } }
        }.padding(.bottom, 20)
    }

    // MARK: Which saves

    private func state(_ part: SendSet.Part) -> LocalizedStringKey {
        switch part.state {
        case .edited: return part.entry.edited == nil ? "Not encrypted yet" : "Edited"
        case .ready: return "Encrypted"
        case .sent: return "Uploaded before"
        case .untouched: return part.back ? "Original" : "Unchanged"
        }
    }
    private func half(_ name: LocalizedStringKey, _ on: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(name).font(.footnote.weight(.medium)).lineLimit(1).foregroundStyle(on ? Color.primary : Color.secondary)
                .padding(.horizontal, 12).frame(minWidth: 76, minHeight: 36).background { if on { Capsule().fill(look.soft) } }.contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
    }
    private func which(_ part: SendSet.Part, _ game: String) -> some View {
        HStack(spacing: 0) {
            half("Edited", !part.back) { choice.back[game]?.remove(part.id) }
            half("Original", part.back) { choice.back[game, default: []].insert(part.id) }
        }
        .padding(3).background(Capsule().fill(look.ground.opacity(0.6))).fixedSize().disabled(preparing || model.transferring)
        .accessibilityElement(children: .contain).accessibilityLabel(Text(verbatim: part.entry.title))
    }
    /// What a shared save does to the user's own ones, before anything is uploaded.
    @ViewBuilder private func sharedNote(_ set: SendSet) -> some View {
        if set.version.source == .community {
            let title = set.parts.lazy.compactMap { model.line[$0.entry.id]?.shared }.first ?? ""
            VStack(alignment: .leading, spacing: 5) {
                Text(verbatim: title.isEmpty ? "Shared Save" : title).font(.subheadline.weight(.semibold)).lineLimit(2)
                Text("The whole shared save is uploaded and replaces all your saves of this game.\(set.parts.contains { $0.state == .untouched } ? " Only your settings stay." : "")")
                    .font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }.padding(16).frame(maxWidth: .infinity, alignment: .leading).background(RoundedRectangle(cornerRadius: Corner.row).fill(look.soft.opacity(0.6))).padding(.bottom, 18)
        }
    }
    /// Shared saves are gold, whatever was done with them here.
    private func isShared(_ part: SendSet.Part) -> Bool { part.state != .untouched && model.line[part.entry.id]?.community == true }
    private func row(_ part: SendSet.Part, _ game: String) -> some View {
        RoomStack(narrow: narrow && part.choice, below: 8, beside: 14) {
            HStack(spacing: 14) {
                Image(systemName: part.entry.editable == nil || part.back ? "lock" : "lock.open").font(.system(size: 15, weight: .medium))
                    .foregroundStyle(part.entry.editable == nil || part.back ? Color.secondary : Color.primary).frame(width: 20).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Text(verbatim: part.entry.title).font(.subheadline).lineLimit(1).truncationMode(.middle)
                        if part.entry.isBackup { BackupTag(look: look) }
                    }
                    (part.stranger.flatMap { part.state == .edited ? nil : Text(LocalizedStringKey($0)) } ?? Text(isShared(part) && part.entry.edited == nil ? "Shared" : state(part))).font(.footnote).foregroundStyle(part.state.waiting || isShared(part) ? look.accent : Color.secondary)
                }
                Spacer(minLength: 0)
            }
            if part.choice { which(part, game).padding(.leading, narrow ? 34 : 0) }
            else { Text(verbatim: model.size(part.bytes)).font(.footnote).foregroundStyle(.secondary).monospacedDigit() }
        }.padding(.vertical, 8).frame(minHeight: 60)
    }
    private func setting(_ name: LocalizedStringKey, _ value: String, chosen: Bool = true, opens: Bool = false) -> some View {
        HStack(spacing: 8) {
            Text(name).foregroundStyle(Color.primary)
            Spacer(minLength: 12)
            Text(verbatim: value).foregroundStyle(chosen ? Color.secondary : look.accent).lineLimit(1).truncationMode(.middle)
            if opens { Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary) }
        }.font(.subheadline).frame(minHeight: 56).contentShape(Rectangle())
    }
    /// Who the saves go to. Saves from outside can go to anybody on this PS5.
    @ViewBuilder private func account(_ sets: [SendSet]) -> some View {
        if let set = sets.first(where: \.outside) {
            let owners = model.uploadOwners(set.title), target = set.target, opens = owners.count > 1 && sets.allSatisfy(\.outside)
            let name = privacyMode ? "Hidden" : target.map { target in owners.first { $0.account == target }?.name ?? user(set) } ?? "Choose"
            if opens {
                Button { whoIsItFor(owners) } label: { setting("Account", target == nil ? "Choose" : name, chosen: target != nil, opens: true) }.buttonStyle(.plain).disabled(preparing || model.transferring)
            } else { setting("Account", target == nil ? "Not chosen yet" : name) }
        } else if let set = sets.first { setting("Account", user(set)) }
    }
    private func whoIsItFor(_ owners: [SharedOwner]) {
        ask(AppQuestion(title: "Who Is It For?", message: "The saves are signed for this account before they are uploaded.", answers: owners.map { owner in
            AppQuestion.Answer(title: owner.name, detail: owner.own == nil ? "No saves of this game here" : "Has saves of this game here") { choice.account = owner.account }
        }))
    }
    /// What happens to saves of somebody else before they go.
    private func signingNote(_ sets: [SendSet]) -> Text? {
        guard sets.contains(where: { $0.strangers || $0.moved != nil }), let account = sets.accounts.first else { return nil }
        let name = model.personName(account), whose = name.isEmpty ? "your account" : name
        if let game = sets.compactMap(\.moved).first {
            return Text(sets.saves == 1 ? "This save is for another version of the game. It is changed to yours, \(game), and signed for \(whose) before it is uploaded."
                                        : "These saves are for another version of the game. They are changed to yours, \(game), and signed for \(whose) before they are uploaded.")
        }
        if sets.saves == 1 { return Text("This save is signed for \(whose) before it is uploaded.") }
        return Text(sets.count == 1 ? "These saves are signed for \(whose) before they are uploaded." : "The saves from another account are signed for \(whose) before they are uploaded.")
    }
    /// The PS5 user by name, or else the account by the name it has in the settings.
    private func user(_ set: SendSet) -> String {
        if privacyMode { return "Hidden" }
        if set.outside, let target = set.target { let name = model.personName(target); return name.isEmpty ? target : name }
        if !set.version.user.isEmpty { return set.version.user }
        let account = set.accounts.first ?? ""
        return model.accounts.accounts.first { $0.accountID.lowercased() == account }?.name ?? (account.isEmpty ? "Not chosen yet" : account)
    }
    @ViewBuilder private func saves(_ set: SendSet) -> some View {
        sharedNote(set)
        heading("Uploaded Together").padding(.bottom, 8)
        line
        ForEach(set.parts) { part in
            row(part, set.game.id)
            line
        }
        if choice.games.count == 1 {
            account([set])
            line
        }
        if let game = set.moved {
            setting("Game", GameTitles.name(game) + ", " + game)
            line
        } else if set.game.id != set.title {
            Button { choosingGame = true } label: {
                HStack(spacing: 8) {
                    Text("Game").foregroundStyle(Color.primary)
                    Spacer(minLength: 12)
                    Text(verbatim: set.title.map { GameTitles.name($0) + ", " + $0 } ?? "Choose").foregroundStyle(set.title == nil ? look.accent : Color.secondary).lineLimit(1)
                    Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                }.font(.subheadline).frame(minHeight: 56).contentShape(Rectangle())
            }.buttonStyle(.plain).disabled(model.transferring)
            line
        }
    }
    private func trouble(_ sets: [SendSet], _ key: AccountKey?) -> some View {
        Group {
            if !preparing {
                if model.porchNews == .chosen, reason(sets, key) == nil { WindowNote(text: Text("Your PS5 is ready to receive these saves. Tap Upload to PS5."), look: look) }
                if let reason = reason(sets, key), !sets.tooBig {
                    Text(LocalizedStringKey(reason)).font(.subheadline).fixedSize(horizontal: false, vertical: true)
                    if reason == obstacle(sets) { GetPriority(look: look) }
                    if model.selectedConsole == nil, !model.searching { PillButton(title: "Search Again", look: look) { model.search(.again) } }
                }
                if model.transferProblem != nil || model.transferStopped {
                    TransferTrouble(model: model, look: look)
                    TransferDetails(model: model, look: look)
                } else if let problem = model.problem, model.problemIsUpload {
                    WindowNote(text: Text(verbatim: problem.title), look: look)
                    if problem.priorityHelps { GetPriority(look: look) }
                }
            }
        }
    }
    @ViewBuilder private func notes(_ set: SendSet, _ game: GameEntries, _ key: AccountKey?) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if set.tooBig {
                WindowNote(text: Text("These saves are more than 4 GB together. The PS5 cannot accept them at once, and uploading only some could remove the others. Nothing is uploaded."), look: look)
            }
            if let signing = signingNote([set]) { signing.font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 2) }
            if choice.games.count == 1 { keyPart([set]) }
            if set.strangers {
                WindowNote(text: Text(set.parts.count == 1 ? "It replaces your own saves of this game." : "They replace your own saves of this game."), look: look)
            } else if set.version.cloud {
                WindowNote(text: Text("This is a backup from the cloud. It returns the whole game to how it was then."), look: look)
            } else if set.version.source == .console, !set.version.latest {
                WindowNote(text: Text("This is an earlier copy. It returns the whole game to how it was then."), look: look)
            }
            if !set.strangers, set.version.source != .console, set.version.source != .community, model.gamesOnPS5.isEmpty || set.title.map(model.gamesOnPS5.contains) ?? true {
                WindowNote(text: Text("Only \(set.parts.count == 1 ? "this save is" : "these saves are") uploaded. Your PS5 may remove the other saves of this game, so keep your copies."), look: look)
            }
            // A game the PS5 has no saves of has nothing to go back to.
            if !versions(set.title, game).contains(where: { $0.source == .console && !model.isForeign($0) }), model.gamesOnPS5.isEmpty || set.title.map(model.gamesOnPS5.contains) ?? true {
                WindowNote(text: Text("There is no copy of your own saves of this game here. Import them from your PS5 first, so you can go back."), look: look)
            }
            if choice.games.count == 1 { trouble([set], key) }
        }.padding(.top, 16)
    }

    // MARK: Several games

    private func words(_ set: SendSet) -> String {
        let count = set.parts.count, edited = set.parts.filter { $0.state == .edited }.count, ready = set.parts.filter { $0.state == .ready }.count
        let saves = count == 1 ? "1 save" : "\(count) saves"
        return saves + (edited > 0 ? ", \(edited) edited" : ready > 0 ? ", \(ready) ready to upload" : ", no edits")
    }
    /// One of several games: which version goes, and a way to leave it out.
    private func line(_ game: GameEntries, _ set: SendSet?) -> some View {
        let can = game.versions.count > 1 || set?.parts.contains(where: \.choice) == true
        return HStack(spacing: 16) {
            CoverPicture(titleID: game.id, accent: look.accent, enabled: look.covers, width: 48, height: 60, corner: Corner.small, picture: model.library.pictures[game.id])
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: game.name).font(.callout.weight(.medium)).lineLimit(narrow ? 2 : 1)
                if let set {
                    Text(verbatim: "Version from " + model.when(set.version.date, inside: true)).font(.subheadline)
                    Text(verbatim: words(set) + ", " + model.size(set.bytes)).font(.footnote).foregroundStyle(.secondary)
                }
            }.lineLimit(1)
            Spacer(minLength: 0)
            if can { PillButton(title: "Change", look: look, style: .plain) { changing = game.id }.fixedSize() }
            IconButton(symbol: "xmark", name: "Leave Out") {
                // Those that stay keep the version they show.
                for other in games { if let version = version(other) { choice.versions[other.id] = version.id } }
                choice.games.removeAll { $0 == game.id }
                changing = nil
            }.padding(.trailing, -12)
        }
        .disabled(preparing || model.transferring).padding(.vertical, 12).overlay(alignment: .top) { line }.accessibilityElement(children: .contain)
    }
    private func together(_ games: [GameEntries], _ sets: [SendSet], _ key: AccountKey?) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(verbatim: "\(games.count) games, \(sets.saves) saves, \(model.size(sets.bytes))").font(.subheadline).foregroundStyle(.secondary).padding(.bottom, 14)
            ForEach(games) { game in line(game, sets.first { $0.game.id == game.id }) }
            line
            if sets.outside {
                account(sets)
                line
            }
            VStack(alignment: .leading, spacing: 12) {
                if sets.tooBig { WindowNote(text: Text("These games are more than 4 GB together. The PS5 cannot accept that at once. Upload one of them separately."), look: look) } else {
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Image(systemName: "info.circle").font(.system(size: 15)).accessibilityHidden(true)
                        Text("\(games.count == 2 ? "Both are" : "All are") uploaded in one transfer, so your PS5 only restarts once.\(sets.toEncrypt.isEmpty ? "" : " Your edits are encrypted first.")").fixedSize(horizontal: false, vertical: true)
                    }.font(.subheadline).foregroundStyle(.secondary)
                    if let signing = signingNote(sets) { signing.font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
                    keyPart(sets)
                }
                trouble(sets, key)
            }.padding(.top, 16)
        }
    }
    private func footer<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(spacing: 14) { content() }.frame(maxWidth: .infinity).padding(.horizontal, 26).padding(.top, 12).padding(.bottom, 20)
    }
    private func small(_ text: LocalizedStringKey) -> some View {
        Text(text).font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
    }
    @ViewBuilder private func button(_ sets: [SendSet]?, _ key: AccountKey?) -> some View {
        if changing != nil, choice.games.count > 1 {
            PillButton(title: "Done", look: look, height: ButtonHeight.main, wide: true) { changing = nil }
        } else if let sets, changing == nil {
            let waiting = checking(key)
            if mustLook(key), !preparing {
                PillButton(title: "Check My PS5", look: look, style: .filled, height: ButtonHeight.main, wide: true) { model.dismissTransfer(); lookingAtPS5 = true }
            } else {
                PillButton(title: sets.count == 1 ? "Upload to PS5" : "Upload \(sets.count) Games to PS5", look: look, style: .filled, height: ButtonHeight.main, wide: true) { go(sets) }
                    .disabled(preparing || waiting || sets.tooBig || sets.contains { $0.parts.isEmpty } || reason(sets, key) != nil)
            }
            if waiting { HStack(spacing: 10) { ProgressView().controlSize(.small); small("Checking your PS5…") } } else { small("Nothing is uploaded until every save is ready.") }
        } else {
            PillButton(title: "Upload to PS5", look: look, style: .filled, height: ButtonHeight.main, wide: true) {}.disabled(true)
            small("Pick a version first.")
        }
    }
    /// One game with its versions and saves.
    @ViewBuilder private func single(_ game: GameEntries, _ key: AccountKey?) -> some View {
        let set = plan(game).map { model.signed([$0], for: choice.account)[0] }, listing = changing == game.id && choice.games.count == 1
        head(game.name, game.id, set.map { amount($0) } ?? Text("\(game.versions.count) versions on this \(Here.device)")).padding(.bottom, 20)
        if game.versions.count > 1 {
            // Several games come here to change the version, so their versions are all there at once.
            if let version = set?.version, !listing, choice.games.count == 1 { pickedVersion(version, game) } else { versions(game, set?.version) }
        }
        if let set, !listing {
            saves(set)
            notes(set, game, key)
        }
    }
    @ViewBuilder private var review: some View {
        let games = games
        if games.isEmpty { Text("These saves are not on this \(Here.device) any more.").font(.callout).foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity) } else {
            let sets = plans, key = accountKey(sets)
            VStack(spacing: 0) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        if let game = games.count == 1 ? games[0] : games.first(where: { $0.id == changing }) { single(game, key) } else { together(games, sets ?? [], key) }
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 26).padding(.vertical, 8)
                }
                footer { button(sets, key) }
            }
        }
    }

    // MARK: On the way

    /// The PS5 finds this iPad while the saves are still being made ready.
    private var early: Text {
        if model.porchNews == .chosen { return Text("Your PS5 chose this \(Here.device) already. It continues when your saves are ready. If it stops before that, choose this \(Here.device) there once more.") }
        return Text("Your PS5 can find this \(Here.device) already. Choose it there when this window says that your saves are ready.")
    }

    private func step<Extra: View>(_ number: Int, _ title: LocalizedStringKey, _ detail: LocalizedStringKey, @ViewBuilder extra: () -> Extra = { EmptyView() }) -> some View {
        HStack(alignment: .top, spacing: 16) {
            Text(number, format: .number).font(.footnote.weight(.medium)).frame(width: 28, height: 28).background(Circle().fill(look.soft))
            VStack(alignment: .leading, spacing: 5) {
                Text(title).font(.callout.weight(.medium))
                extra()
                Text(detail).font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }.padding(.top, 4)
            Spacer(minLength: 0)
        }.padding(.vertical, 14).overlay(alignment: .top) { line }
    }
    /// Reading and checking, just before the steps.
    private var checkingSaves: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 18) {
                HStack(spacing: 12) { ProgressView().controlSize(.small); Text("Checking your saves").font(.callout) }
                early.font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Text("Nothing is uploaded until every save is ready.").font(.footnote).foregroundStyle(.secondary)
            }.padding(.horizontal, 26).padding(.vertical, 14).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            TransferFooter(model: model, look: look) { dismiss() }
        }
    }
    private var owner: String {
        let user = model.sendSubject?.user ?? ""
        return privacyMode || user.isEmpty ? "their owner" : user
    }
    /// Everything is checked. Now somebody has to go to the PS5.
    private var steps: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    let titles = model.sendSubject?.games.map(\.titleID) ?? []
                    Text("\(titles.count > 1 ? "\(titles.count) games are" : "Your saves are") checked and waiting on this \(Here.device).").font(.subheadline).foregroundStyle(.secondary).padding(.bottom, 16)
                    step(1, "Sign in on the PS5 as \(owner)", "The saves belong to this user. The PS5 does not accept them for any other user.")
                    step(2, titles.count > 1 ? "Delete the saves of these \(titles.count) games on the PS5" : "Delete this game's saves on the PS5", "Settings, Saved Data and Game/App Settings, Saved Data (PS5), Upload or Delete from Console Storage. Otherwise, the PS5 reports that there is nothing to transfer. Your untouched copies are safe on this \(Here.device).") {
                        if titles.count > 1 {
                            VStack(alignment: .leading, spacing: 8) {
                                ForEach(titles, id: \.self) { id in
                                    HStack(spacing: 10) {
                                        CoverPicture(titleID: id, accent: look.accent, enabled: look.covers, width: 24, height: 30, corner: Corner.small, picture: model.library.pictures[id])
                                        Text(verbatim: GameTitles.name(id)).font(.subheadline)
                                    }
                                }
                            }.padding(.vertical, 6)
                        }
                    }
                    step(3, "Open Data Transfer", "Settings, System, System Software, Data Transfer")
                    step(4, "Choose \(PS5Transfers.uploadName)", "The search on your PS5 takes about 30 seconds. If it asks for the power button of the other PS5, wait. This \(Here.device) confirms it automatically. If it asks what to transfer, select only Saved Data.")
                    line
                    HStack(spacing: 16) {
                        StepSign(state: .now, look: look).frame(width: 28)
                        Text(verbatim: model.shown(model.transferStep, privacy: privacyMode)).font(.subheadline).foregroundStyle(.secondary)
                    }.frame(minHeight: 52)
                    line
                    TransferDetails(model: model, look: look)
                }.padding(.horizontal, 26).padding(.vertical, 8)
            }
            TransferFooter(model: model, look: look) { dismiss() }
        }
    }
    private var sending: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    CounterMeter(counter: model.transferCounter, look: look).padding(.top, 4).padding(.bottom, 16)
                    if let subject = model.sendSubject {
                        ForEach(subject.games) { game in SendingGame(counter: model.transferCounter, subject: subject, game: game, picture: model.library.pictures[game.titleID], look: look) }
                    }
                    line
                    TransferDetails(model: model, look: look)
                    Text("Keep this \(Here.device) on and near your router. You can hide this window.").font(.footnote).foregroundStyle(.secondary)
                }.padding(.horizontal, 26)
            }
            TransferFooter(model: model, look: look) { dismiss() }
        }
    }
    private var sent: some View {
        VStack(spacing: 0) {
            VStack(spacing: 12) {
                Image(systemName: "checkmark").font(.system(size: 30, weight: .medium)).foregroundStyle(Tone.green).accessibilityHidden(true)
                Text("Your Saves Are on Your PS5").font(.title3.weight(.semibold))
                Text(model.sendSubject.map { $0.games.count > 1 } == true ? "Load the saves in each game before you delete anything here." : "Load the save in the game before you delete anything here.").font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }.padding(.horizontal, 40).frame(maxHeight: .infinity)
            footer { PillButton(title: "Done", look: look, style: .filled, height: ButtonHeight.main, wide: true) { model.dismissTransfer(); dismiss() } }
        }
    }

    // MARK: The window

    private enum Page { case review, game, getting, checking, steps, sending, sent }
    private var page: Page {
        if model.uploading {
            switch model.sendPhase {
            case .idle, .preparing: return .checking
            case .ready: return .steps
            case .sending, .sent: return .sending
            }
        }
        if model.sendPhase == .sent { return .sent }
        if model.readying { return .getting }
        return choosingGame ? .game : .review
    }
    private var title: LocalizedStringKey {
        switch page {
        case .review: return "Upload to PS5"
        case .game: return "Choose the Game"
        case .getting, .checking: return "Preparing Your Saves"
        case .steps: return "Continue on Your PS5"
        case .sending: return "Uploading to PS5"
        case .sent: return "Uploaded to PS5"
        }
    }
    var body: some View {
        VStack(spacing: 0) {
            WindowTitle(title: title, close: { dismiss() }) {
                if page == .game { PillButton(title: "Back", look: look, style: .plain) { choosingGame = false } }
            }
            switch page {
            case .review: review
            case .game: GameChoice(model: model, look: look) { id in choice.title = id; choosingGame = false }
            case .getting: WorkPage(model: model, work: model.workProgress, look: look, hide: { dismiss() }, only: model.readyingWork, note: early)
            case .checking: checkingSaves
            case .steps: steps
            case .sending: sending
            case .sent: sent
            }
        }
        .background(look.raised.ignoresSafeArea())
        .onGeometryChange(for: Bool.self) { space in space.size.width < 480 } action: { value in narrow = value }
        .sheet(isPresented: $lookingAtPS5, onDismiss: { looks += 1 }) { GetWindow(model: model, library: model.library, look: look) { lookingAtPS5 = false }.modifier(AskRoom(look: look)) }
        .task { await model.followNumbers() }
        .task(id: accountKey(plans)) { await checkAccount(accountKey(plans)) }
        .onAppear { model.lookNow(); model.wantsPorch = true }
        .onChange(of: model.selectedConsole?.host) { _, _ in model.tendPorch() }
        .onDisappear {
            goesOn = false
            model.pickingFiles = false
            if model.readying { hidWhilePreparing() } else { model.wantsPorch = false }
        }
        .modifier(WindowSize())
    }
}

/// A game that is on its way, and how many of its saves are across.
private struct SendingGame: View {
    @ObservedObject var counter: TransferCounter
    let subject: SendSubject
    let game: SendSubject.Game
    let picture: URL?
    let look: PadLook

    var body: some View {
        let count = game.sizes.count, begun = subject.order.contains(game.id), sent = game.sent(subject.done(game, of: counter.now?.done ?? 0))
        HStack(spacing: 14) {
            CoverPicture(titleID: game.titleID, accent: look.accent, enabled: look.covers, width: 34, height: 43, corner: Corner.small, picture: picture)
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: GameTitles.name(game.titleID)).font(.callout.weight(.medium)).lineLimit(1)
                (count == 1 ? Text("1 save") : begun ? Text("\(count) saves, \(sent) of \(count) uploaded") : Text("\(count) saves")).font(.footnote).foregroundStyle(.secondary).monospacedDigit()
            }
            Spacer(minLength: 8)
            if sent == count { Image(systemName: "checkmark").font(.system(size: 14, weight: .semibold)).foregroundStyle(Tone.green).accessibilityLabel(Text("Done")) }
            else if !begun, subject.games.count > 1 { Text("Next").font(.subheadline).foregroundStyle(.secondary) }
        }.frame(minHeight: 60).overlay(alignment: .top) { Rectangle().fill(look.line).frame(height: 1) }
    }
}

/// Encrypted files from outside do not say which game they are for. The user picks
/// one of the games on the PS5, or types its ID.
private struct GameChoice: View {
    @ObservedObject var model: Model
    let look: PadLook
    let choose: (String) -> Void
    @State private var search = ""
    @FocusState private var searching: Bool

    private var games: [String] {
        let ids = Array(Set(model.gamesOnPS5 + model.gamesHere)).filter { GameID.isPS5($0) }
        let found = ids.filter { WordSearch.finds(search, in: [GameTitles.name($0), $0]) }
        return found.sorted { (a: String, b: String) -> Bool in
            let order = GameTitles.name(a).localizedStandardCompare(GameTitles.name(b))
            return order == .orderedSame ? a < b : order == .orderedAscending
        }
    }
    /// Any other game can be typed.
    private var typed: String? {
        let id = search.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        return GameID.isPS5(id) && !games.contains(id) ? id : nil
    }
    private func row(_ id: String) -> some View {
        Button { choose(id) } label: {
            HStack(spacing: 14) {
                CoverPicture(titleID: id, accent: look.accent, enabled: look.covers, width: 34, height: 43, corner: Corner.small, picture: model.library.pictures[id])
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: GameTitles.name(id)).font(.callout.weight(.medium)).foregroundStyle(Color.primary).lineLimit(1)
                    GameBadge(id: id).font(.footnote).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }.frame(minHeight: 62).contentShape(Rectangle())
        }.buttonStyle(.plain).hoverEffect(.highlight).overlay(alignment: .top) { Rectangle().fill(look.line).frame(height: 1) }
    }

    var body: some View {
        let games = games, typed = typed
        VStack(alignment: .leading, spacing: 12) {
            Text("The app cannot read these saves. Pick the game and version they were made with.").font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            SearchField(text: $search, focus: $searching, look: PadLook(ground: look.ground, raised: look.soft, accent: look.accent, button: look.button, onButton: look.onButton, covers: look.covers))
            ScrollView {
                LazyVStack(spacing: 0) {
                    if let typed { row(typed) }
                    ForEach(games, id: \.self) { row($0) }
                    if games.isEmpty, typed == nil {
                        Text("Type the ID of the game, such as PPSA12345.").font(.callout).foregroundStyle(.secondary).frame(maxWidth: .infinity, minHeight: 120)
                    }
                }.padding(.bottom, 20)
            }
        }.padding(.horizontal, 26)
    }
}
