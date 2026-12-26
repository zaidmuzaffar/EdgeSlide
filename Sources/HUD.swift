import AppKit
import SwiftUI

// MARK: - Colours

extension EdgeAction {
    var colors: [Color] {
        switch self {
        case .volume: return [Color(red: 1.00, green: 0.25, blue: 0.62), Color(red: 0.58, green: 0.30, blue: 1.00)]
        case .brightness: return [Color(red: 1.00, green: 0.86, blue: 0.20), Color(red: 1.00, green: 0.48, blue: 0.10)]
        case .seek: return [Color(red: 0.15, green: 0.85, blue: 1.00), Color(red: 0.16, green: 0.45, blue: 1.00)]
        case .track: return [Color(red: 0.35, green: 0.95, blue: 0.50), Color(red: 0.05, green: 0.70, blue: 0.62)]
        case .none: return [Color.gray, Color.gray]
        }
    }
}

extension PadButton {
    var symbol: String {
        switch self {
        case .previous: return "backward.end.fill"
        case .back: return "gobackward"
        case .playPause: return "playpause.fill"
        case .forward: return "goforward"
        case .next: return "forward.end.fill"
        case .keepAwake: return "cup.and.saucer.fill"
        case .screenshotFull: return "macwindow"
        case .screenshotArea: return "plus.viewfinder"
        case .mute: return "speaker.slash.fill"
        }
    }

    /// Shown on the wide tiles whose symbol is not obvious.
    var label: String? {
        switch self {
        case .screenshotFull: return "Full screen"
        case .screenshotArea: return "Select area"
        default: return nil
        }
    }

    var colors: [Color] {
        switch self {
        case .previous, .next: return EdgeAction.track.colors
        case .back, .forward: return EdgeAction.seek.colors
        case .keepAwake: return [Color(red: 1.00, green: 0.66, blue: 0.28), Color(red: 0.92, green: 0.28, blue: 0.22)]
        case .screenshotArea: return [Color(red: 0.60, green: 0.52, blue: 1.00), Color(red: 0.36, green: 0.24, blue: 0.94)]
        case .screenshotFull: return [Color(red: 0.25, green: 0.90, blue: 0.80), Color(red: 0.05, green: 0.55, blue: 0.72)]
        case .mute: return EdgeAction.volume.colors
        case .playPause: return [Color(red: 1.00, green: 0.42, blue: 0.35), Color(red: 0.95, green: 0.15, blue: 0.45)]
        }
    }
}

/// A button's symbol. The two skip buttons carry their number of seconds.
struct PadIcon: View {
    let symbol: String
    let button: PadButton
    let seconds: Int
    let size: Double

    /// Apple only draws these numbers; the others are put together here.
    private static let drawn = [5, 10, 15, 30]

    var body: some View {
        if button == .back || button == .forward {
            if PadIcon.drawn.contains(seconds) {
                Image(systemName: "\(symbol).\(seconds)")
                    .font(.system(size: size, weight: .bold))
            } else {
                ZStack {
                    Image(systemName: symbol)
                        .font(.system(size: size, weight: .bold))
                    Text("\(seconds)")
                        .font(.system(size: size * 0.4, weight: .heavy, design: .rounded))
                        .offset(y: CGFloat(size * 0.06))
                }
            }
        } else {
            Image(systemName: symbol)
                .font(.system(size: size, weight: .bold))
        }
    }
}

// MARK: - Model

@MainActor
final class PanelModel: ObservableObject {
    @Published var visible = false
    @Published var actions: [Edge: EdgeAction] = [:]
    @Published var layout = PadLayout(edgeWidth: 0.12)
    @Published var volume: Double?
    @Published var brightness: Double?
    @Published var muted = false
    @Published var skipSeconds = 10
    @Published var awake = false
    /// Finger position on the trackpad, 0...1 from the bottom-left.
    @Published var finger: CGPoint?
    /// The zone or button lit up right now.
    @Published var lit: PadHit?
    @Published var statusSymbol = "hand.draw.fill"
    @Published var status = ""

    /// The speaker is crossed out only while the sound is off.
    func symbol(for button: PadButton) -> String {
        button == .mute && !muted ? "speaker.wave.2.fill" : button.symbol
    }

    func symbol(for action: EdgeAction) -> String {
        action == .volume && muted ? "speaker.slash.fill" : action.symbol
    }

    /// Switches are dim while off. Plain buttons are always bright.
    func isBright(_ button: PadButton) -> Bool {
        switch button {
        case .mute: return muted
        case .keepAwake: return awake
        default: return true
        }
    }

    func level(for action: EdgeAction) -> Double? {
        switch action {
        case .volume: return volume
        case .brightness: return brightness
        default: return nil
        }
    }
}

// MARK: - Views

enum PadMetrics {
    static let width = 480.0
    static var height: Double { width / GestureEngine.aspect }
    /// Room around the pad for its glow.
    static let margin = 40.0
}

private struct EdgeStrip: View {
    let edge: Edge
    let action: EdgeAction
    let symbol: String
    let level: Double?
    let lit: Bool
    let width: Double
    let height: Double

    private var gradient: LinearGradient {
        LinearGradient(
            colors: action.colors,
            startPoint: edge.isVertical ? .top : .leading,
            endPoint: edge.isVertical ? .bottom : .trailing
        )
    }

    var body: some View {
        ZStack(alignment: edge.isVertical ? .bottom : .leading) {
            Rectangle()
                .fill(gradient)
                .opacity(level == nil ? (lit ? 1.0 : 0.72) : 0.25)
            if let level {
                Rectangle()
                    .fill(gradient)
                    .frame(width: fillWidth(level), height: fillHeight(level))
            }
            glyphs.frame(width: width, height: height)
        }
        .frame(width: width, height: height)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.white.opacity(lit ? 0.9 : 0.25), lineWidth: lit ? 2 : 1)
        )
        .shadow(color: action.colors[0].opacity(lit ? 0.8 : 0.3), radius: lit ? 14 : 6)
        .animation(.easeOut(duration: 0.15), value: lit)
    }

    private func fillWidth(_ level: Double) -> CGFloat {
        CGFloat(edge.isVertical ? width : width * level)
    }

    private func fillHeight(_ level: Double) -> CGFloat {
        CGFloat(edge.isVertical ? height * level : height)
    }

    @ViewBuilder
    private var glyphs: some View {
        if edge.isVertical {
            VStack {
                hint("chevron.up")
                Spacer()
                icon
                if let level { percent(level) }
                Spacer()
                hint("chevron.down")
            }
            .padding(.vertical, 14)
        } else {
            HStack {
                hint("chevron.left")
                Spacer()
                icon
                if let level { percent(level) }
                Spacer()
                hint("chevron.right")
            }
            .padding(.horizontal, 16)
        }
    }

    private var icon: some View {
        Image(systemName: symbol)
            .font(.system(size: 20, weight: .bold))
            .foregroundColor(.white)
            .shadow(color: Color.black.opacity(0.45), radius: 3)
    }

    private func hint(_ name: String) -> some View {
        Image(systemName: name)
            .font(.system(size: 14, weight: .heavy))
            .foregroundColor(Color.white.opacity(0.9))
            .shadow(color: Color.black.opacity(0.45), radius: 2)
    }

    private func percent(_ level: Double) -> some View {
        Text("\(Int((level * 100).rounded()))")
            .font(.system(size: 13, weight: .bold, design: .rounded))
            .monospacedDigit()
            .foregroundColor(.white)
            .shadow(color: Color.black.opacity(0.45), radius: 2)
    }
}

private struct ButtonTile: View {
    let button: PadButton
    let symbol: String
    let seconds: Int
    let lit: Bool
    let bright: Bool
    let width: Double
    let height: Double

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        return ZStack {
            shape.fill(LinearGradient(
                colors: button.colors, startPoint: .topLeading, endPoint: .bottomTrailing
            ))
            .opacity(bright ? 1.0 : 0.3)
            shape.strokeBorder(Color.white.opacity(lit ? 0.95 : 0.3), lineWidth: lit ? 3 : 1)
            HStack(spacing: 7) {
                PadIcon(symbol: symbol, button: button, seconds: seconds, size: 19)
                // Corners only have room for the symbol.
                if width > 110, let label = button.label {
                    Text(label)
                        .font(.system(size: 12, weight: .bold, design: .rounded))
                        .lineLimit(1)
                }
            }
            .foregroundColor(.white)
            .shadow(color: Color.black.opacity(0.4), radius: 2)
        }
        .frame(width: width, height: height)
        .shadow(color: button.colors[0].opacity(lit ? 0.9 : 0.35), radius: lit ? 16 : 6)
        .scaleEffect(lit ? 1.08 : 1.0)
        .animation(.spring(response: 0.25, dampingFraction: 0.55), value: lit)
    }
}

private struct PadView: View {
    @ObservedObject var model: PanelModel

    private let width = PadMetrics.width
    private let height = PadMetrics.height
    private let gap = 6.0

    var body: some View {
        ZStack {
            background
            strips
            buttons
            fingerGlow
            statusPill
        }
        .frame(width: width, height: height)
        .scaleEffect(model.visible ? 1.0 : 0.88)
        .opacity(model.visible ? 1.0 : 0.0)
        .animation(.spring(response: 0.28, dampingFraction: 0.72), value: model.visible)
        .frame(width: width + PadMetrics.margin * 2, height: height + PadMetrics.margin * 2)
    }

    private var background: some View {
        let shape = RoundedRectangle(cornerRadius: 26, style: .continuous)
        return ZStack {
            shape.fill(LinearGradient(
                colors: [
                    Color(red: 0.16, green: 0.09, blue: 0.32),
                    Color(red: 0.05, green: 0.07, blue: 0.20),
                    Color(red: 0.03, green: 0.14, blue: 0.22)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            ))
            .opacity(0.94)
            rainbowBorder
        }
    }

    /// Only animates while the panel is on screen, so it costs nothing when hidden.
    private var rainbowBorder: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !model.visible)) { context in
            let seconds = context.date.timeIntervalSinceReferenceDate
            let turn = (seconds / 5.0).truncatingRemainder(dividingBy: 1.0) * 360.0
            RoundedRectangle(cornerRadius: 26, style: .continuous)
                .strokeBorder(
                    AngularGradient(
                        gradient: Gradient(colors: [.pink, .orange, .yellow, .green, .cyan, .blue, .purple, .pink]),
                        center: .center,
                        angle: .degrees(turn)
                    ),
                    lineWidth: 3
                )
                .shadow(color: Color.purple.opacity(0.55), radius: 14)
        }
    }

    private var sideWidth: Double { width * model.layout.edgeWidth }
    private var barHeight: Double { height * model.layout.edgeHeight }

    private var strips: some View {
        ZStack {
            strip(.left, width: sideWidth, height: height - barHeight * 2)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            strip(.right, width: sideWidth, height: height - barHeight * 2)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
        }
    }

    private var buttons: some View {
        ZStack {
            corner(.topLeft, alignment: .topLeading)
            corner(.topRight, alignment: .topTrailing)
            corner(.bottomLeft, alignment: .bottomLeading)
            corner(.bottomRight, alignment: .bottomTrailing)
            row(PadSlot.topRow)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            row(PadSlot.bottomRow)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        }
    }

    private func corner(_ slot: PadSlot, alignment: Alignment) -> some View {
        tile(model.layout.button(in: slot), width: sideWidth)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: alignment)
    }

    private func row(_ slots: [PadSlot]) -> some View {
        let column = (width - sideWidth * 2) / Double(slots.count)
        return HStack(spacing: 0) {
            ForEach(slots, id: \.self) { slot in
                tile(model.layout.button(in: slot), width: column)
            }
        }
    }

    private func tile(_ button: PadButton, width: Double) -> some View {
        ButtonTile(
            button: button,
            symbol: model.symbol(for: button),
            seconds: model.skipSeconds,
            lit: model.lit == .button(button),
            bright: model.isBright(button),
            width: width - gap * 2,
            height: barHeight - gap * 2
        )
        .padding(gap)
    }

    @ViewBuilder
    private func strip(_ edge: Edge, width: Double, height: Double) -> some View {
        let action: EdgeAction = model.actions[edge] ?? EdgeAction.none
        if action != EdgeAction.none {
            EdgeStrip(
                edge: edge,
                action: action,
                symbol: model.symbol(for: action),
                level: model.level(for: action),
                lit: isLit(edge),
                width: width - gap * 2,
                height: height - gap * 2
            )
            .padding(gap)
        }
    }

    private func isLit(_ edge: Edge) -> Bool {
        if case .edge(let current, _) = model.lit { return current == edge }
        return false
    }

    /// Sits above the pad, so the middle stays empty.
    @ViewBuilder
    private var statusPill: some View {
        if !model.status.isEmpty {
            HStack(spacing: 7) {
                Image(systemName: model.statusSymbol)
                Text(model.status).monospacedDigit()
            }
            .font(.system(size: 13, weight: .bold, design: .rounded))
            .foregroundColor(.white)
            .padding(.horizontal, 14)
            .frame(height: 28)
            .background(Capsule().fill(Color(red: 0.12, green: 0.08, blue: 0.26).opacity(0.94)))
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.25)))
            .offset(y: CGFloat(-height / 2 - 20))
        }
    }

    @ViewBuilder
    private var fingerGlow: some View {
        if let finger = model.finger {
            Circle()
                .fill(RadialGradient(
                    colors: [Color.white.opacity(0.75), Color.white.opacity(0.0)],
                    center: .center, startRadius: 0, endRadius: 26
                ))
                .frame(width: 52, height: 52)
                .position(x: CGFloat(width) * finger.x, y: CGFloat(height) * (1 - finger.y))
                .allowsHitTesting(false)
        }
    }
}

// MARK: - Window

private final class ClickView: NSView {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) {}
    /// Control-click arrives as a right click.
    override func rightMouseDown(with event: NSEvent) {}
}

/// An invisible patch under the resting cursor. It swallows the click meant for
/// a pad button, so the app behind does not get it.
@MainActor
final class ClickCatcher {
    private let window: NSPanel
    private let size = 60.0
    private var removal: Task<Void, Never>?

    init() {
        window = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 60, height: 60),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        window.isOpaque = false
        // Fully clear windows let clicks through.
        window.backgroundColor = NSColor.black.withAlphaComponent(0.01)
        window.hasShadow = false
        window.level = .screenSaver
        window.hidesOnDeactivate = false
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        window.ignoresMouseEvents = false
        window.contentView = ClickView()
    }

    func place() {
        removal?.cancel()
        removal = nil
        guard !window.isVisible else { return }
        let mouse = NSEvent.mouseLocation
        window.setFrameOrigin(NSPoint(x: Double(mouse.x) - size / 2, y: Double(mouse.y) - size / 2))
        window.orderFrontRegardless()
    }

    func remove() {
        removal?.cancel()
        removal = nil
        if window.isVisible { window.orderOut(nil) }
    }

    /// With tap to click, the click comes just after the finger has lifted.
    func removeSoon() {
        guard window.isVisible, removal == nil else { return }
        removal = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 350_000_000)
            guard !Task.isCancelled else { return }
            self?.remove()
        }
    }
}

@MainActor
final class PadPanel {
    let model = PanelModel()

    private let window: NSPanel
    private var hideTask: Task<Void, Never>?
    private var litTask: Task<Void, Never>?

    init() {
        let size = NSSize(
            width: PadMetrics.width + PadMetrics.margin * 2,
            height: PadMetrics.height + PadMetrics.margin * 2
        )
        window = NSPanel(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.level = .screenSaver
        window.hidesOnDeactivate = false
        // Also shows above full-screen video.
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]

        // Only a picture: clicks and scrolling go to whatever is behind it.
        window.ignoresMouseEvents = true

        let view = NSHostingView(rootView: PadView(model: model))
        view.frame = NSRect(origin: .zero, size: size)
        window.contentView = view
    }

    func show() {
        hideTask?.cancel()
        hideTask = nil
        guard !model.visible else { return }

        model.volume = Volume.get()
        model.brightness = Brightness.get()
        model.muted = Volume.isMuted() ?? false
        model.awake = KeepAwake.isOn
        model.lit = nil
        setStatus("hand.draw.fill", "")

        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
        if let frame = screen?.visibleFrame {
            window.setFrameOrigin(NSPoint(
                x: frame.midX - window.frame.width / 2,
                y: frame.minY + 30
            ))
        }
        window.orderFrontRegardless()
        model.visible = true
    }

    func hide(after delay: Double = 0) {
        hideTask?.cancel()
        hideTask = Task { @MainActor [weak self] in
            if delay > 0 { try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000)) }
            guard !Task.isCancelled else { return }
            self?.model.visible = false
            self?.model.finger = nil
            // Let the closing animation finish.
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard !Task.isCancelled else { return }
            self?.window.orderOut(nil)
        }
    }

    func setStatus(_ symbol: String, _ text: String) {
        model.statusSymbol = symbol
        model.status = text
    }

    func light(_ hit: PadHit?, for seconds: Double? = nil) {
        litTask?.cancel()
        model.lit = hit
        guard let seconds else { return }
        litTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            guard !Task.isCancelled else { return }
            self?.model.lit = nil
        }
    }
}
