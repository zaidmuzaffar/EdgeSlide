import AppKit

/// Reads raw finger positions through Apple's private MultitouchSupport framework.
/// It is undocumented, so a macOS update could change it.

private typealias ContactCallback = @convention(c) (
    UnsafeMutableRawPointer?, UnsafeMutableRawPointer?, Int32, Double, Int32
) -> Int32
private typealias CreateListFn = @convention(c) () -> UnsafeRawPointer?
private typealias CallbackFn = @convention(c) (UnsafeMutableRawPointer, ContactCallback) -> Void
private typealias StartFn = @convention(c) (UnsafeMutableRawPointer, Int32) -> Int32
private typealias SizeFn = @convention(c) (
    UnsafeMutableRawPointer, UnsafeMutablePointer<Int32>, UnsafeMutablePointer<Int32>
) -> Int32
private typealias StopFn = @convention(c) (UnsafeMutableRawPointer) -> Int32

/// Byte layout of one finger record.
private enum Layout {
    static let stride = 96
    static let id = 16
    static let state = 20
    static let x = 32
    static let y = 36
}

private let stateLock = NSLock()
private var modifierMask: UInt64 = CGEventFlags.maskAlternate.rawValue
private var wasDown = false

private let allModifiers: CGEventFlags = [
    .maskShift, .maskControl, .maskAlternate, .maskCommand, .maskSecondaryFn
]

/// True when the trigger key is held on its own, so ⌥⌘ shortcuts are left alone.
/// Call with stateLock held.
private func triggerHeld() -> Bool {
    CGEventSource.flagsState(.hidSystemState).rawValue & allModifiers.rawValue == modifierMask
}

private let contactCallback: ContactCallback = { _, data, count, _, _ in
    stateLock.lock()
    let down = triggerHeld()
    let relevant = down || wasDown
    wasDown = down
    stateLock.unlock()

    // Do nothing at all while the key is up, so normal use costs nothing.
    guard relevant else { return 0 }

    var touches: [Touch] = []
    if let data, count > 0 {
        for index in 0..<Int(count) {
            let finger = data + index * Layout.stride
            let state = finger.load(fromByteOffset: Layout.state, as: Int32.self)
            guard state == 3 || state == 4 else { continue } // landing or touching
            touches.append(Touch(
                id: finger.load(fromByteOffset: Layout.id, as: Int32.self),
                x: min(1, max(0, Double(finger.load(fromByteOffset: Layout.x, as: Float.self)))),
                y: min(1, max(0, Double(finger.load(fromByteOffset: Layout.y, as: Float.self))))
            ))
        }
    }
    let snapshot = touches
    DispatchQueue.main.async {
        Controller.shared.handle(snapshot)
    }
    return 0
}

@MainActor
final class Trackpad {
    private let library = dlopen(
        "/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport",
        RTLD_NOW
    )
    private var deviceList: CFArray?
    private var devices: [UnsafeMutableRawPointer] = []

    static func modifierIsDown() -> Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return triggerHeld()
    }

    /// Width divided by height of the first trackpad, or nil when unknown.
    func measureAspect() -> Double? {
        guard
            let create = symbol("MTDeviceCreateList", as: CreateListFn.self),
            let size = symbol("MTDeviceGetSensorSurfaceDimensions", as: SizeFn.self),
            let rawList = create()
        else { return nil }
        let list = Unmanaged<CFArray>.fromOpaque(rawList).takeRetainedValue()
        guard CFArrayGetCount(list) > 0, let raw = CFArrayGetValueAtIndex(list, 0) else { return nil }

        var width: Int32 = 0
        var height: Int32 = 0
        _ = size(UnsafeMutableRawPointer(mutating: raw), &width, &height)
        guard width > 0, height > 0 else { return nil }
        let aspect = Double(width) / Double(height)
        return (1.2...2.2).contains(aspect) ? aspect : nil
    }

    func setModifier(_ flag: CGEventFlags) {
        stateLock.lock()
        modifierMask = flag.rawValue
        stateLock.unlock()
    }

    /// Returns false when no trackpad could be opened.
    @discardableResult
    func start() -> Bool {
        stop()
        guard
            let create = symbol("MTDeviceCreateList", as: CreateListFn.self),
            let register = symbol("MTRegisterContactFrameCallback", as: CallbackFn.self),
            let startDevice = symbol("MTDeviceStart", as: StartFn.self),
            let rawList = create()
        else { return false }
        let list = Unmanaged<CFArray>.fromOpaque(rawList).takeRetainedValue()

        deviceList = list // keeps the device pointers alive
        for index in 0..<CFArrayGetCount(list) {
            guard let raw = CFArrayGetValueAtIndex(list, index) else { continue }
            let device = UnsafeMutableRawPointer(mutating: raw)
            register(device, contactCallback)
            _ = startDevice(device, 0)
            devices.append(device)
        }
        return !devices.isEmpty
    }

    func stop() {
        if let unregister = symbol("MTUnregisterContactFrameCallback", as: CallbackFn.self),
           let stopDevice = symbol("MTDeviceStop", as: StopFn.self) {
            for device in devices {
                unregister(device, contactCallback)
                _ = stopDevice(device)
            }
        }
        devices = []
        deviceList = nil
    }

    private func symbol<T>(_ name: String, as type: T.Type) -> T? {
        guard let library, let pointer = dlsym(library, name) else { return nil }
        return unsafeBitCast(pointer, to: type)
    }
}
