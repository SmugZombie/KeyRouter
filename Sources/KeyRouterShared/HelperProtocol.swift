import Foundation

public enum HelperConstants {
    /// Must match CFBundleIdentifier in Resources/Info.plist.
    public static let appIdentifier = "com.omnilabs.KeyRouter"
    public static let helperIdentifier = "com.omnilabs.KeyRouter.helper"
    /// launchd Label and MachServices name in Resources/LaunchDaemons/<plistName>.
    public static let machServiceName = "com.omnilabs.KeyRouter.helper"
    public static let plistName = "com.omnilabs.KeyRouter.helper.plist"
    /// Passed as locationID when any keyboard with the vendor and product id should be matched.
    public static let anyLocation = -1
}

/// What the app can ask of the root helper.
@objc public protocol HelperProtocol {
    /// The SHA-256 of the helper binary that is running, so the app can restart an outdated helper after a rebuild,
    /// and the helper's Input Monitoring state (an IOHIDAccessType raw value: 0 granted, 1 denied, 2 unknown).
    func hello(reply: @escaping (_ binaryHash: String, _ inputMonitoring: Int32) -> Void)
    /// Seizes the matching keyboard and starts forwarding its keys. Replies with an IOReturn.
    func seize(vendorID: Int, productID: Int, locationID: Int, reply: @escaping (_ result: Int32) -> Void)
    /// Releases the keyboard.
    func releaseKeyboard(reply: @escaping () -> Void)
    /// Exits, so launchd starts the new binary on the next connection.
    func shutdown()
}

/// What the helper sends back to the app.
@objc public protocol HelperClientProtocol {
    /// A key on the seized keyboard: usage page 0x07 (keyboard) or 0x0C (consumer: media keys, knobs).
    func key(page: UInt32, usage: UInt32, down: Bool)
    /// How many matching devices are present. 0 means the keyboard is unplugged.
    func deviceCount(_ count: Int)
}
