// KeyRouterHelper: a launchd daemon that runs as root.
//
// macOS lets only root seize a keyboard (IOHIDManagerOpen with kIOHIDOptionsTypeSeizeDevice returns
// kIOReturnNotPrivileged otherwise). This helper does only that: it seizes the keyboard the app names and
// forwards each key press to the app over XPC. Mapping, layers and sending keys stay in the app.
//
// Only the KeyRouter app signed by the same team as this helper may connect.
// When the app disconnects (quit or crash), the keyboard is released at once.

import CryptoKit
import Darwin
import Foundation
import IOKit.hid
import KeyRouterShared
import Security
import os

let log = Logger(subsystem: HelperConstants.helperIdentifier, category: "helper")

// MARK: Own signature and binary

/// The Team ID this helper was signed with. nil for ad-hoc signatures.
func ownTeamID() -> String? {
    var code: SecCode?
    guard SecCodeCopySelf([], &code) == errSecSuccess, let code else { return nil }
    var staticCode: SecStaticCode?
    guard SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode else { return nil }
    var info: CFDictionary?
    guard SecCodeCopySigningInformation(staticCode, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
          let dict = info as? [String: Any] else { return nil }
    return dict[kSecCodeInfoTeamIdentifier as String] as? String
}

func ownExecutablePath() -> String {
    var buf = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
    let n = proc_pidpath(getpid(), &buf, UInt32(buf.count))
    return n > 0 ? String(cString: buf) : CommandLine.arguments[0]
}

func sha256(ofFile path: String) -> String {
    guard let data = FileManager.default.contents(atPath: path) else { return "" }
    return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
}

/// Hashed at launch: after a rebuild the file on disk changes but this process keeps running the old code.
let binaryHash = sha256(ofFile: ownExecutablePath())

// MARK: Seizing

/// All of its methods run on the main thread.
final class Seizer {
    private var manager: IOHIDManager?
    private weak var owner: Session?
    private var forwarded = 0

    func seize(vendorID: Int, productID: Int, locationID: Int, for session: Session) -> IOReturn {
        release()
        var match: [String: Any] = [
            kIOHIDVendorIDKey: vendorID,
            kIOHIDProductIDKey: productID,
            kIOHIDDeviceUsagePageKey: kHIDPage_GenericDesktop,
            kIOHIDDeviceUsageKey: kHIDUsage_GD_Keyboard,
        ]
        if locationID != HelperConstants.anyLocation { match[kIOHIDLocationIDKey] = locationID }

        let m = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        IOHIDManagerSetDeviceMatching(m, match as CFDictionary)
        let ctx = Unmanaged.passUnretained(self).toOpaque()
        let changed: IOHIDDeviceCallback = { ctx, _, _, _ in
            let me = Unmanaged<Seizer>.fromOpaque(ctx!).takeUnretainedValue()
            // During the removal callback the device can still be in the manager's set, so count on the next pass.
            DispatchQueue.main.async { me.reportDeviceCount() }
        }
        IOHIDManagerRegisterDeviceMatchingCallback(m, changed, ctx)
        IOHIDManagerRegisterDeviceRemovalCallback(m, changed, ctx)
        IOHIDManagerRegisterInputValueCallback(m, { ctx, _, _, value in
            Unmanaged<Seizer>.fromOpaque(ctx!).takeUnretainedValue().forward(value)
        }, ctx)
        IOHIDManagerScheduleWithRunLoop(m, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)

        let result = IOHIDManagerOpen(m, IOOptionBits(kIOHIDOptionsTypeSeizeDevice))
        guard result == kIOReturnSuccess else {
            IOHIDManagerRegisterInputValueCallback(m, nil, nil)
            IOHIDManagerUnscheduleFromRunLoop(m, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)
            log.error("seize \(String(format: "%04X:%04X", vendorID, productID), privacy: .public) failed: \(String(format: "0x%08X", UInt32(bitPattern: result)), privacy: .public)")
            return result
        }
        manager = m
        owner = session
        forwarded = 0
        log.info("seized \(String(format: "%04X:%04X", vendorID, productID), privacy: .public)")
        reportDeviceCount()
        return result
    }

    func release() {
        guard let m = manager else { return }
        IOHIDManagerRegisterInputValueCallback(m, nil, nil)
        IOHIDManagerRegisterDeviceMatchingCallback(m, nil, nil)
        IOHIDManagerRegisterDeviceRemovalCallback(m, nil, nil)
        IOHIDManagerUnscheduleFromRunLoop(m, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)
        IOHIDManagerClose(m, IOOptionBits(kIOHIDOptionsTypeNone))
        manager = nil
        owner = nil
        log.info("released keyboard")
    }

    func release(ifOwnedBy session: Session) {
        if owner === session { release() }
    }

    private func reportDeviceCount() {
        guard let m = manager else { return }
        let count = (IOHIDManagerCopyDevices(m) as? Set<IOHIDDevice>)?.count ?? 0
        owner?.client?.deviceCount(count)
    }

    private func forward(_ value: IOHIDValue) {
        let element = IOHIDValueGetElement(value)
        let page = IOHIDElementGetUsagePage(element)
        let usage = IOHIDElementGetUsage(element)
        switch page {
        case UInt32(kHIDPage_KeyboardOrKeypad):
            // 0x00–0x03 are "no event" and error codes. Rollover reports can send 0xFFFFFFFF.
            guard (0x04...0xE7).contains(usage) else { return }
        case UInt32(kHIDPage_Consumer):
            // Media keys and knobs. Skip collections and the "unassigned" usage.
            guard usage != 0, usage != 0xFFFF_FFFF, IOHIDElementGetType(element) != kIOHIDElementTypeCollection else { return }
        default:
            return
        }
        guard let client = owner?.client else {
            log.error("key event dropped: no connected app")
            return
        }
        forwarded += 1
        // Logs that events flow, never which keys: only the first one after each seize, then every 500th.
        if forwarded == 1 || forwarded % 500 == 0 {
            log.info("forwarding key events (\(self.forwarded, privacy: .public) so far)")
        }
        client.key(page: page, usage: usage, down: IOHIDValueGetIntegerValue(value) != 0)
    }
}

let seizer = Seizer()
/// Connected apps, kept alive here until their connection ends. Main thread only.
var sessions = Set<Session>()

// MARK: XPC

/// One connected app. XPC calls arrive on a background queue; all work moves to the main thread.
final class Session: NSObject, HelperProtocol {
    // Strong: NSXPCListener does not keep accepted connections. `sessions` below keeps each Session (and so
    // its connection) alive until the connection is invalidated.
    private let connection: NSXPCConnection
    init(connection: NSXPCConnection) { self.connection = connection }

    var client: HelperClientProtocol? { connection.remoteObjectProxy as? HelperClientProtocol }

    func hello(reply: @escaping (String, Int32) -> Void) {
        reply(binaryHash, Int32(IOHIDCheckAccess(kIOHIDRequestTypeListenEvent).rawValue))
    }

    func seize(vendorID: Int, productID: Int, locationID: Int, reply: @escaping (Int32) -> Void) {
        DispatchQueue.main.async {
            reply(seizer.seize(vendorID: vendorID, productID: productID, locationID: locationID, for: self))
        }
    }

    func releaseKeyboard(reply: @escaping () -> Void) {
        DispatchQueue.main.async {
            seizer.release(ifOwnedBy: self)
            reply()
        }
    }

    func shutdown() {
        log.info("shutdown requested")
        DispatchQueue.main.async {
            seizer.release()
            exit(0)
        }
    }
}

final class ListenerDelegate: NSObject, NSXPCListenerDelegate {
    let requirement: String

    init(teamID: String) {
        requirement = "identifier \"\(HelperConstants.appIdentifier)\" and anchor apple generic and certificate leaf[subject.OU] = \"\(teamID)\""
    }

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        // The kernel checks the peer's signature on every message, not just here.
        connection.setCodeSigningRequirement(requirement)
        let session = Session(connection: connection)
        connection.exportedInterface = NSXPCInterface(with: HelperProtocol.self)
        connection.exportedObject = session
        connection.remoteObjectInterface = NSXPCInterface(with: HelperClientProtocol.self)
        DispatchQueue.main.async { sessions.insert(session) }
        // The app went away (quit, crash, or a failed signature check): never leave its keyboard seized.
        connection.invalidationHandler = {
            DispatchQueue.main.async {
                seizer.release(ifOwnedBy: session)
                sessions.remove(session)
                log.info("app disconnected")
            }
        }
        connection.interruptionHandler = connection.invalidationHandler
        connection.resume()
        return true
    }
}

guard getuid() == 0 else {
    fputs("KeyRouterHelper must run as root, as a launchd daemon registered by KeyRouter.app.\n", stderr)
    exit(1)
}
guard let teamID = ownTeamID() else {
    log.fault("Not signed with a Team ID, so callers cannot be verified. Sign KeyRouter.app with a developer identity.")
    exit(1)
}

// Puts KeyRouterHelper on the Input Monitoring list, in case macOS asks for it for this daemon.
_ = IOHIDRequestAccess(kIOHIDRequestTypeListenEvent)

let delegate = ListenerDelegate(teamID: teamID)
let listener = NSXPCListener(machServiceName: HelperConstants.machServiceName)
listener.delegate = delegate
listener.resume()
log.info("KeyRouterHelper started (team \(teamID, privacy: .public))")
// The HID callbacks are scheduled on the main CFRunLoop, so run it (dispatchMain() would never service it).
// CFRunLoopRun also drains the main dispatch queue.
CFRunLoopRun()
