import UIKit
@preconcurrency import UserNotifications

/// Tells the user when long work ends while they are in another app. The text
/// never names a save, game or account, because it can appear on a locked screen.
@MainActor enum FinishedNotice {
    static func requestPermission() {
        Task {
            guard await UNUserNotificationCenter.current().notificationSettings().authorizationStatus == .notDetermined else { return }
            _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
        }
    }
    static func post(title:String,body:String) {
        guard UIApplication.shared.applicationState != .active else{return}
        let content=UNMutableNotificationContent()
        content.title=title;content.body=body;content.sound=UNNotificationSound.default
        let request=UNNotificationRequest(identifier:"garlictransfer.finished",content:content,trigger:nil)
        UNUserNotificationCenter.current().add(request,withCompletionHandler:nil)
    }
}
