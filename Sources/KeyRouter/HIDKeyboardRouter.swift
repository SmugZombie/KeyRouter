import AppKit
import CoreGraphics
import Foundation
import IOKit.hid

/// A keyboard as IOHID reports it.
struct KeyboardInfo: Identifiable, Hashable {
    let vendorID: Int
    let productID: Int
    let locationID: Int
    let product: String
    let manufacturer: String
    let transport: String
    let builtIn: Bool

    var id: String { "\(vendorID):\(productID):\(locationID)" }
    var label: String {
        let ids = String(format: "%04X:%04X", vendorID, productID)
        return "\(product) (\(ids)\(builtIn ? ", built-in" : ""))"
    }
}

/// Which keyboard to take over. locationID is set only when two identical keyboards are connected.
struct DeviceSelector: Codable, Equatable {
    var vendorID: Int
    var productID: Int
    var locationID: Int?
    var name: String

    func matches(_ k: KeyboardInfo) -> Bool {
        k.vendorID == vendorID && k.productID == productID && (locationID == nil || locationID == k.locationID)
    }

    var matchingDictionary: CFDictionary {
        var d: [String: Any] = [
            kIOHIDVendorIDKey: vendorID,
            kIOHIDProductIDKey: productID,
            kIOHIDDeviceUsagePageKey: kHIDPage_GenericDesktop,
            kIOHIDDeviceUsageKey: kHIDUsage_GD_Keyboard,
        ]
        if let locationID { d[kIOHIDLocationIDKey] = locationID }
        return d as CFDictionary
    }
}

// IOReturn codes are function-like macros in C, so Swift does not import them.
private let kIOReturnExclusiveAccessValue = IOReturn(bitPattern: 0xE000_02C5)
private let kIOReturnNotPermittedValue = IOReturn(bitPattern: 0xE000_02E2)
private let kIOReturnNotPrivilegedValue = IOReturn(bitPattern: 0xE000_02C1)

final class HIDKeyboardRouter: ObservableObject {
    static let shared = HIDKeyboardRouter()

    // MARK: State shown in the UI
    @Published private(set) var keyboards: [KeyboardInfo] = []
    @Published private(set) var selection: DeviceSelector?
    @Published private(set) var enabled: Bool
    @Published private(set) var isActive = false
    @Published private(set) var deviceConnected = false
    @Published private(set) var status = "Starting…"
    @Published private(set) var lastKey = "—"
    @Published private(set) var activeLayer = "base"
    @Published private(set) var configError: String?
    /// The root helper is registered but the user has not approved it in Login Items yet.
    @Published private(set) var helperNeedsApproval = false
    /// The root helper is registered with launchd. Drives the "Uninstall Helper" button.
    @Published private(set) var helperInstalled = false
    /// The helper reported that macOS has not granted it Input Monitoring.
    @Published private(set) var helperNeedsInputMonitoring = false
    @Published private(set) var canPostEvents = false
    /// Learn mode: the keyboard stays seized but nothing is sent. Only the key names are shown.
    @Published var learnOnly = false { didSet { releaseAll() } }
    /// Every key pressed in learn mode, in order, without repeats. Also saved to learned-keys.txt.
    @Published private(set) var learnedKeys: [String] = []

    // MARK: Internals
    private var watcher: IOHIDManager?   // lists every keyboard, never seizes
    private let helper = HelperClient()  // the root daemon that seizes the selected keyboard
    private var activation = 0           // bumped on every activate/deactivate; stale replies are dropped
    private var retryCount = 0
    private var restartedHelper = false
    private var config = Config.empty
    private let output = EventOutput()
    private lazy var runner = ActionRunner(output: output)

    private enum Held {
        case key(CGKeyCode, CGEventFlags)  // send a key-up on release
        case modifier(CGKeyCode)           // passed-through modifier
        case media(Int32)                  // passed-through media key: send its release
        case layer
        case nothing
    }
    private var pressed = Set<UInt32>()          // usages down on the seized keyboard
    private var sourceMods = Set<UInt32>()       // modifier usages held on the seized keyboard
    private var passedMods = Set<UInt32>()       // modifiers we forwarded to the system
    private var outputFlags: CGEventFlags = []   // flags of passedMods
    private var held: [UInt32: Held] = [:]
    private var momentary: [(usage: UInt32, layer: String)] = []
    private var toggledLayer: String?

    private var repeatTimer: Timer?
    private var repeatUsage: UInt32?

    private let defaults = UserDefaults.standard
    private init() {
        enabled = defaults.bool(forKey: "enabled")
        if let data = defaults.data(forKey: "selection") {
            selection = try? JSONDecoder().decode(DeviceSelector.self, from: data)
        }
    }

    // MARK: Lifecycle

    func start() {
        helper.onKey = { [weak self] usage, down in self?.handle(usage: usage, down: down) }
        helper.onDeviceCount = { [weak self] count in
            guard let self, self.isActive else { return }
            if count == 0 { self.releaseAll() }
            self.deviceConnected = count > 0
            self.updateStatus()
        }
        helper.onDisconnect = { [weak self] in self?.helperDisconnected() }
        refreshPermissions()
        reloadConfig()
        startWatcher()
        applyState()
    }

    func refreshPermissions() {
        helperInstalled = helper.isInstalled
        canPostEvents = Permissions.postEvents
    }

    func reloadConfig() {
        releaseAll()
        do {
            config = try ConfigStore.load()
            configError = nil
        } catch {
            configError = "Config not loaded: \(error.localizedDescription)"
        }
    }

    func select(id: String) {
        if id == "none" {
            selection = nil
        } else if let kb = keyboards.first(where: { $0.id == id }) {
            let twins = keyboards.filter { $0.vendorID == kb.vendorID && $0.productID == kb.productID }.count > 1
            selection = DeviceSelector(vendorID: kb.vendorID, productID: kb.productID,
                                       locationID: twins ? kb.locationID : nil, name: kb.product)
        } else {
            return
        }
        defaults.set(try? JSONEncoder().encode(selection), forKey: "selection")
        applyState()
    }

    var selectedID: String {
        guard let s = selection else { return "none" }
        return keyboards.first(where: s.matches)?.id ?? "missing"
    }

    var selectedIsBuiltIn: Bool {
        guard let s = selection else { return false }
        return keyboards.first(where: s.matches)?.builtIn ?? false
    }

    func setEnabled(_ on: Bool) {
        enabled = on
        retryCount = 0
        defaults.set(on, forKey: "enabled")
        applyState()
    }

    private func applyState() {
        if enabled, selection != nil { activate() } else { deactivate() }
    }

    // MARK: Seizing the selected keyboard (through the root helper)

    private func activate() {
        deactivate()
        refreshPermissions()
        guard let sel = selection else { return }
        if !canPostEvents { Permissions.requestPostEvents() }

        defer { helperInstalled = helper.isInstalled }
        switch helper.ensureInstalled() {
        case .ready:
            helperNeedsApproval = false
        case .needsApproval:
            helperNeedsApproval = true
            status = "Approve the KeyRouter helper in System Settings"
            return
        case .failed(let message):
            status = message
            return
        }

        activation += 1
        let token = activation
        status = "Connecting to helper…"
        helper.hello { [weak self] result in
            guard let self, token == self.activation else { return }
            switch result {
            case .failure(let error):
                self.status = "Helper not reachable: \(error.localizedDescription)"
                self.scheduleRetry()
            case .success(let info):
                self.helperNeedsInputMonitoring = info.inputMonitoring != Int32(kIOHIDAccessTypeGranted.rawValue)
                if info.hash != self.helper.bundledHelperHash, !self.restartedHelper {
                    // The app was rebuilt or updated, but the old helper is still running.
                    self.restartedHelper = true
                    self.status = "Updating helper…"
                    self.helper.restartHelper()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
                        guard let self, token == self.activation else { return }
                        self.activate()
                    }
                    return
                }
                self.seize(sel, token: token)
            }
        }
    }

    private func seize(_ sel: DeviceSelector, token: Int) {
        helper.seize(sel) { [weak self] result in
            guard let self, token == self.activation else { return }
            switch result {
            case .failure(let error):
                self.status = "Helper not reachable: \(error.localizedDescription)"
                self.scheduleRetry()
            case .success(let code) where code == kIOReturnSuccess:
                self.retryCount = 0
                self.isActive = true
                self.updateStatus()
            case .success(let code):
                self.status = self.describe(code)
            }
        }
    }

    func deactivate() {
        activation += 1
        releaseAll()
        if isActive { helper.releaseKeyboard() }
        isActive = false
        deviceConnected = false
        updateStatus()
    }

    private func helperDisconnected() {
        releaseAll()
        guard isActive else { return }
        isActive = false
        deviceConnected = false
        status = "Helper stopped, reconnecting…"
        scheduleRetry()
    }

    /// Tries again a few times, for example while launchd restarts the helper.
    private func scheduleRetry() {
        guard enabled, retryCount < 5 else { return }
        retryCount += 1
        let token = activation
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            guard let self, token == self.activation, self.enabled else { return }
            self.activate()
        }
    }

    private func updateStatus() {
        guard let sel = selection else { status = "No keyboard selected"; return }
        if !enabled { status = "Off"; return }
        if !isActive { return } // keep the error message set by activate()
        status = deviceConnected ? "Routing \(sel.name)" : "Waiting for \(sel.name)…"
        if !canPostEvents { status += " (needs Accessibility to send keys)" }
    }

    private func describe(_ r: IOReturn) -> String {
        switch r {
        case kIOReturnExclusiveAccessValue:
            return "Another app has already seized this keyboard"
        case kIOReturnNotPermittedValue where helperNeedsInputMonitoring:
            return "Allow KeyRouterHelper in Input Monitoring, then turn the toggle off and on"
        case kIOReturnNotPermittedValue:
            return "macOS refused access to the keyboard (not permitted, 0xE00002E2)"
        case kIOReturnNotPrivilegedValue:
            return "The helper is not running as root (0xE00002C1)"
        default:
            return String(format: "Could not open keyboard (IOReturn 0x%08X)", UInt32(bitPattern: r))
        }
    }

    func approveHelper() { helper.openApprovalSettings() }

    func clearLearnedKeys() {
        learnedKeys = []
        ConfigStore.saveLearnedKeys([])
    }

    /// macOS does not add a root daemon to the Input Monitoring list by itself, so show the helper binary
    /// in Finder next to the settings pane: it can be dragged into the list (or added with "+").
    func grantHelperInputMonitoring() {
        Permissions.openInputMonitoringSettings()
        let url = Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/KeyRouterHelper")
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    /// "Check again": re-reads permissions and retries. A helper that lacked Input Monitoring is restarted,
    /// because a running process can keep the old answer.
    func recheck() {
        refreshPermissions()
        retryCount = 0
        guard enabled else { return }
        if helperNeedsInputMonitoring, helper.isConnected {
            helper.restartHelper()
            status = "Restarting helper…"
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.applyState() }
        } else {
            applyState()
        }
    }

    func uninstallHelper() {
        setEnabled(false)
        helper.uninstall()
        helperNeedsApproval = false
        helperNeedsInputMonitoring = false
        helperInstalled = helper.isInstalled
        status = helperInstalled ? "Could not remove the helper" : "Helper removed"
    }

    private static func from(_ ctx: UnsafeMutableRawPointer?) -> HIDKeyboardRouter {
        Unmanaged<HIDKeyboardRouter>.fromOpaque(ctx!).takeUnretainedValue()
    }

    // MARK: Listing keyboards (no seizing)

    private func startWatcher() {
        let m = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        IOHIDManagerSetDeviceMatching(m, [
            kIOHIDDeviceUsagePageKey: kHIDPage_GenericDesktop,
            kIOHIDDeviceUsageKey: kHIDUsage_GD_Keyboard,
        ] as CFDictionary)
        let ctx = Unmanaged.passUnretained(self).toOpaque()
        let changed: IOHIDDeviceCallback = { ctx, _, _, _ in
            let me = HIDKeyboardRouter.from(ctx)
            DispatchQueue.main.async { me.refreshKeyboards() }
        }
        IOHIDManagerRegisterDeviceMatchingCallback(m, changed, ctx)
        IOHIDManagerRegisterDeviceRemovalCallback(m, changed, ctx)
        IOHIDManagerScheduleWithRunLoop(m, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)
        watcher = m
        refreshKeyboards()
    }

    func refreshKeyboards() {
        guard let w = watcher, let devices = IOHIDManagerCopyDevices(w) as? Set<IOHIDDevice> else {
            keyboards = []
            return
        }
        var seen = Set<String>()
        var list: [KeyboardInfo] = []
        for d in devices {
            func prop<T>(_ key: String) -> T? { IOHIDDeviceGetProperty(d, key as CFString) as? T }
            let transport: String = prop(kIOHIDTransportKey) ?? ""
            let info = KeyboardInfo(
                vendorID: prop(kIOHIDVendorIDKey) ?? 0,
                productID: prop(kIOHIDProductIDKey) ?? 0,
                locationID: prop(kIOHIDLocationIDKey) ?? 0,
                product: prop(kIOHIDProductKey) ?? "Unknown keyboard",
                manufacturer: prop(kIOHIDManufacturerKey) ?? "",
                transport: transport,
                builtIn: (prop("Built-In") as Bool?) == true || transport == "SPI" || transport == "FIFO"
            )
            // Keyboards with several HID interfaces show up more than once.
            if seen.insert(info.id).inserted { list.append(info) }
        }
        keyboards = list.sorted { ($0.builtIn ? 1 : 0, $0.product) < ($1.builtIn ? 1 : 0, $1.product) }
    }

    // MARK: Input handling

    /// A key on the seized keyboard, as forwarded by the helper (usage page 0x07, already filtered to 0x04–0xE7).
    private func handle(usage: UInt32, down: Bool) {
        guard isActive else { return }

        if down {
            guard pressed.insert(usage).inserted else { return }
            keyDown(usage)
        } else {
            guard pressed.remove(usage) != nil else { return }
            keyUp(usage)
        }
    }

    private func keyDown(_ usage: UInt32) {
        let name = KeyTable.name(forUsage: usage)
        let isModifier = Modifiers.isModifier(usage)
        let chordFlags: CGEventFlags = isModifier ? [] : Modifiers.genericFlags(forUsages: sourceMods)
        if isModifier { sourceMods.insert(usage) }
        lastKey = Modifiers.prefix(chordFlags) + name
        stopRepeat()

        if learnOnly {
            held[usage] = .nothing
            if !learnedKeys.contains(name) {
                learnedKeys.append(name)
                ConfigStore.saveLearnedKeys(learnedKeys)
            }
            return
        }

        guard let (action, viaChord) = lookup(name: name, chordFlags: chordFlags) else {
            if config.passThroughUnmapped { passThroughDown(usage) } else { held[usage] = .nothing }
            return
        }

        switch action {
        case .keystroke(let combo):
            // A plain mapping (such as caps_lock → escape) keeps modifiers held on this keyboard.
            // A chord mapping (such as cmd+a → ctrl+b) replaces them.
            let flags = viaChord ? combo.flags : combo.flags.union(outputFlags)
            output.key(combo.virtualKey, down: true, flags: flags)
            held[usage] = .key(combo.virtualKey, flags)
            startRepeat(usage: usage, vk: combo.virtualKey, flags: flags)
        case .layer(let layer):
            momentary.append((usage, layer))
            held[usage] = .layer
            updateLayer()
        case .media(let key):
            // Held like a key, so holding volume up behaves like it does on an Apple keyboard.
            output.media(key, down: true)
            held[usage] = .media(key)
        case .toggleLayer(let layer):
            toggledLayer = (toggledLayer == layer) ? nil : layer
            held[usage] = .nothing
            updateLayer()
        case .swallow:
            held[usage] = .nothing
        default:
            runner.run(action)
            held[usage] = .nothing
        }
    }

    private func keyUp(_ usage: UInt32) {
        if Modifiers.isModifier(usage) { sourceMods.remove(usage) }
        if repeatUsage == usage { stopRepeat() }
        guard let h = held.removeValue(forKey: usage) else { return }
        switch h {
        case .key(let vk, let flags):
            output.key(vk, down: false, flags: flags)
        case .media(let key):
            output.media(key, down: false)
        case .modifier(let vk):
            passedMods.remove(usage)
            outputFlags = Modifiers.flags(forUsages: passedMods)
            output.flagsChanged(vk, flags: outputFlags)
        case .layer:
            momentary.removeAll { $0.usage == usage }
            updateLayer()
        case .nothing:
            break
        }
    }

    private func passThroughDown(_ usage: UInt32) {
        if let aux = KeyTable.byUsage[usage]?.auxKey {
            output.media(aux, down: true)
            held[usage] = .media(aux)
            return
        }
        guard let vk = KeyTable.byUsage[usage]?.virtualKey else { held[usage] = .nothing; return }
        if Modifiers.isModifier(usage) {
            passedMods.insert(usage)
            outputFlags = Modifiers.flags(forUsages: passedMods)
            output.flagsChanged(vk, flags: outputFlags)
            held[usage] = .modifier(vk)
        } else {
            output.key(vk, down: true, flags: outputFlags)
            held[usage] = .key(vk, outputFlags)
            startRepeat(usage: usage, vk: vk, flags: outputFlags)
        }
    }

    /// Looks in the active layer, then base. A chord ("shift+f1") is preferred over the bare key.
    private func lookup(name: String, chordFlags: CGEventFlags) -> (Action, Bool)? {
        let order = activeLayer == "base" ? ["base"] : [activeLayer, "base"]
        if !chordFlags.isEmpty {
            let chord = Modifiers.prefix(chordFlags) + name
            for l in order { if let a = config.layers[l]?[chord] { return (a, true) } }
        }
        for l in order { if let a = config.layers[l]?[name] { return (a, false) } }
        return nil
    }

    private func updateLayer() {
        activeLayer = momentary.last?.layer ?? toggledLayer ?? "base"
    }

    /// Sends key-ups for everything still down, so no key stays stuck.
    private func releaseAll() {
        stopRepeat()
        for usage in Array(held.keys) { keyUp(usage) }
        held.removeAll()
        pressed.removeAll()
        sourceMods.removeAll()
        passedMods.removeAll()
        outputFlags = []
        momentary.removeAll()
        updateLayer()
    }

    // MARK: Key repeat
    // Synthetic events never auto-repeat, so this repeats them using the user's own repeat settings.

    private func startRepeat(usage: UInt32, vk: CGKeyCode, flags: CGEventFlags) {
        stopRepeat()
        repeatUsage = usage
        repeatTimer = Timer.scheduledTimer(withTimeInterval: NSEvent.keyRepeatDelay, repeats: false) { [weak self] _ in
            guard let self else { return }
            self.repeatTimer = Timer.scheduledTimer(withTimeInterval: NSEvent.keyRepeatInterval, repeats: true) { [weak self] _ in
                self?.output.key(vk, down: true, flags: flags, autorepeat: true)
            }
        }
    }

    private func stopRepeat() {
        repeatTimer?.invalidate()
        repeatTimer = nil
        repeatUsage = nil
    }
}
