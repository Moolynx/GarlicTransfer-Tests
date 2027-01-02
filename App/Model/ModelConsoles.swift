import Foundation
import GarlicCore

/// What the app remembers of the PS5s, apart from the pairings.
enum LastPS5 {
    static let address = "lastPS5Address", host = "lastPS5"
    /// PS5s somebody took off the list. They are not chosen by themselves again.
    private static let forgottenKey = "forgottenPS5s"
    static var forgotten: Set<String> {
        get { Set(UserDefaults.standard.stringArray(forKey: forgottenKey) ?? []) }
        set { UserDefaults.standard.set(newValue.sorted(), forKey: forgottenKey) }
    }
}

extension NearbyPS5 {
    var isPaired: Bool { Pairings.exists(host) }
    /// "12400000" is system version 12.40.
    var version: String? {
        guard firmware.utf8.count == 8, firmware.allSatisfy(\.isNumber), let main = Int(firmware.prefix(2)) else { return nil }
        return "system version \(main).\(firmware.dropFirst(2).prefix(2))"
    }
}

/// Finding a PS5 and keeping an eye on it.
extension Model {
    enum Search {
        /// By itself, while nothing else goes on.
        case quiet
        /// The one that was used last, or else all of them.
        case again
        case everywhere
        /// At the address that was typed.
        case address
    }

    /// The app is not busy with a PS5, so another one may be chosen.
    var canManageConsoles: Bool { !transferring && !searching }

    /// Everything the settings list: what answered, and the one in use.
    var consoles: [NearbyPS5] {
        var all = located
        if let selectedConsole, !all.contains(where: { $0.host == selectedConsole.host }) { all.append(selectedConsole) }
        return all.sorted { ($0.name.lowercased(), $0.host) < ($1.name.lowercased(), $1.host) }
    }
    func isSelected(_ console: NearbyPS5) -> Bool { selectedConsole?.host == console.host }
    var isPaired: Bool { selectedConsole?.isPaired ?? false }

    private var lastHost: String? { selectedConsole?.host ?? UserDefaults.standard.string(forKey: LastPS5.host) }

    // MARK: What the PS5 told

    /// An upload needs the PS5's own list. The app gets it with every download.
    var knowsPS5: Bool { (UICheckSeed.active && !Chain.on) || (selectedConsole.map { PS5Memory.exists($0.host, in: ps5Folder) } ?? false) }

    /// The games with saves on the PS5, from the last time it was connected.
    var gamesOnPS5: [String] { lastHost.flatMap { knownGames[$0] } ?? [] }
    /// The games with saves in this app.
    var gamesHere: [String] { Array(Set(downloads.map(\.game))).sorted() }

    /// Reads the list from the storage once, because pages ask for it all the time.
    private func learnGames() {
        guard let host = lastHost, knownGames[host] == nil else { return }
        let folder = ps5Folder
        Task {
            let games = try? await aside { try PS5Memory.load(host, in: folder).games }
            if knownGames[host] == nil { knownGames[host] = games ?? [] }
            await learnOwners(host)
        }
    }
    /// Which version of a game its saves are from, for the flags.
    func learnOwners(_ host: String) async {
        let folder = ps5Folder
        let owners = try? await aside { try PS5List(PS5Memory.load(host, in: folder).list).owners }
        if let owners { GameRegions.shared.learn(owners) }
    }

    // MARK: Choosing

    func choose(_ console: NearbyPS5) {
        guard canManageConsoles else { return }
        LastPS5.forgotten.remove(console.host)
        use(consoles.first { $0.host == console.host } ?? console)
    }

    private func use(_ console: NearbyPS5?) {
        missed = 0
        selectedConsole = console
        if console != nil { waitingSince = Date() }
        nextSearch = Date().addingTimeInterval(searchPause)
        guard let console else { return }
        typedAddress = console.address
        UserDefaults.standard.set(console.address, forKey: LastPS5.address)
        UserDefaults.standard.set(console.host, forKey: LastPS5.host)
        learnGames()
    }

    func forget(_ console: NearbyPS5) {
        guard canManageConsoles else { return }
        do { try Pairings.forget(console.host) } catch { fileNotice = FileNotice(title: "Could not forget this PS5", message: error.localizedDescription); return }
        LastPS5.forgotten.insert(console.host)
        if lastHost == console.host {
            for key in [LastPS5.host, LastPS5.address] { UserDefaults.standard.removeObject(forKey: key) }
            typedAddress = ""
            use(nil)
            remember([])
        }
        nextSearch = Date().addingTimeInterval(15)
        // The Keychain does not tell the pages that something changed.
        objectWillChange.send()
    }

    // MARK: Looking

    /// Until the next look.
    private var searchPause: TimeInterval { selectedConsole != nil ? 15 : 5 }
    /// A PS5 that did not answer for five minutes is off, and asking on and on would only use the battery.
    private var gaveUp: Bool { selectedConsole == nil && Date().timeIntervalSince(waitingSince) >= 300 }

    /// Somebody wants to do something with the PS5, so the app does not wait for the next look.
    func lookNow() {
        guard switches.findPS5, selectedConsole == nil, canManageConsoles else { return }
        waitingSince = Date()
        lastWideSearch = .distantPast
        if searchLoop == nil { keepWatching() }
        search(.quiet)
    }

    /// Looks for the PS5 every now and then while the app is open.
    func watchForPS5() {
        searchLoop?.cancel()
        guard foreground else { searchTask?.cancel(); return }
        learnGames()
        guard switches.findPS5 else { return }
        missed = 0
        waitingSince = Date()
        nextSearch = selectedConsole == nil ? .distantPast : Date().addingTimeInterval(15)
        // Low Power Mode is a wish to save the battery. Windows that need the PS5 still search for it.
        keepWatching()
    }
    /// It ends by itself when the PS5 does not answer, and starts again with the next search somebody asks for.
    private func keepWatching() {
        searchLoop?.cancel()
        searchStopped = false
        guard foreground, switches.findPS5, !lowPower else { return }
        searchLoop = Task { [weak self] in
            while !Task.isCancelled {
                if let self, gaveUp, !searching, !working {
                    searchStopped = true
                    searchLoop = nil
                    return
                }
                // On its Data Transfer screen a PS5 may not answer, and there it is while somebody uploads.
                var wait = 15.0
                if let self, canManageConsoles, !wantsPorch || selectedConsole == nil {
                    if Date() >= nextSearch {
                        if let selectedConsole, selectedConsole.isPaired { await knock(selectedConsole) } else { search(.quiet); await searchTask?.value }
                    }
                    wait = min(60, max(2, nextSearch.timeIntervalSinceNow))
                }
                try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
            }
        }
    }

    /// Whether the PS5 in use is still there. Nothing on the screen moves for this.
    private func knock(_ console: NearbyPS5) async {
        let answer = (try? await PS5Finder.find(only: console.address, patience: 2.5))?.first { $0.host == console.host }
        guard !Task.isCancelled, canManageConsoles, isSelected(console) else { return }
        if let answer { use(answer); return }
        missed += 1
        nextSearch = Date().addingTimeInterval(5)
        // Once can be bad luck. Its address may be another one now, too.
        if missed > 1 {
            use(nil)
            waitingSince = Date()
            search(.quiet)
        }
    }

    func search(_ how: Search = .again) {
        guard canManageConsoles else { return }
        let typed = typedAddress.trimmingCharacters(in: .whitespacesAndNewlines), last = UserDefaults.standard.string(forKey: LastPS5.address), host = lastHost
        searching = true
        if how != .quiet { selectedConsole = nil; waitingSince = Date() }
        searchStopped = false
        if how == .everywhere { located = [] }
        searchWords = "Searching for your PS5…"
        searchTask = Task {
            defer {
                searching = false
                searchTask = nil
                nextSearch = Date().addingTimeInterval(searchPause)
                if searchLoop == nil { keepWatching() }
            }
            do {
                var found: [NearbyPS5] = [], wide = false
                if how == .address { found = try await PS5Finder.find(only: typed) } else {
                    // Most of the time it is where it was, and answers at once.
                    if how != .everywhere, let last { found = (try? await PS5Finder.find(only: last, patience: 1.5)) ?? [] }
                    let right = found.contains { host == nil ? $0.isPaired : $0.host == host }
                    // Asking everybody takes longer, so it does not happen every few seconds.
                    if !right, how != .quiet || Date().timeIntervalSince(lastWideSearch) > 20 {
                        try Task.checkCancellation()
                        found = try await PS5Finder.find(first: last)
                        wide = true
                        lastWideSearch = Date()
                    }
                }
                try Task.checkCancellation()
                located = wide ? found : located.filter { old in !found.contains { $0.host == old.host || $0.address == old.address } } + found
                use(best(of: found, typed: how == .address, last: host))
                searchWords = selectedConsole != nil ? "Found" : how == .address ? "There is no PS5 at that address." : found.isEmpty ? "Your PS5 was not found." : "Choose the PS5 you want to use."
            } catch is CancellationError { searchWords = "The search was stopped." } catch {
                use(nil)
                searchWords = error.localizedDescription
            }
        }
    }

    /// The PS5 nobody has to be asked about, if there is one.
    private func best(of found: [NearbyPS5], typed: Bool, last: String?) -> NearbyPS5? {
        let found = found.filter { typed || !LastPS5.forgotten.contains($0.host) }, paired = found.filter(\.isPaired)
        if let known = found.first(where: { $0.host == last }) { return known }
        return paired.count == 1 ? paired[0] : found.count == 1 ? found[0] : nil
    }
}
