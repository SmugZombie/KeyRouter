import CryptoKit
import Foundation
import KeyRouterShared
import ServiceManagement

/// Installs the root helper (a launchd daemon inside the app bundle) and talks to it over XPC.
/// Every callback runs on the main thread.
final class HelperClient: NSObject, HelperClientProtocol {
    var onKey: (UInt32, Bool) -> Void = { _, _ in }
    var onDeviceCount: (Int) -> Void = { _ in }
    /// The helper exited or crashed. Any seized keyboard has been released by the kernel.
    var onDisconnect: () -> Void = {}

    private var connection: NSXPCConnection?

    // MARK: Installation

    private var service: SMAppService { SMAppService.daemon(plistName: HelperConstants.plistName) }

    enum InstallState: Equatable {
        case ready
        case needsApproval
        case failed(String)
    }

    /// Registers the daemon if needed. macOS then asks the user to approve it in Login Items.
    func ensureInstalled() -> InstallState {
        switch service.status {
        case .enabled:
            return .ready
        case .requiresApproval:
            return .needsApproval
        case .notRegistered, .notFound:
            do {
                try service.register()
            } catch {
                // register() also throws when the user still has to approve it.
                if service.status == .requiresApproval { return .needsApproval }
                return .failed("Could not install the helper: \(error.localizedDescription)")
            }
            return service.status == .enabled ? .ready : .needsApproval
        @unknown default:
            return .failed("Unknown helper status")
        }
    }

    func openApprovalSettings() { SMAppService.openSystemSettingsLoginItems() }

    /// Registered with launchd, whether or not the user has approved it yet.
    var isInstalled: Bool {
        switch service.status {
        case .enabled, .requiresApproval: return true
        default: return false
        }
    }

    /// Removes the daemon. Used by "Uninstall Helper".
    func uninstall() {
        disconnect()
        try? service.unregister()
    }

    /// SHA-256 of the helper binary in this app bundle, to detect a helper still running older code.
    lazy var bundledHelperHash: String = {
        let url = Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/KeyRouterHelper")
        guard let data = try? Data(contentsOf: url) else { return "" }
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }()

    // MARK: Connection

    private func proxy(onError: @escaping (Error) -> Void) -> HelperProtocol? {
        let c = connection ?? makeConnection()
        return c.remoteObjectProxyWithErrorHandler { error in
            DispatchQueue.main.async { onError(error) }
        } as? HelperProtocol
    }

    private func makeConnection() -> NSXPCConnection {
        let c = NSXPCConnection(machServiceName: HelperConstants.machServiceName, options: .privileged)
        c.remoteObjectInterface = NSXPCInterface(with: HelperProtocol.self)
        c.exportedInterface = NSXPCInterface(with: HelperClientProtocol.self)
        c.exportedObject = self
        let lost: () -> Void = { [weak self, weak c] in
            DispatchQueue.main.async {
                guard let self, self.connection === c else { return }
                self.connection = nil
                c?.invalidate()
                self.onDisconnect()
            }
        }
        c.interruptionHandler = lost
        c.invalidationHandler = lost
        c.resume()
        connection = c
        return c
    }

    func disconnect() {
        let c = connection
        connection = nil
        c?.invalidate()
    }

    var isConnected: Bool { connection != nil }

    // MARK: Calls

    func hello(_ done: @escaping (Result<(hash: String, inputMonitoring: Int32), Error>) -> Void) {
        proxy(onError: { done(.failure($0)) })?.hello { hash, im in
            DispatchQueue.main.async { done(.success((hash, im))) }
        }
    }

    func seize(_ sel: DeviceSelector, _ done: @escaping (Result<IOReturn, Error>) -> Void) {
        proxy(onError: { done(.failure($0)) })?.seize(
            vendorID: sel.vendorID, productID: sel.productID,
            locationID: sel.locationID ?? HelperConstants.anyLocation
        ) { result in
            DispatchQueue.main.async { done(.success(result)) }
        }
    }

    func releaseKeyboard() {
        guard connection != nil else { return }
        proxy(onError: { _ in })?.releaseKeyboard {}
    }

    /// Asks the helper to exit. launchd starts the current binary on the next connection.
    func restartHelper() {
        proxy(onError: { _ in })?.shutdown()
        disconnect()
    }

    // MARK: HelperClientProtocol (called by the helper, on an XPC queue)

    func key(page: UInt32, usage: UInt32, down: Bool) {
        // The app keys everything by one UInt32: keyboard usages as they are, consumer usages tagged.
        let id = page == 0x0C ? KeyTable.consumerTag | usage : usage
        DispatchQueue.main.async { self.onKey(id, down) }
    }

    func deviceCount(_ count: Int) {
        DispatchQueue.main.async { self.onDeviceCount(count) }
    }
}
