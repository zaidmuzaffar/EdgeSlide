import AppKit
import AudioToolbox
import CoreAudio
import IOKit.pwr_mgt

enum EdgeAction: String, CaseIterable, Identifiable {
    case volume, brightness, seek, track, none

    var id: String { rawValue }

    var title: String {
        switch self {
        case .volume: return "Volume"
        case .brightness: return "Brightness"
        case .seek: return "Video back / forward"
        case .track: return "Next / previous track"
        case .none: return "Off"
        }
    }

    var symbol: String {
        switch self {
        case .volume: return "speaker.wave.2.fill"
        case .brightness: return "sun.max.fill"
        case .seek: return "goforward.10"
        case .track: return "forward.end.fill"
        case .none: return "nosign"
        }
    }
}

enum Volume {
    fileprivate static func outputDevice() -> AudioObjectID? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var device = AudioObjectID(0)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        let status = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device
        )
        return status == noErr && device != 0 ? device : nil
    }

    fileprivate static func outputAddress(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
    }

    static func get() -> Double? {
        guard let device = outputDevice() else { return nil }
        var address = outputAddress(kAudioHardwareServiceDeviceProperty_VirtualMainVolume)
        var value = Float32(0)
        var size = UInt32(MemoryLayout<Float32>.size)
        let status = AudioObjectGetPropertyData(device, &address, 0, nil, &size, &value)
        return status == noErr ? Double(value) : nil
    }

    static func set(_ newValue: Double) {
        guard let device = outputDevice() else { return }
        var address = outputAddress(kAudioHardwareServiceDeviceProperty_VirtualMainVolume)
        var value = Float32(newValue)
        AudioObjectSetPropertyData(device, &address, 0, nil, UInt32(MemoryLayout<Float32>.size), &value)

        var muteAddress = outputAddress(kAudioDevicePropertyMute)
        if AudioObjectHasProperty(device, &muteAddress) {
            var mute: UInt32 = newValue <= 0.001 ? 1 : 0
            AudioObjectSetPropertyData(device, &muteAddress, 0, nil, UInt32(MemoryLayout<UInt32>.size), &mute)
        }
    }
}

extension Volume {
    static func isMuted() -> Bool? {
        guard let device = outputDevice() else { return nil }
        var address = outputAddress(kAudioDevicePropertyMute)
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        let status = AudioObjectGetPropertyData(device, &address, 0, nil, &size, &value)
        return status == noErr ? value != 0 : nil
    }

    /// Returns the new state, or nil when this output cannot be muted.
    static func toggleMute() -> Bool? {
        guard let device = outputDevice(), let muted = isMuted() else { return nil }
        var address = outputAddress(kAudioDevicePropertyMute)
        var value: UInt32 = muted ? 0 : 1
        let status = AudioObjectSetPropertyData(
            device, &address, 0, nil, UInt32(MemoryLayout<UInt32>.size), &value
        )
        return status == noErr ? !muted : nil
    }
}

/// Stops the screen from dimming or sleeping. Ends when switched off or when
/// EdgeSlide quits.
@MainActor
enum KeepAwake {
    private static var assertion: IOPMAssertionID?

    static var isOn: Bool { assertion != nil }

    static func toggle() {
        if let current = assertion {
            IOPMAssertionRelease(current)
            assertion = nil
            return
        }
        var created = IOPMAssertionID(0)
        let status = IOPMAssertionCreateWithName(
            "PreventUserIdleDisplaySleep" as CFString,
            IOPMAssertionLevel(255), // on
            "EdgeSlide keep awake" as CFString,
            &created
        )
        if status == kIOReturnSuccess { assertion = created }
    }
}

/// Screenshots, always taken by Apple's own tools.
///
/// With the Screen Recording permission: at once, like ⇧⌘3 and ⇧⌘4.
/// Without it: through the ⇧⌘5 toolbar, which needs no permission.
enum ScreenshotTool {
    enum Mode: String {
        case fullScreen = "display"
        case area = "selection"
    }

    private static let toolbar = "/System/Applications/Utilities/Screenshot.app"

    static var isDirect: Bool { CGPreflightScreenCaptureAccess() }

    static func askForPermission() { _ = CGRequestScreenCaptureAccess() }

    static func open(_ mode: Mode) {
        if isDirect { capture(mode) } else { openToolbar(mode) }
    }

    private static func capture(_ mode: Mode) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        // -i: the + cursor. -u: thumbnail and usual save location.
        process.arguments = mode == .area ? ["-i", "-u"] : ["-u"]
        do { try process.run() } catch { openToolbar(mode) }
    }

    private static func openToolbar(_ mode: Mode) {
        // The toolbar starts in the mode it used last, so set that first.
        let app = "com.apple.screencapture" as CFString
        CFPreferencesSetAppValue("style" as CFString, mode.rawValue as CFString, app)
        CFPreferencesSetAppValue("video" as CFString, kCFBooleanFalse, app)
        CFPreferencesAppSynchronize(app)

        NSWorkspace.shared.openApplication(
            at: URL(fileURLWithPath: toolbar),
            configuration: NSWorkspace.OpenConfiguration(),
            completionHandler: nil
        )
    }
}

/// Built-in display brightness, through the private DisplayServices framework.
enum Brightness {
    private typealias GetFn = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
    private typealias SetFn = @convention(c) (CGDirectDisplayID, Float) -> Int32

    private static let library = dlopen(
        "/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices",
        RTLD_NOW
    )

    private static func builtInDisplay() -> CGDirectDisplayID? {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16)
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(16, &ids, &count) == .success else { return nil }
        return ids.prefix(Int(count)).first { CGDisplayIsBuiltin($0) != 0 }
    }

    static func get() -> Double? {
        guard let library, let display = builtInDisplay(),
              let pointer = dlsym(library, "DisplayServicesGetBrightness") else { return nil }
        var value: Float = 0
        let status = unsafeBitCast(pointer, to: GetFn.self)(display, &value)
        return status == 0 ? Double(value) : nil
    }

    static func set(_ newValue: Double) {
        guard let library, let display = builtInDisplay(),
              let pointer = dlsym(library, "DisplayServicesSetBrightness") else { return }
        _ = unsafeBitCast(pointer, to: SetFn.self)(display, Float(newValue))
    }
}

/// Controls whatever is playing, through the private MediaRemote framework.
/// These are commands to the media system, not key presses, so the app does
/// not ask for the Accessibility permission.
enum Media {
    private typealias SendFn = @convention(c) (UInt32, CFDictionary?) -> Bool

    private static let library = dlopen(
        "/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote",
        RTLD_NOW
    )

    static func togglePlayPause() -> Bool { send(2) }
    static func nextTrack() -> Bool { send(4) }
    static func previousTrack() -> Bool { send(5) }

    static func skip(forward: Bool, seconds: Double) -> Bool {
        send(forward ? 17 : 18, options: ["kMRMediaRemoteOptionSkipInterval": seconds] as CFDictionary)
    }

    /// False when the command could not be sent.
    private static func send(_ command: UInt32, options: CFDictionary? = nil) -> Bool {
        guard let library, let pointer = dlsym(library, "MRMediaRemoteSendCommand") else { return false }
        return unsafeBitCast(pointer, to: SendFn.self)(command, options)
    }
}
