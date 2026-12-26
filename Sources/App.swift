import AppKit
import SwiftUI

/// Turns fingers and clicks into volume, brightness and media commands.
@MainActor
final class Controller {
    static let shared = Controller()

    let trackpad = Trackpad()

    private let panel = PadPanel()
    private let catcher = ClickCatcher()
    private var engine = GestureEngine()
    private var timer: Timer?

    private var enabled = true
    private var showPanel = true
    private var sensitivity = 1.0
    private var skipSeconds = 10
    private var skips = SkipCounter()
    private var actions: [Edge: EdgeAction] = [:]

    // The trigger key.
    private var keyDown = false
    private var keyDownSince = 0.0
    /// The key is being used for something else, such as a shortcut or a drag.
    private var suppressed = false
    private var panelOpen = false

    // The slide in progress.
    private var startValue: Double?
    private var sliding = false
    private var stepsSent = 0
    private var flicks = FlickDetector(time: 0)

    // The cursor.
    private var cursorLocked = false
    private var cursorHome: CGPoint?
    private var lastFreeze = 0.0
    private var gate = FingerGate()
    private var presses = PressDetector()
    private var heldTouch: Touch?
    /// The highlight is following a finger, not flashing after a click.
    private var fingerLit = false

    private init() {
    }

    func start() {
        let timer = Timer(timeInterval: 0.05, repeats: true) { _ in
            MainActor.assumeIsolated { Controller.shared.checkKey() }
        }
        timer.tolerance = 0.02
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func applySettings(_ settings: Settings) {
        enabled = settings.enabled
        showPanel = settings.showPanel
        sensitivity = settings.sensitivity
        actions = settings.actions
        engine.edgeWidth = settings.edgeWidth
        engine.sidesOnly = settings.showPanel
        panel.model.actions = settings.actions
        panel.model.layout = settings.layout
        panel.model.skipSeconds = settings.skipSeconds
        skipSeconds = settings.skipSeconds
        trackpad.setModifier(settings.trigger.flag)
    }

    // MARK: Trigger key

    /// Polled, because watching key events would need a permission.
    private func checkKey() {
        let now = ProcessInfo.processInfo.systemUptime
        let down = enabled && Trackpad.modifierIsDown()

        if down && !keyDown {
            keyDown = true
            keyDownSince = now
            // Already dragging something: leave the mouse alone.
            suppressed = CGEventSource.buttonState(.hidSystemState, button: .left)
        } else if !down && keyDown {
            keyDown = false
            close()
        }
        guard keyDown, !suppressed else { return }

        // Any other key means a shortcut or a special character.
        let sinceKey = CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: .keyDown)
        if sinceKey < now - keyDownSince {
            suppressed = true
            close()
        } else if showPanel, !panelOpen, now - keyDownSince > 0.18 {
            panelOpen = true
            panel.show()
        }
    }

    /// Puts everything back. Always called when the key is released.
    func close() {
        _ = engine.process([], modifierDown: false)
        unlockCursor()
        // A tap's click may still be on its way.
        catcher.removeSoon()
        gate = FingerGate()
        presses = PressDetector()
        heldTouch = nil
        sliding = false
        skips = SkipCounter()
        fingerLit = false
        panelOpen = false
        panel.light(nil)
        panel.hide()
    }

    // MARK: Fingers

    func handle(_ touches: [Touch]) {
        checkKey()
        let live = keyDown && !suppressed

        for event in engine.process(touches, modifierDown: live) {
            switch event {
            case .began(let edge): beginSlide(edge)
            case .moved(let edge, let distance): slide(edge, distance * sensitivity)
            case .ended: endSlide()
            }
        }

        guard live, showPanel else {
            highlight(touches.first)
            return
        }
        panel.model.finger = touches.count == 1 ? CGPoint(x: touches[0].x, y: touches[0].y) : nil

        var gesture: PadGesture?
        let layout = panel.model.layout
        switch gate.update(touches, isTarget: { target(at: $0) != nil }) {
        case .held:
            heldTouch = touches.first
            holdCursor()
            if panelOpen { catcher.place() }
            gesture = presses.update(
                heldTouch,
                layout: layout,
                buttonDown: CGEventSource.buttonState(.hidSystemState, button: .left),
                time: ProcessInfo.processInfo.systemUptime
            )
        case .free:
            // Middle of the trackpad, or scrolling: macOS handles it as usual.
            heldTouch = nil
            presses = PressDetector()
            unlockCursor()
            catcher.remove()
        case .empty:
            unlockCursor()
            catcher.removeSoon()
            heldTouch = nil
            gesture = presses.update(
                nil, layout: layout, buttonDown: false, time: ProcessInfo.processInfo.systemUptime
            )
        }
        highlight(heldTouch)
        switch gesture {
        case .press(let x, let y)?: press(x: x, y: y)
        case .swipe(let edge, let forward)?: swipe(edge, forward: forward)
        case nil: break
        }
    }

    /// Lights only the button or strip under the finger.
    private func highlight(_ touch: Touch?) {
        var hit: PadHit?
        if let touch, panelOpen || sliding { hit = target(at: touch) }
        // Changing a level never presses a button, so do not light one.
        if sliding, showPanel, case .button? = hit { hit = nil }
        guard hit != nil || fingerLit else { return }
        fingerLit = hit != nil
        if panel.model.lit != hit { panel.light(hit) }
    }

    /// The button or strip at a trackpad position, if it does anything.
    private func target(at touch: Touch) -> PadHit? { target(x: touch.x, y: touch.y) }

    private func target(x: Double, y: Double) -> PadHit? {
        let hit = panel.model.layout.hit(x: x, y: y)
        if case .edge(let edge, _)? = hit, assigned(to: edge) == EdgeAction.none { return nil }
        return hit
    }

    /// Keeps the cursor exactly where it was.
    ///
    /// Disconnecting the cursor from the trackpad only works for the frontmost
    /// app, which EdgeSlide never is. But macOS also freezes the cursor for a
    /// quarter of a second after an app places it, so placing it on its own
    /// spot again before that runs out keeps it still.
    private func holdCursor() {
        let now = ProcessInfo.processInfo.systemUptime
        if !cursorLocked {
            cursorLocked = true
            cursorHome = CGEvent(source: nil)?.location
            lastFreeze = 0
            CGAssociateMouseAndMouseCursorPosition(0)
        }
        guard let home = cursorHome, now - lastFreeze > 0.04 else { return }
        lastFreeze = now
        CGWarpMouseCursorPosition(home)
    }

    private func unlockCursor() {
        guard cursorLocked else { return }
        cursorLocked = false
        cursorHome = nil
        // Also ends the freeze at once.
        CGAssociateMouseAndMouseCursorPosition(1)
    }

    // MARK: Slides

    private func assigned(to edge: Edge) -> EdgeAction { actions[edge] ?? .none }

    private func beginSlide(_ edge: Edge) {
        let action = assigned(to: edge)
        stepsSent = 0
        flicks = FlickDetector(time: ProcessInfo.processInfo.systemUptime)
        startValue = nil
        guard action != .none else { return }

        holdCursor()
        if !panelOpen { panel.show() }
        sliding = true

        switch action {
        case .volume: startValue = Volume.get()
        case .brightness: startValue = Brightness.get()
        default: break
        }
    }

    private func endSlide() {
        sliding = false
        guard !panelOpen else { return }
        unlockCursor()
        panel.hide(after: 0.6)
    }

    private func slide(_ edge: Edge, _ distance: Double) {
        let action = assigned(to: edge)
        if action != EdgeAction.none { holdCursor() }
        switch action {
        case .volume, .brightness:
            setLevel(action, startValue.map { $0 + distance * 1.3 })
        case .seek:
            // One skip for every 10% of the trackpad; sliding back undoes it.
            let target = Int(distance / 0.1)
            while stepsSent != target {
                let forward = target > stepsSent
                stepsSent += forward ? 1 : -1
                skip(forward: forward)
            }
        case .track:
            if let flick = flicks.update(distance, time: ProcessInfo.processInfo.systemUptime) {
                changeTrack(next: flick > 0)
            }
        case .none:
            break
        }
    }

    // MARK: Presses

    /// A quick swipe along a row, done when the finger lifts.
    private func swipe(_ edge: Edge, forward: Bool) {
        guard panelOpen else { return }
        let action = assigned(to: edge)
        switch action {
        case .seek:
            skip(forward: forward)
            panel.light(.button(forward ? .forward : .back), for: 0.3)
        case .track:
            changeTrack(next: forward)
            panel.light(.button(forward ? .next : .previous), for: 0.3)
        case .volume: setLevel(action, Volume.get().map { $0 + (forward ? 0.0625 : -0.0625) })
        case .brightness: setLevel(action, Brightness.get().map { $0 + (forward ? 0.0625 : -0.0625) })
        case .none: break
        }
    }

    private func press(x: Double, y: Double) {
        guard panelOpen, let hit = target(x: x, y: y) else { return }
        switch hit {
        case .edge(let edge, let positive):
            let action = assigned(to: edge)
            guard action != .none else { return }
            switch action {
            case .volume: setLevel(action, Volume.get().map { $0 + (positive ? 0.0625 : -0.0625) })
            case .brightness: setLevel(action, Brightness.get().map { $0 + (positive ? 0.0625 : -0.0625) })
            case .seek: skip(forward: positive)
            case .track: changeTrack(next: positive)
            case .none: break
            }
        case .button(let button):
            switch button {
            case .previous: changeTrack(next: false)
            case .back: skip(forward: false)
            case .playPause: report(Media.togglePlayPause(), button.symbol, "Play / Pause")
            case .forward: skip(forward: true)
            case .next: changeTrack(next: true)
            case .mute: toggleMute()
            case .keepAwake: toggleKeepAwake()
            case .screenshotFull: takeScreenshot(.fullScreen)
            case .screenshotArea: takeScreenshot(.area)
            }
        }
        // After a tap the finger is gone, so flash the button.
        if panelOpen, !fingerLit { panel.light(hit, for: 0.25) }
    }

    // MARK: Doing things

    private func setLevel(_ action: EdgeAction, _ wanted: Double?) {
        guard let wanted else {
            panel.setStatus(action.symbol, "Not available")
            return
        }
        let value = min(1, max(0, wanted))
        let percent = "\(Int((value * 100).rounded()))%"
        if action == .volume {
            Volume.set(value)
            panel.model.volume = value
            panel.model.muted = value <= 0.001
            panel.setStatus(value <= 0.001 ? "speaker.slash.fill" : action.symbol, "Volume \(percent)")
        } else {
            Brightness.set(value)
            panel.model.brightness = value
            panel.setStatus(action.symbol, "Brightness \(percent)")
        }
    }

    private func skip(forward: Bool) {
        let sent = Media.skip(forward: forward, seconds: Double(skipSeconds))
        let total = skips.add(
            forward ? skipSeconds : -skipSeconds, time: ProcessInfo.processInfo.systemUptime
        )
        report(sent, forward ? "goforward" : "gobackward", total > 0 ? "+\(total) sec" : "\(total) sec")
    }

    private func changeTrack(next: Bool) {
        let sent = next ? Media.nextTrack() : Media.previousTrack()
        report(sent, next ? "forward.end.fill" : "backward.end.fill", next ? "Next" : "Previous")
    }

    private func toggleMute() {
        guard let muted = Volume.toggleMute() else {
            panel.setStatus("speaker.slash.fill", "Not available")
            return
        }
        panel.model.muted = muted
        panel.setStatus(muted ? "speaker.slash.fill" : "speaker.wave.2.fill", muted ? "Muted" : "Sound on")
    }

    private func toggleKeepAwake() {
        KeepAwake.toggle()
        panel.model.awake = KeepAwake.isOn
        panel.setStatus("cup.and.saucer.fill", KeepAwake.isOn ? "Screen stays on" : "Normal sleep")
    }

    private func takeScreenshot(_ mode: ScreenshotTool.Mode) {
        // Get the pad out of the way first, and keep it away until the key is
        // pressed again.
        suppressed = true
        close()
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 400_000_000)
            ScreenshotTool.open(mode)
        }
    }

    private func report(_ sent: Bool, _ symbol: String, _ text: String) {
        panel.setStatus(symbol, sent ? text : "Not available")
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem?
    private var window: NSWindow?
    private let enabledItem = NSMenuItem(title: "Enabled", action: #selector(AppDelegate.toggleEnabled), keyEquivalent: "")

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Before anything is laid out.
        GestureEngine.aspect = Trackpad().measureAspect() ?? GestureEngine.aspect
        Controller.shared.applySettings(Settings.shared)
        Controller.shared.start()
        buildMenu()

        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(didWake), name: NSWorkspace.didWakeNotification, object: nil
        )

        if !Controller.shared.trackpad.start() {
            let alert = NSAlert()
            alert.messageText = "Trackpad could not be read"
            alert.informativeText = "This version of macOS may have changed the trackpad interface EdgeSlide uses."
            alert.runModal()
        }

        if !UserDefaults.standard.bool(forKey: "launchedBefore") {
            UserDefaults.standard.set(true, forKey: "launchedBefore")
            openSettings()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        Controller.shared.close()
        Controller.shared.trackpad.stop()
    }

    /// Opening the app again shows its settings.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        openSettings()
        return true
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        enabledItem.state = Settings.shared.enabled ? .on : .off
    }

    /// The app logo, reduced to four coloured edges and a finger dot.
    private static func menuBarIcon() -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
            func bar(_ rect: NSRect, _ color: NSColor) {
                color.setFill()
                NSBezierPath(roundedRect: rect, xRadius: 1.5, yRadius: 1.5).fill()
            }
            bar(NSRect(x: 1, y: 4.5, width: 3, height: 9), NSColor.systemOrange)
            bar(NSRect(x: 14, y: 4.5, width: 3, height: 9), NSColor.systemPink)
            bar(NSRect(x: 4.5, y: 14, width: 9, height: 3), NSColor.systemBlue)
            bar(NSRect(x: 4.5, y: 1, width: 9, height: 3), NSColor.systemGreen)
            NSColor.labelColor.setFill()
            NSBezierPath(ovalIn: NSRect(x: 7, y: 7, width: 4, height: 4)).fill()
            return true
        }
        image.isTemplate = false
        image.accessibilityDescription = "EdgeSlide"
        return image
    }

    private func buildMenu() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = AppDelegate.menuBarIcon()
        let menu = NSMenu()
        menu.delegate = self
        enabledItem.target = self
        menu.addItem(enabledItem)
        let settingsItem = NSMenuItem(title: "Settings…", action: #selector(openSettings), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(
            title: "Quit EdgeSlide", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"
        ))
        item.menu = menu
        statusItem = item
    }

    @objc private func toggleEnabled() {
        Settings.shared.enabled.toggle()
    }

    @objc private func openSettings() {
        if window == nil {
            let created = NSWindow(contentViewController: NSHostingController(
                rootView: SettingsView(settings: Settings.shared)
            ))
            created.title = "EdgeSlide"
            created.styleMask = [.titled, .closable]
            created.isReleasedWhenClosed = false
            created.center()
            window = created
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    /// Trackpad callbacks can stop after sleep, so reconnect.
    @objc private func didWake() {
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            Controller.shared.trackpad.start()
        }
    }
}

@main
enum Main {
    @MainActor
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { app.run() }
    }
}
