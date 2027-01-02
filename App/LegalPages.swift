import SwiftUI

/// The texts that come with the app, by the name of their file.
enum LegalDocument: String, CaseIterable, Identifiable {
    case privacy = "PRIVACY", terms = "TERMS", security = "SECURITY", notices = "THIRD_PARTY_NOTICES", licence = "LICENSE", titles = "PlayStation-Titles-LICENSE"

    var id: String { rawValue }
    var title: LocalizedStringKey {
        switch self {
        case .privacy: return "Privacy"
        case .terms: return "Terms of Use"
        case .security: return "Reporting a Security Problem"
        case .notices: return "Work by Others"
        case .licence: return "GPL-3.0 Licence"
        case .titles: return "PlayStation-Titles Licence"
        }
    }
    /// A licence is shown word for word. The other texts have headings, lists and links.
    var isPlain: Bool { self == .licence || self == .titles }
    var text: String? {
        let kind = self == .licence ? nil : isPlain ? "txt" : "md"
        return Bundle.main.url(forResource: rawValue, withExtension: kind).flatMap { try? String(contentsOf: $0, encoding: .utf8) }
    }

    /// The text that a link in another one leads to.
    init?(link: URL) {
        guard link.absoluteString.hasPrefix(ProjectLinks.files.absoluteString) else { return nil }
        self.init(rawValue: link.deletingPathExtension().lastPathComponent)
    }
}

/// Where this app and its source code live.
enum ProjectLinks {
    static let home = URL(string: "https://github.com/Moolynx/GarlicTransfer")!
    static let files = URL(string: "https://github.com/Moolynx/GarlicTransfer/blob/main/")!
}

/// The pages of GarlicSaves that the app opens.
enum GarlicPages {
    static let dashboard = URL(string: "https://garlicsaves.com/dashboard")!
    static let plans = URL(string: "https://garlicsaves.com/plans/priority")!
    static let account = URL(string: "https://garlicsaves.com/account")!
}

/// One of the texts, readable without a connection.
struct LegalDocumentView: View {
    let document: LegalDocument
    let look: PadLook
    /// Opens another text that this one links to.
    let open: (LegalDocument) -> Void

    private struct Part: Identifiable {
        enum Kind { case title, heading, item, words }
        let id: Int
        let kind: Kind
        let text: String
    }

    /// Paragraphs are separated by empty lines. The line breaks inside them only suit a wide screen.
    private var parts: [Part] {
        let text = (document.text ?? "This text is missing from the app. It is also in the [project on GitHub](\(ProjectLinks.home)).").replacingOccurrences(of: "\r\n", with: "\n")
        if document.isPlain { return text.components(separatedBy: "\n\n").enumerated().map { Part(id: $0, kind: .words, text: $1.trimmingCharacters(in: .newlines)) } }
        var parts: [Part] = []
        for block in text.components(separatedBy: "\n\n") {
            for line in block.hasPrefix("- ") ? block.components(separatedBy: "\n") : [block.replacingOccurrences(of: "\n", with: " ")] {
                let words = line.trimmingCharacters(in: .whitespaces)
                guard !words.isEmpty else { continue }
                let marks: [(String, Part.Kind)] = [("# ", .title), ("## ", .heading), ("- ", .item)]
                let mark = marks.first { words.hasPrefix($0.0) }
                parts.append(Part(id: parts.count, kind: mark?.1 ?? .words, text: String(words.dropFirst(mark?.0.count ?? 0))))
            }
        }
        return parts
    }

    private func words(_ text: String) -> Text {
        guard !document.isPlain, let linked = try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnly), baseURL: ProjectLinks.files) else { return Text(verbatim: text) }
        return Text(linked)
    }
    @ViewBuilder private func row(_ part: Part) -> some View {
        switch part.kind {
        case .title: words(part.text).font(.title2.weight(.semibold)).accessibilityAddTraits(.isHeader)
        case .heading: words(part.text).font(.headline).padding(.top, 12).accessibilityAddTraits(.isHeader)
        case .item:
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Circle().fill(Color.secondary).frame(width: 5, height: 5).accessibilityHidden(true)
                words(part.text)
            }
        case .words: if document.isPlain { words(part.text).font(.system(.footnote, design: .monospaced)) } else { words(part.text).lineSpacing(3) }
        }
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) { ForEach(parts) { row($0).frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled) } }
                .padding(24).frame(maxWidth: 760, alignment: .leading).frame(maxWidth: .infinity)
        }
        .background(look.ground.ignoresSafeArea()).navigationTitle(document.title)
        .environment(\.openURL, OpenURLAction { link in
            guard let next = LegalDocument(link: link) else { return .systemAction }
            open(next)
            return .handled
        })
    }
}
