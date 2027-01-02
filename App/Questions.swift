import SwiftUI
import GarlicCore

/// A question of the app. All of them look the same, and every answer says what it does.
struct AppQuestion: Identifiable {
    struct Answer: Identifiable {
        let id = UUID()
        let title: String
        var detail = ""
        /// Deletes or loses something, so it is red.
        var final = false
        let action: () -> Void
    }
    /// One of several to choose from before going on.
    struct Choice: Identifiable {
        let id: String
        let title: String
        var detail = ""
        /// Somebody changed it, so its words are gold.
        var gold = false
    }
    /// Several that can be ticked before going on.
    struct Ticks {
        let list: [Choice]
        let on: Set<String>
        /// What the button says, for this many.
        let button: (Int) -> String
        let go: (Set<String>) -> Void
    }
    var id = UUID()
    let title: String
    var message = ""
    var answers: [Answer] = []
    var choices: [Choice] = []
    /// Gets the choice.
    var go: (String) -> Void = { _ in }
    var ticks: Ticks?
    var cancel = "Cancel"
    var cancelled: () -> Void = {}

    /// Something to know, with nothing to decide.
    static func notice(_ title: String, _ message: String, id: UUID = UUID()) -> AppQuestion { AppQuestion(id: id, title: title, message: message, cancel: "OK") }
}

struct QuestionWindow: View {
    let question: AppQuestion
    let look: PadLook
    let close: () -> Void
    @State private var chosen: String?
    @State private var ticked: Set<String>?
    /// It grows a little while it comes.
    @State private var grown = false
    /// It takes a moment to go, and nobody can answer twice meanwhile.
    @State private var answered = false

    private func answer(_ action: () -> Void) {
        guard !answered else { return }
        answered = true
        close()
        action()
    }
    private func leave() { answer(question.cancelled) }
    private func words(_ title: String, _ detail: String, final: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: title).font(.callout.weight(.medium)).foregroundStyle(final ? Tone.red : Color.primary)
            if !detail.isEmpty { Text(verbatim: detail).font(.footnote).foregroundStyle(.secondary) }
        }.multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
    }
    private func box<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        HStack(spacing: 14) { content() }.padding(.horizontal, 16).padding(.vertical, 12).frame(minHeight: 48)
            .background(RoundedRectangle(cornerRadius: Corner.row).fill(look.soft)).contentShape(Rectangle())
    }
    private func choice(_ choice: AppQuestion.Choice) -> some View {
        let on = chosen == choice.id
        return Button { chosen = choice.id } label: {
            box {
                Image(systemName: on ? "largecircle.fill.circle" : "circle").font(.system(size: 21)).foregroundStyle(on ? look.accent : Color.secondary).accessibilityHidden(true)
                words(choice.title, choice.detail)
            }
        }.buttonStyle(.plain).hoverEffect(.highlight).accessibilityAddTraits(on ? .isSelected : [])
    }
    private var on: Set<String> { ticked ?? question.ticks?.on ?? [] }
    private func tick(_ choice: AppQuestion.Choice) -> some View {
        let state = on.contains(choice.id)
        return Button { ticked = state ? on.subtracting([choice.id]) : on.union([choice.id]) } label: {
            HStack(spacing: 14) {
                TickMark(state: state ? .on : .off, look: look, size: 22).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: choice.title).font(.callout.weight(.medium))
                    if !choice.detail.isEmpty { Text(verbatim: choice.detail).font(.footnote).foregroundStyle(choice.gold ? look.accent : Color.secondary) }
                }.multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }.padding(.vertical, 8).frame(minHeight: 54).contentShape(Rectangle())
        }.buttonStyle(.plain).overlay(alignment: .top) { Rectangle().fill(look.line).frame(height: 1) }.accessibilityAddTraits(state ? .isSelected : [])
    }
    private var list: some View {
        VStack(spacing: 8) {
            ForEach(question.choices) { choice($0) }
            ForEach(question.answers) { one in
                Button { answer(one.action) } label: { box { words(one.title, one.detail, final: one.final) } }.buttonStyle(.plain).hoverEffect(.highlight)
            }
        }
    }
    /// With one answer there are two buttons, and what it does is said above them.
    private var only: AppQuestion.Answer? { question.choices.isEmpty && question.ticks == nil && question.answers.count == 1 ? question.answers[0] : nil }
    @ViewBuilder private var buttons: some View {
        if let ticks = question.ticks {
            let on = on
            HStack(spacing: 10) {
                PillButton(title: LocalizedStringKey(question.cancel), look: look, height: ButtonHeight.main, wide: true, action: leave).keyboardShortcut(.cancelAction)
                PillButton(title: LocalizedStringKey(ticks.button(on.count)), look: look, style: .filled, height: ButtonHeight.main, wide: true) { answer { ticks.go(on) } }.disabled(on.isEmpty)
            }.padding(.top, 14).padding(.bottom, 14)
        } else if let only {
            HStack(spacing: 10) {
                PillButton(title: LocalizedStringKey(question.cancel), look: look, height: ButtonHeight.main, wide: true, action: leave).keyboardShortcut(.cancelAction)
                if only.final { RedButton(title: LocalizedStringKey(only.title), height: ButtonHeight.main, sides: 10, wide: true) { answer(only.action) } } else {
                    PillButton(title: LocalizedStringKey(only.title), look: look, style: .filled, height: ButtonHeight.main, wide: true) { answer(only.action) }
                }
            }.padding(.top, 20).padding(.bottom, 14)
        } else if question.choices.isEmpty {
            PillButton(title: LocalizedStringKey(question.cancel), look: look, style: .plain, wide: true, action: leave).keyboardShortcut(.cancelAction).padding(.top, 6)
        } else {
            HStack(spacing: 10) {
                PillButton(title: LocalizedStringKey(question.cancel), look: look, style: .plain, height: ButtonHeight.main, wide: true, action: leave).keyboardShortcut(.cancelAction)
                PillButton(title: "Continue", look: look, style: .filled, height: ButtonHeight.main, wide: true) {
                    if let chosen { answer { question.go(chosen) } }
                }.disabled(chosen == nil)
            }.padding(.top, 14).padding(.bottom, 12)
        }
    }

    var body: some View {
        ZStack {
            Color.black.opacity(0.5).ignoresSafeArea().onTapGesture(perform: leave).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
                Text(verbatim: question.title).font(.title3.weight(.semibold)).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
                if !question.message.isEmpty { Text(verbatim: question.message).font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).padding(.top, 8) }
                if let only, !only.detail.isEmpty {
                    Text(verbatim: only.detail + (only.detail.hasSuffix(".") ? "" : ".")).font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).padding(.top, 8)
                }
                if let ticks = question.ticks {
                    ScrollView { VStack(spacing: 0) { ForEach(ticks.list) { tick($0) } } }.scrollBounceBehavior(.basedOnSize).fixedSize(horizontal: false, vertical: ticks.list.count < 7).padding(.top, 14)
                }
                // Many users, or a small window with large text.
                if only == nil, !question.choices.isEmpty || !question.answers.isEmpty { ScrollView { list }.scrollBounceBehavior(.basedOnSize).fixedSize(horizontal: false, vertical: question.choices.count < 7).padding(.top, 18) }
                buttons
            }
            .padding(.horizontal, 22).padding(.top, 22).padding(.bottom, 8).frame(maxWidth: 400)
            .background(RoundedRectangle(cornerRadius: Corner.card).fill(look.raised)).padding(20)
            .scaleEffect(grown || Motion.isReduced ? 1 : Motion.small)
            .accessibilityElement(children: .contain).accessibilityAddTraits(.isModal)
        }
        .onAppear {
            chosen = question.choices.first?.id
            withAnimation(Motion.come) { grown = true }
        }
    }
}

extension View {
    /// Asks in front of this page or window.
    func asks(_ question: Binding<AppQuestion?>, _ look: PadLook) -> some View {
        overlay {
            ZStack {
                if let now = question.wrappedValue { QuestionWindow(question: now, look: look) { question.wrappedValue = nil }.id(now.id).transition(.opacity) }
            }.comes(question.wrappedValue != nil)
        }
    }
}

extension Model {
    /// Asked before the PS5 is let go, wherever the button is.
    var disconnectQuestion: AppQuestion {
        let done = getGames.filter { $0.state == .done }.count
        let words = done == 0 ? "" : done == 1 ? "The saves of 1 game have arrived. " : "The saves of \(done) games have arrived. "
        return AppQuestion(title: "Disconnect from PS5?", message: words + "Your PS5 restarts and is then ready to use.", answers: [
            .init(title: "Disconnect", detail: "What has arrived stays here.", final: true) { [weak self] in self?.disconnect() }])
    }
    /// Asked before a transfer with the PS5 ends.
    var stopTransferQuestion: AppQuestion {
        let title: String, detail: String
        switch transferKind {
        case .send: (title, detail) = ("Stop the Upload?", sendPhase == .sending ? "Your PS5 may have only some of the saves then. Upload them again before you play." : "Nothing has been uploaded yet.")
        case .pair: (title, detail) = ("Stop Pairing?", "You can pair again at any time.")
        case .get, nil: (title, detail) = ("Stop the Import?", "What has arrived stays. If your PS5 still shows Data Transfer, restart it.")
        }
        return AppQuestion(title: title, answers: [.init(title: "Stop", detail: detail, final: true) { [weak self] in self?.stopTransfer() }])
    }
    private func verb(_ operation: GarlicCore.Operation?) -> String { operation == .encrypt ? "Encrypting" : operation == .resign ? "Re-signing" : operation == .decrypt ? "Decrypting" : "All Jobs" }
    /// Asked before all the jobs for GarlicSaves end, wherever the button is.
    var stopQuestion: AppQuestion {
        let answers = [AppQuestion.Answer(title: "Stop", detail: "The unfinished ones leave the queue.", final: true) { [weak self] in
            guard let self else { return }
            if busy { stop() } else { Task { await self.takeOut(Set(self.resting.map(\.id))) } }
        }]
        return AppQuestion(title: "Stop \(verb(operation(of: shownWork)))?", message: "Finished saves stay. The others stay on this \(Here.device) as they were.", answers: answers)
    }
    /// Only one of them. The others go on.
    func stopQuestion(_ item: WorkItem) -> AppQuestion {
        let others = line.companions(of: item).count - 1
        return AppQuestion(title: "Stop \(verb(item.operation))?", message: (others > 0 ? "\(others == 1 ? "1 other save is" : "\(others) other saves are") in the same job. " : "") + "The save stays on this \(Here.device) as it was. Other jobs go on.", answers: [
            .init(title: "Stop", detail: "It leaves the queue.", final: true) { [weak self] in self?.drop(item.id) }])
    }
}

/// Lets anything on a page or in a window ask, in front of all of it. A window gets its
/// AskRoom where it is opened, because a view cannot see what it sets for the views inside.
struct AskAction {
    let action: @MainActor (AppQuestion) -> Void
    @MainActor func callAsFunction(_ question: AppQuestion) { action(question) }
}
private struct AskKey: EnvironmentKey { static let defaultValue = AskAction { _ in } }
extension EnvironmentValues {
    var ask: AskAction {
        get { self[AskKey.self] }
        set { self[AskKey.self] = newValue }
    }
}
struct AskRoom: ViewModifier {
    let look: PadLook
    @State private var question: AppQuestion?
    func body(content: Content) -> some View { content.environment(\.ask, AskAction { question = $0 }).asks($question, look) }
}
