import SwiftUI
import GarlicCore

// A save for another region needs the key of a save from there. This is where somebody picks that one.

/// The chosen save, and the list with the ones that are here and the ways to get another one.
@MainActor struct KeyField: View {
    @ObservedObject var model: Model
    let look: PadLook
    /// The version of the game the key is for.
    let game: String
    @Binding var choice: KeySource?
    private enum Way: String, Identifiable {
        case files, community, console
        var id: String { rawValue }
    }
    @State private var way: Way?
    /// What was here before the import from the PS5.
    @State private var before: Set<UUID> = []
    @State private var reading = false
    @State private var problem = ""

    private var known: Bool { model.regionKeys[game] != nil }
    private var region: String? { GameTitles.regions.entry(for: game)?.region.placeName }
    private func words(_ save: KeySave) -> String { save.title + ", " + save.detail.prefix(1).lowercased() + save.detail.dropFirst() }
    private func title(_ saves: [KeySave]) -> String {
        switch choice {
        case .here(let id): if let save = saves.first(where: { $0.id == id }) { return words(save) }
        case .file(let file): return file.lastPathComponent + ", encrypted, 1 more job"
        case nil: break
        }
        guard known else { return "Choose a Save" }
        return saves.first { !$0.shut }.map(words) ?? "Known from an earlier save"
    }
    private func isOn(_ save: KeySave, _ saves: [KeySave]) -> Bool {
        if let choice { return choice == .here(save.id) }
        return known && !save.shut && save.id == saves.first { !$0.shut }?.id
    }
    private func read(_ work: @escaping @MainActor () async throws -> Void) {
        reading = true
        problem = ""
        Task {
            defer { reading = false }
            do { try await work() } catch is CancellationError {} catch { problem = error.localizedDescription }
        }
    }
    private func choose(_ save: KeySave) {
        if save.shut { choice = .here(save.id); problem = ""; return }
        read { try await model.keySave(save.id, for: game); choice = .here(save.id) }
    }
    private func lines(_ saves: [KeySave]) -> [PanelLine] {
        saves.map { save in PanelLine(save.title, save.detail, id: save.id.uuidString, mark: isOn(save, saves) ? .tick : nil) { choose(save) } } + [
            PanelLine("Import from Files", apart: !saves.isEmpty) { way = .files },
            PanelLine("Import from Community", off: model.signedIn ? nil : "Sign in to GarlicSaves first") { way = .community },
            PanelLine("Import from PS5", off: model.importObstacle) { before = Set(model.keySaves(game).map(\.id)); model.dismissTransfer(); way = .console }]
    }

    var body: some View {
        let saves = model.keySaves(game)
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(region.map { "A Save from \($0)" } ?? "A Save from the New Region").font(.footnote.weight(.medium)).foregroundStyle(.secondary).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                Text("Only its key is used").font(.footnote).foregroundStyle(.secondary)
            }
            PanelButton(look: look, inside: true, lines: { lines(saves) }) { open in
                HStack(spacing: 10) {
                    Text(verbatim: title(saves)).font(.callout.weight(.medium)).foregroundStyle(known || choice != nil ? Color.primary : look.accent).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 8)
                    if reading { ProgressView().controlSize(.small) }
                    Image(systemName: "chevron.down").font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                }.padding(.horizontal, 16).frame(minHeight: 50).background(RoundedRectangle(cornerRadius: Corner.row).fill(open ? Color.primary.opacity(0.18) : look.soft)).contentShape(Rectangle())
            }.disabled(reading)
            if !problem.isEmpty { Text(verbatim: problem).font(.footnote).foregroundStyle(Tone.orange).fixedSize(horizontal: false, vertical: true) }
            if !known {
                Text("Any save from that region works, also someone else’s. Your progress is not mixed with it.").font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .task(id: game) { await model.findKey(game) }
        .sheet(item: $way, onDismiss: arrived) { way in
            switch way {
            case .files:
                FilePicker(folders: true) { files in
                    self.way = nil
                    guard let file = files.first else { return }
                    model.pickingFiles = true
                    read { choice = try await model.keyFile(file, for: game).map { .file($0) } }
                }.ignoresSafeArea()
            case .community: SharedKeyWindow(model: model, look: look, game: game) { self.way = nil; choice = nil }
            case .console: GetWindow(model: model, library: model.library, look: look) { self.way = nil }.modifier(AskRoom(look: look))
            }
        }
    }
    /// A save that came from the PS5 meanwhile is the one that was meant.
    private func arrived() {
        guard !before.isEmpty || !known, choice == nil else { return }
        let new = model.keySaves(game).first { !before.contains($0.id) }
        before = []
        if !known, let new { choose(new) }
    }
}

/// The saves other players shared for this version of the game. The chosen one is only downloaded for its key.
@MainActor struct SharedKeyWindow: View {
    @ObservedObject var model: Model
    let look: PadLook
    let game: String
    /// The key is known now, or somebody closed the window.
    let close: () -> Void
    @StateObject private var store = CommunityStore()
    @State private var problem = ""

    private func get(_ save: CommunitySave) {
        problem = ""
        store.chosen = save
        store.get(model) { slots, place in
            defer { TempFiles.remove([place]) }
            do {
                guard let slot = slots.last else { return }
                model.learn(try SharedSaves.sample(slot))
                close()
            } catch { problem = error.localizedDescription }
        }
    }
    private func row(_ save: CommunitySave) -> some View {
        Button { get(save) } label: {
            HStack(alignment: .firstTextBaseline, spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: save.title).font(.callout.weight(.medium)).foregroundStyle(Color.primary)
                    if store.fetching, store.chosen == save { Text(verbatim: store.progress(save) { model.size($0) }).font(.footnote).foregroundStyle(.secondary).monospacedDigit() }
                    else if !save.about.isEmpty { Text(verbatim: save.about).font(.footnote).foregroundStyle(.secondary).lineLimit(2) }
                }.multilineTextAlignment(.leading)
                Spacer(minLength: 12)
                if let bytes = store.size(save) { Text(verbatim: model.size(bytes)).font(.subheadline).foregroundStyle(.secondary).monospacedDigit() }
            }.padding(.vertical, 12).frame(minHeight: 60).contentShape(Rectangle())
        }.buttonStyle(.plain).hoverEffect(.highlight).disabled(store.fetching).overlay(alignment: .top) { Rectangle().fill(look.line).frame(height: 1) }
    }
    var body: some View {
        // The smallest ones are the fastest, and all of them have the same key.
        let saves = store.saves.sorted { (store.size($0) ?? .max, $0.id) < (store.size($1) ?? .max, $1.id) }
        VStack(spacing: 0) {
            WindowTitle(title: "Import from Community", close: { store.stop(); close() }) { EmptyView() }
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text("Pick any save for \(GameTitles.regions.entry(for: game).map { "the \($0.region.versionName)" } ?? game). Only its key is used, so a small one is enough.").font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).padding(.bottom, 14)
                    if let words = problem.isEmpty ? store.problem : problem { WindowNote(text: Text(verbatim: words), look: look).padding(.bottom, 14) }
                    if store.loading { ProgressView().frame(maxWidth: .infinity, minHeight: 160) }
                    else if saves.isEmpty, store.problem == nil { Text("Nobody has shared a save for this version yet.").font(.subheadline).foregroundStyle(.secondary).frame(maxWidth: .infinity, minHeight: 120) }
                    ForEach(saves) { row($0) }
                }.padding(.horizontal, 26).padding(.vertical, 8)
            }
            if store.fetching { RedButton(title: "Stop", height: ButtonHeight.main, wide: true) { store.stop() }.padding(.horizontal, 26).padding(.top, 12).padding(.bottom, 22) }
        }
        .background(look.raised.ignoresSafeArea()).modifier(WindowSize())
        .onAppear { store.open(game, model: model) }
    }
}

/// Asked before a shared save of another region is changed to the user's own.
@MainActor struct KeyWindow: View {
    @ObservedObject var model: Model
    let look: PadLook
    let game: String
    let cancel: () -> Void
    let go: (KeySource?) -> Void
    @State private var choice: KeySource?

    var body: some View {
        VStack(spacing: 0) {
            WindowTitle(title: "A Save from Your Region", close: cancel) { EmptyView() }
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text("The shared save is from another region. Your game only loads it with the key of a save from your own version, \(game). The app remembers the key, so you only pick one once.")
                        .font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    KeyField(model: model, look: look, game: game, choice: $choice)
                }.padding(.horizontal, 26).padding(.vertical, 8)
            }
            PillButton(title: "Continue", look: look, style: .filled, height: ButtonHeight.main, wide: true) { go(choice) }
                .disabled(choice == nil && model.regionKeys[game] == nil).padding(.horizontal, 26).padding(.top, 12).padding(.bottom, 22)
        }.background(look.raised.ignoresSafeArea()).modifier(WindowSize())
    }
}
