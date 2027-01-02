import SwiftUI
import GarlicCore

enum PadPage: Hashable {
    case games, community, log, settings
    /// Two pages of the settings that other pages lead to.
    case console, storage
    case game(String)

    /// The pages of the settings are one place.
    fileprivate var place: PadPage {
        switch self {
        case .console, .storage: return .settings
        default: return self
        }
    }
}

/// One page at a time. What is running stands along the bottom.
struct PadRootView<Page: View>: View {
    @ObservedObject var model: Model
    let page: PadPage
    let look: PadLook
    let showWork: () -> Void
    let showTransfer: () -> Void
    let showStatus: () -> Void
    let ask: (AppQuestion) -> Void
    let showLocal: () -> Void
    let showCloud: () -> Void
    let showGame: (String) -> Void
    @ViewBuilder let content: (PadPage) -> Page

    var body: some View {
        VStack(spacing: 0) {
            // Only the way to a game and back is animated. The other pages are there at once.
            ZStack { content(page).id(page.place).transition(.opacity) }.frame(maxWidth: .infinity, maxHeight: .infinity)
            BottomBar(model: model, work: model.workProgress, local: model.localJob, cloud: model.cloud, counter: model.transferCounter, look: look, showWork: showWork, showTransfer: showTransfer, showStatus: showStatus, showLocal: showLocal, showCloud: showCloud, showGame: showGame, ask: ask)
        }
        .background(look.ground.ignoresSafeArea())
        .tint(look.accent)
        .onAppear { model.refreshLibrary() }
    }
}
