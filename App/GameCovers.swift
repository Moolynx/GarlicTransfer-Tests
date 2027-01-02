import SwiftUI
import UIKit
import ImageIO
import GarlicCore

/// The covers of the games. PlayStation's store is asked once for each game, and then
/// the picture stays on this iPad until somebody wants a new one. A game without a
/// picture is asked for again after an hour, and after that once a day.
private actor CoverShelf {
    static let shared = CoverShelf()

    private struct Miss: Codable {
        var count = 0
        var until = Date.distantPast
    }

    private let folder: URL
    private var missing: [String: Miss]
    private var missingFile: URL { folder.appendingPathComponent("missing.json") }
    private var asking: [String: Task<Data?, Never>] = [:]
    private let store = CoverStore()

    init() {
        folder = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("Covers", isDirectory: true)
        missing = (try? Data(contentsOf: folder.appendingPathComponent("missing.json"))).flatMap { try? JSONDecoder().decode([String: Miss].self, from: $0) } ?? [:]
    }

    func cover(_ game: String, new: Bool = false) async -> Data? {
        guard let title = GameTitles.covers[game] else { return nil }
        // Versions of a game for other regions share one picture.
        let key = title.concept, file = folder.appendingPathComponent(key + ".jpg"), old = try? Data(contentsOf: file)
        if !new, old != nil || (missing[key]?.until ?? .distantPast) > Date() { return old }
        if let task = asking[key] { return await task.value ?? old }
        let task = Task { await store.picture(for: title) }
        asking[key] = task
        let picture = await task.value
        asking[key] = nil

        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if let picture {
            try? picture.write(to: file, options: .atomic)
            guard missing.removeValue(forKey: key) != nil else { return picture }
        } else {
            guard old == nil else { return old }
            let count = (missing[key]?.count ?? 0) + 1
            missing[key] = Miss(count: count, until: Date().addingTimeInterval(count == 1 ? 3600 : 86_400))
        }
        try? JSONEncoder().encode(missing).write(to: missingFile, options: .atomic)
        return picture
    }
}

/// PlayStation's store. It only hears which game a picture is wanted of.
private actor CoverStore {
    private var busy = 0
    private var line: [CheckedContinuation<Void, Never>] = []
    private let session: URLSession = {
        let settings = URLSessionConfiguration.ephemeral
        settings.timeoutIntervalForRequest = 15
        settings.httpShouldSetCookies = false
        settings.urlCache = nil
        return URLSession(configuration: settings)
    }()

    /// Two at a time, however large the library is.
    func picture(for title: StoreCovers.Title) async -> Data? {
        if busy < 2 { busy += 1 } else { await withCheckedContinuation { line.append($0) } }
        defer { if line.isEmpty { busy -= 1 } else { line.removeFirst().resume() } }
        var places = await places(of: title)
        if let known = title.fallback, !places.contains(known) { places.append(known) }
        for place in places.prefix(3) { if let data = await load(URLRequest(url: place), atMost: 12 << 20), let picture = Self.small(data) { return picture } }
        return nil
    }

    private func load(_ request: URLRequest, atMost limit: Int) async -> Data? {
        guard let (data, answer) = try? await session.data(for: request), (answer as? HTTPURLResponse)?.statusCode == 200, data.count <= limit else { return nil }
        return data
    }

    /// The store's own page of a game, the way its website asks for it. The long number names the question.
    private func places(of title: StoreCovers.Title) async -> [URL] {
        var address = URLComponents(string: "https://web.np.playstation.com/api/graphql/v1/op")
        address?.queryItems = [
            URLQueryItem(name: "operationName", value: "metGetConceptById"),
            URLQueryItem(name: "variables", value: #"{"conceptId":"\#(title.concept)"}"#),
            URLQueryItem(name: "extensions", value: #"{"persistedQuery":{"version":1,"sha256Hash":"cc90404ac049d935afbd9968aef523da2b6723abfb9d586e5f77ebf7c5289006"}}"#),
        ]
        guard let url = address?.url else { return [] }
        var request = URLRequest(url: url)
        for (name, value) in ["Content-Type": "application/json", "Origin": "https://store.playstation.com", "Referer": "https://store.playstation.com/", "X-PSN-Store-Locale-Override": title.locale] {
            request.setValue(value, forHTTPHeaderField: name)
        }
        return await load(request, atMost: 2 << 20).map { StoreCovers.covers(inStorePage: $0, concept: title.concept) } ?? []
    }

    /// As large as a tile on the screen needs it. Wide pictures are banners, not covers.
    private static func small(_ data: Data) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 720] as CFDictionary),
              Double(image.width) <= Double(image.height) * 1.15 else { return nil }
        return UIImage(cgImage: image).jpegData(compressionQuality: 0.8)
    }
}

/// Covers that are on the screen already, and the button that gets all of them again.
@MainActor final class GameCovers: ObservableObject {
    static let shared = GameCovers()
    /// Goes up after a refresh, so that every cover on the screen is read again.
    @Published private(set) var version = 0
    @Published private(set) var refreshing = false
    private let images = NSCache<NSString, UIImage>()

    func ready(_ game: String) -> UIImage? { images.object(forKey: game as NSString) }
    /// The pictures inside the saves that were shown already, by their place.
    private let own = NSCache<NSURL, UIImage>()
    func ready(own file: URL?) -> UIImage? { file.flatMap { own.object(forKey: $0 as NSURL) } }
    fileprivate func load(own file: URL?) async -> UIImage? {
        guard let file, let image = await Task.detached(priority: .utility, operation: { UIImage(contentsOfFile: file.path) }).value else { return nil }
        own.setObject(image, forKey: file as NSURL)
        return image
    }

    func load(_ game: String, new: Bool = false) async -> UIImage? {
        if !new, let image = ready(game) { return image }
        guard let data = await CoverShelf.shared.cover(game, new: new), let image = await UIImage(data: data)?.byPreparingForDisplay() else { return nil }
        images.setObject(image, forKey: game as NSString)
        return image
    }

    /// A long pull on the page with all games. PlayStation is not asked more than once an hour this way.
    /// - Returns: what to say about it.
    func pulled(_ games: [String]) -> String {
        let key = "coversPulled", last = UserDefaults.standard.double(forKey: key), now = Date().timeIntervalSince1970
        guard !refreshing else { return "Loading cover art" }
        guard now - last >= 3600 || now < last else { return "Cover art is up to date" }
        UserDefaults.standard.set(now, forKey: key)
        refresh(games)
        return "Loading cover art"
    }

    /// The old covers stay until the new ones are here.
    func refresh(_ games: [String]) {
        let games = Set(games.filter(GameID.isPS5))
        guard !refreshing, !games.isEmpty else { return }
        refreshing = true
        Task {
            for game in games.sorted() { _ = await load(game, new: true) }
            version += 1
            refreshing = false
        }
    }
}

/// A game's cover. Without one, the picture inside the save, then a plain tile.
struct CoverPicture: View {
    let titleID: String
    let accent: Color
    let enabled: Bool
    var width: CGFloat? = 44
    var height: CGFloat? = 64
    var corner: CGFloat = Corner.small
    /// Large tiles show the name when there is no cover.
    var name: String?
    var picture: URL?
    @ObservedObject private var covers = GameCovers.shared
    @State private var cover: UIImage?
    @State private var own: UIImage?

    /// Always the same colour for the same game.
    static func tone(_ titleID: String) -> Color {
        let tones: [(hue: Double, strength: Double)] = [(0.02, 0.62), (0.52, 0.45), (0.75, 0.45), (0.33, 0.4), (0.60, 0.5), (0.09, 0.6), (0.92, 0.45)]
        let tone = tones[titleID.unicodeScalars.reduce(0) { ($0 * 31 + Int($1.value)) % 997 } % tones.count]
        return Color(hue: tone.hue, saturation: tone.strength, brightness: 0.4)
    }

    @ViewBuilder private var art: some View {
        let tone = Self.tone(titleID)
        if let image = (enabled ? cover ?? covers.ready(titleID) : nil) ?? own ?? covers.ready(own: picture) {
            Image(uiImage: image).resizable().scaledToFill()
        } else if let name {
            tone.overlay(alignment: .bottomLeading) {
                Text(verbatim: name).font(.headline.weight(.medium)).foregroundStyle(.white).lineLimit(4).multilineTextAlignment(.leading).padding(14)
            }
        } else {
            tone.overlay { Image(systemName: "gamecontroller.fill").font(.system(size: height.map { min(20, $0 * 0.4) } ?? 34)).foregroundStyle(.white.opacity(0.9)) }
        }
    }

    var body: some View {
        // The picture fills the room it gets, and never asks for more.
        Color.clear.frame(width: width, height: height).frame(maxWidth: width == nil ? .infinity : nil, maxHeight: height == nil ? .infinity : nil)
            .overlay { art }.clipShape(RoundedRectangle(cornerRadius: min(corner, (width ?? 200) / 4))).accessibilityHidden(true)
            .task(id: "\(titleID) \(enabled) \(covers.version) \(picture?.path ?? "")") {
                own = await covers.load(own: picture)
                let image = enabled ? await covers.load(titleID) : nil
                if !Task.isCancelled { cover = image }
            }
    }
}
/// The cover as it is known already, for one that moves. It loads nothing.
struct CoverStill: View {
    let titleID: String
    let enabled: Bool
    let picture: URL?
    var body: some View {
        Color.clear.overlay {
            if let image = (enabled ? GameCovers.shared.ready(titleID) : nil) ?? GameCovers.shared.ready(own: picture) { Image(uiImage: image).resizable().scaledToFill() }
            else { CoverPicture.tone(titleID).overlay { Image(systemName: "gamecontroller.fill").font(.system(size: 34)).foregroundStyle(.white.opacity(0.9)) } }
        }.clipped()
    }
}
