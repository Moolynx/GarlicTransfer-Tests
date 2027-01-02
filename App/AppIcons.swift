import SwiftUI
import UIKit

/// The icons of the app. The names are those of the icon sets in Assets.xcassets,
/// which also stand in project.yml and Scripts/VerifyAppIcons.py.
enum AppIcon:String,CaseIterable,Identifiable {
    case garlicClassic="GarlicClassic"
    case spicyGarlic="SpicyGarlic"
    case chillOnion="ChillOnion"
    case evilOnion="EvilOnion"
    case greenOnion="GreenOnion"
    case onion="OnionIcon"
    var id:String {rawValue}
    /// What iOS calls it. The default icon has no name.
    var alternate:String? {self == .garlicClassic ? nil : rawValue}
    var preview:String {"IconPreview-"+rawValue}
    var title:String {
        switch self {
        case .garlicClassic:return "Blue"
        case .spicyGarlic:return "Red"
        case .chillOnion:return "Teal"
        case .evilOnion:return "Purple"
        case .greenOnion:return "Green"
        case .onion:return "White"
        }
    }
}
/// Which icon the app has. The system is asked once, when the app opens: it answers on the
/// main thread, and not at all while its own message about a new icon is still open.
@MainActor final class AppIconStore:ObservableObject {
    static let shared=AppIconStore()
    @Published private(set) var icon=AppIcon.garlicClassic
    private var read=false
    private init() {}
    /// Goes back to the default when the chosen icon came with an older version and is gone.
    /// iOS only changes the icon of an app that is active, so call it then.
    func start() {
        let app=UIApplication.shared
        guard !read,app.applicationState == .active else{return}
        read=true
        guard let name=app.alternateIconName else{return}
        if let known=AppIcon(rawValue:name) {icon=known} else {app.setAlternateIconName(nil) {_ in}}
    }
    /// Why the icon stayed the same.
    @Published private(set) var problem:String?
    private var changing=false
    func choose(_ next:AppIcon) {
        guard next != icon,!changing else{return}
        guard UIApplication.shared.supportsAlternateIcons else{problem="This copy of the app cannot change its icon.";return}
        changing=true;problem=nil
        Task {
            do {
                try await UIApplication.shared.setAlternateIconName(next.alternate)
                icon=next
            } catch {problem="The icon was not changed. "+error.localizedDescription}
            changing=false
        }
    }
}
