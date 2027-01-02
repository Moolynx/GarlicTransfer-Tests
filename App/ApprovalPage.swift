import AuthenticationServices
import UIKit

/// The page of GarlicSaves where somebody lets this iPad in.
///
/// It opens inside the app. So the app stays awake while it waits for the answer, and can
/// close the page as soon as the answer is there. GarlicSaves has no way to do that itself.
/// The page is Safari's: the app sees neither what is typed there nor what is on it.
@MainActor final class ApprovalPage: NSObject, ObservableObject, ASWebAuthenticationPresentationContextProviding {
    private var session: ASWebAuthenticationSession?

    func open(_ page: URL) {
        close()
        // Nothing ever comes back through this address, but the system wants to have one.
        let next = ASWebAuthenticationSession(url: page, callbackURLScheme: "garlictransfer") { _, _ in }
        next.presentationContextProvider = self
        session = next
        // Without a window of its own, the page still opens in the browser.
        if !next.start() {
            session = nil
            UIApplication.shared.open(page)
        }
    }

    func close() {
        session?.cancel()
        session = nil
    }

    nonisolated func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        MainActor.assumeIsolated {
            let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            return (scenes.first { $0.activationState == .foregroundActive } ?? scenes.first)?.keyWindow ?? ASPresentationAnchor()
        }
    }
}
