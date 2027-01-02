import SwiftUI
import WebKit
import GarlicCore

/// A value inside a save. The app only shows it and gives it back.
enum EditorValue: Decodable, Hashable {
    case none, yes(Bool), whole(Int64), number(Double), text(String), list([EditorValue]), other

    init(from decoder: Decoder) throws {
        let one = try decoder.singleValueContainer()
        if one.decodeNil() { self = .none }
        else if let value = try? one.decode(Bool.self) { self = .yes(value) }
        else if let value = try? one.decode(Int64.self) { self = .whole(value) }
        else if let value = try? one.decode(Double.self) { self = .number(value) }
        else if let value = try? one.decode(String.self) { self = .text(value) }
        else if let value = try? one.decode([EditorValue].self) { self = .list(value) }
        else { self = .other }
    }
    /// What the engine gets back.
    var plain: Any {
        switch self {
        case .none, .other: return NSNull()
        case .yes(let value): return value
        case .whole(let value): return value
        case .number(let value): return value
        case .text(let value): return value
        case .list(let values): return values.map(\.plain)
        }
    }
    var isOn: Bool {
        switch self {
        case .yes(let value): return value
        case .whole(let value): return value != 0
        case .number(let value): return value != 0
        default: return false
        }
    }
    /// Very large whole numbers come as a text.
    var double: Double? {
        switch self {
        case .whole(let value): return Double(value)
        case .number(let value): return value
        case .text(let value): return Double(value)
        default: return nil
        }
    }
    /// The way a person writes it.
    var words: String {
        switch self {
        case .none, .other: return ""
        case .yes(let value): return value ? "Yes" : "No"
        case .whole(let value): return value.formatted()
        case .number(let value): return value.formatted(.number.precision(.fractionLength(0...3)))
        case .text(let value): return value
        case .list(let values): return values.map(\.words).joined(separator: ", ")
        }
    }
}

/// What the engine cannot do, in a sentence for the page.
struct EditorTrouble: LocalizedError {
    let words: String
    var errorDescription: String? { words }
}

/// Hands the engine its files: its own code, the editor, and the files of saves the app opens.
/// It asks for nothing else, and there is no way to the internet.
@MainActor private final class EditorFileServer: NSObject, WKURLSchemeHandler {
    static let scheme = "editor"
    static func address(_ path: String) -> String { scheme + "://app/" + path }
    /// By the last part of the address.
    private var files: [String: URL] = [:]
    private var open = Set<ObjectIdentifier>()

    /// The address under which the engine finds a file.
    func offer(_ url: URL, as name: String) -> String { files[name] = url; return Self.address(name) }

    func webView(_ web: WKWebView, start task: any WKURLSchemeTask) {
        guard let url = task.request.url else { return }
        let key = ObjectIdentifier(task), name = url.lastPathComponent
        open.insert(key)
        if name == "index.html" {
            answer(task, url, Data("<!doctype html><html><head><meta charset=\"utf-8\"><script src=\"runtime.js\"></script></head><body></body></html>".utf8), "text/html; charset=utf-8")
            return
        }
        let file = name == "runtime.js" ? Bundle.main.url(forResource: "EditorRuntime", withExtension: "js") : files[name]
        Task { [weak self] in
            let data = await Task.detached(priority: .userInitiated) { file.flatMap { try? Data(contentsOf: $0) } }.value
            self?.answer(task, url, data, name.hasSuffix(".js") ? "text/javascript; charset=utf-8" : "application/octet-stream")
        }
    }
    private func answer(_ task: any WKURLSchemeTask, _ url: URL, _ data: Data?, _ kind: String) {
        guard open.remove(ObjectIdentifier(task)) != nil else { return }
        let rules = "default-src 'none'; script-src editor: 'unsafe-eval'; connect-src editor:"
        guard let answer = HTTPURLResponse(url: url, statusCode: data == nil ? 404 : 200, httpVersion: "HTTP/1.1",
                                           headerFields: ["Content-Type": kind, "Content-Length": String(data?.count ?? 0), "Cache-Control": "no-store", "Content-Security-Policy": rules]) else { return }
        task.didReceive(answer)
        task.didReceive(data ?? Data())
        task.didFinish()
    }
    func webView(_ web: WKWebView, stop task: any WKURLSchemeTask) { open.remove(ObjectIdentifier(task)) }
}

/// Runs the editors in a web view that nobody sees. The page of the editor is drawn by the app.
@MainActor final class EditorEngine: NSObject, WKNavigationDelegate {
    /// Nobody waits longer than this for one step.
    private static let patience: UInt64 = 60
    private var web: WKWebView?
    private var server: EditorFileServer?
    private var waiting: CheckedContinuation<Void, Error>?
    private var count = 0
    private(set) var running = false
    /// Goes up with every start. A new engine has not read any editor yet.
    private(set) var life = 0

    private func start() async throws {
        guard web == nil else { return }
        let settings = WKWebViewConfiguration(), server = EditorFileServer()
        settings.websiteDataStore = .nonPersistent()
        settings.setURLSchemeHandler(server, forURLScheme: EditorFileServer.scheme)
        let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 1, height: 1), configuration: settings)
        web.navigationDelegate = self
        web.isUserInteractionEnabled = false
        web.accessibilityElementsHidden = true
        // Outside of a window the system slows it down.
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        (scenes.first { $0.activationState == .foregroundActive } ?? scenes.first)?.keyWindow?.insertSubview(web, at: 0)
        self.web = web
        self.server = server
        life += 1
        if UICheckSeed.active { let now = life; Chain.note("engine started, \(now)"); Task { [weak self] in
            while let self, self.life == now, self.web != nil {
                if FileManager.default.fileExists(atPath: "/tmp/shots/stop-engine") { try? FileManager.default.removeItem(atPath: "/tmp/shots/stop-engine"); self.stop(); Chain.note("engine stopped") }
                try? await Task.sleep(nanoseconds: 300_000_000)
            }
        } }
        guard let page = URL(string: EditorFileServer.address("index.html")) else { return }
        try await withCheckedThrowingContinuation { (next: CheckedContinuation<Void, Error>) in
            waiting = next
            web.load(URLRequest(url: page))
        }
    }
    /// The next step begins with a fresh engine.
    func stop() {
        let left = waiting
        waiting = nil
        web?.navigationDelegate = nil
        web?.stopLoading()
        web?.removeFromSuperview()
        web = nil
        server = nil
        running = false
        left?.resume(throwing: EditorTrouble(words: "The editor stopped."))
    }
    func webView(_ web: WKWebView, didFinish navigation: WKNavigation!) { waiting?.resume(); waiting = nil; running = true }
    func webView(_ web: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { waiting?.resume(throwing: error); waiting = nil }
    func webView(_ web: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { waiting?.resume(throwing: error); waiting = nil }
    func webViewWebContentProcessDidTerminate(_ web: WKWebView) { stop() }
    func webView(_ web: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
        decisionHandler(action.request.url?.scheme == EditorFileServer.scheme ? .allow : .cancel)
    }

    /// The address of a file for the next calls. Only an editor starts the engine, because nothing works without one.
    func offer(_ url: URL, editor: Bool = false) async throws -> String {
        if editor { try await start() }
        count += 1
        guard let server else { throw EditorTrouble(words: "The editor stopped.") }
        return server.offer(url, as: "\(count)" + (editor ? ".js" : ""))
    }
    /// Calls one of the functions in EditorRuntime.js. All of them answer with JSON.
    func call(_ function: String, _ values: [Any]) async throws -> Data {
        guard let web, running else { throw EditorTrouble(words: "The editor stopped.") }
        final class Once { var done = false }
        let once = Once()
        return try await withCheckedThrowingContinuation { (next: CheckedContinuation<Data, Error>) in
            func finish(_ result: Result<Data, Error>) {
                guard !once.done else { return }
                once.done = true
                next.resume(with: result)
            }
            web.callAsyncJavaScript("return await garlic[name](...values)", arguments: ["name": function, "values": values], in: nil, in: .page) { result in
                switch result {
                case .success(let answer): finish(.success(Data(((answer as? String) ?? "null").utf8)))
                case .failure(let error): finish(.failure(EditorTrouble(words: Self.words(error))))
                }
            }
            Task { [weak self] in
                try? await Task.sleep(nanoseconds: Self.patience * 1_000_000_000)
                guard !once.done else { return }
                self?.stop()
                finish(.failure(EditorTrouble(words: "The editor took longer than a minute, so it was stopped.")))
            }
        }
    }
    func ask<Answer: Decodable>(_ function: String, _ values: Any...) async throws -> Answer {
        let data = try await call(function, values)
        return try await Task.detached(priority: .userInitiated) { try JSONDecoder().decode(Answer.self, from: data) }.value
    }
    private static func words(_ error: Error) -> String {
        guard var text = (error as NSError).userInfo["WKJavaScriptExceptionMessage"] as? String else { return "The editor stopped." }
        if let kind = text.range(of: "^[A-Za-z]*Error: ", options: .regularExpression) { text.removeSubrange(kind) }
        return text.isEmpty ? "The editor stopped." : text
    }
}
