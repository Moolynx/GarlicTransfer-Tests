/// What the texts call the device the app runs on.
public enum Here {
    #if os(macOS) || targetEnvironment(macCatalyst)
    public static let device = "Mac"
    public static let system = "macOS"
    #else
    public static let device = "iPad"
    public static let system = "iPadOS"
    #endif
}
