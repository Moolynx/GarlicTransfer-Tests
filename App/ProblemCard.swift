import SwiftUI
import GarlicCore

/// A failure in plain words, with the original message one tap away.
struct ProblemCard:View {
    @AppStorage("privacyMode") private var privacyMode=false
    @ObservedObject var model:Model
    let style:LibraryStyle
    /// Leave the filled button to the page.
    var quiet=false
    @State private var showDetails=false
    private func detailed(_ problem:PlainProblem)->Bool {problem.advice==problem.technical}
    var body:some View {
        if let problem=model.problem {
            VStack(alignment:.leading,spacing:8) {
                HStack(alignment:.top,spacing:10) {
                    Image(systemName:"exclamationmark.triangle").foregroundStyle(Tone.orange).accessibilityHidden(true)
                    VStack(alignment:.leading,spacing:3) {
                        Text(verbatim:problem.title).font(.subheadline.weight(.semibold))
                        Text(model.shown(problem.advice, privacy: privacyMode && detailed(problem))).font(.subheadline).foregroundStyle(.secondary)
                    }
                    Spacer(minLength:4)
                    Button {model.dismissProblem()} label:{
                        Image(systemName:"xmark").font(.caption.weight(.semibold)).foregroundStyle(.secondary).frame(width:32,height:32).contentShape(Rectangle())
                    }.accessibilityLabel(Text("Dismiss"))
                }
                if problem.priorityHelps {
                    Link(destination:GarlicPages.plans) {Label("Get Priority",systemImage:"arrow.up.right").font(.subheadline.weight(.medium)).foregroundStyle(style.accent).frame(minHeight:44)}.padding(.leading,28)
                }
                if showDetails {
                    Text(model.shown(problem.technical, privacy: privacyMode)).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                }
                HStack(spacing:16) {
                    if problem.canRetry && model.canRetryProblem {
                        if quiet {Button("Try Again") {model.retryProblem()}.foregroundStyle(Color.primary)}
                        else {Button("Try Again") {model.retryProblem()}.modifier(MainButton(color:style.button))}
                    }
                    if !detailed(problem) {
                        Button(LocalizedStringKey(showDetails ? "Hide Details" : "Show Details")) {withAnimation(Motion.glide) {showDetails.toggle()}}.foregroundStyle(quiet ? Color.secondary : style.accent)
                    }
                }.font(.subheadline).padding(.leading,28)
            }.buttonStyle(.borderless).tint(quiet ? Color.primary : style.accent)
        }
    }
}
