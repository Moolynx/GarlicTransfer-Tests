import Foundation

/// The version of this app, for people and for reports.
enum AppBuild {
    private static func fact(_ key: String) -> String { Bundle.main.object(forInfoDictionaryKey: key) as? String ?? "?" }
    static let version = fact("GarlicBuildVersion")
    static let number = fact("GarlicBuildNumber")
    static let display = "\(version) (\(number))"
}
