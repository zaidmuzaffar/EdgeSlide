import AppKit
import ServiceManagement
import SwiftUI

enum TriggerKey: String, CaseIterable, Identifiable {
    case option, control, command, fn

    var id: String { rawValue }

    var title: String {
        switch self {
        case .option: return "⌥ Option"
        case .control: return "⌃ Control"
        case .command: return "⌘ Command"
        case .fn: return "fn / Globe"
        }
    }

    var flag: CGEventFlags {
        switch self {
        case .option: return .maskAlternate
        case .control: return .maskControl
        case .command: return .maskCommand
        case .fn: return .maskSecondaryFn
        }
    }
}

@MainActor
final class Settings: ObservableObject {
    static let shared = Settings()

    @Published var actions: [Edge: EdgeAction] { didSet { save() } }
    @Published var trigger: TriggerKey { didSet { save() } }
    @Published var sensitivity: Double { didSet { save() } }
    @Published var edgeWidth: Double { didSet { save() } }
    @Published var enabled: Bool { didSet { save() } }
    @Published var showPanel: Bool { didSet { save() } }
    @Published var skipSeconds: Int { didSet { save() } }
    @Published var buttons: [PadSlot: PadButton] { didSet { save() } }

    static let skipChoices = [5, 10, 15, 20, 25, 30]

    var layout: PadLayout { PadLayout(edgeWidth: edgeWidth, buttons: buttons) }

    private let defaults = UserDefaults.standard

    static let defaultActions: [Edge: EdgeAction] = [
        .left: .brightness, .right: .volume, .top: .seek, .bottom: .track
    ]

    private init() {
        let store = UserDefaults.standard
        var loaded = Settings.defaultActions
        for edge in Edge.allCases {
            guard let raw = store.string(forKey: "action.\(edge.rawValue)") else { continue }
            // Version 1.0 had two key-press seek actions.
            let name = raw.hasPrefix("seek") ? EdgeAction.seek.rawValue : raw
            if let action = EdgeAction(rawValue: name) { loaded[edge] = action }
        }
        // From 2.2 a swipe along the top is 10 seconds back or forward. Set it
        // once; after that the choice in Settings counts.
        if !store.bool(forKey: "topSwipeSet") {
            store.set(true, forKey: "topSwipeSet")
            store.set(EdgeAction.seek.rawValue, forKey: "action.top")
            loaded[.top] = .seek
        }
        actions = loaded
        trigger = TriggerKey(rawValue: store.string(forKey: "trigger") ?? "") ?? .option
        sensitivity = store.object(forKey: "sensitivity") as? Double ?? 1.0
        edgeWidth = min(0.18, store.object(forKey: "edgeWidth") as? Double ?? 0.12)
        enabled = store.object(forKey: "enabled") as? Bool ?? true
        showPanel = store.object(forKey: "showPanel") as? Bool ?? true
        let seconds = store.integer(forKey: "skipSeconds")
        skipSeconds = Settings.skipChoices.contains(seconds) ? seconds : 10

        var saved: [PadSlot: PadButton] = [:]
        for (slot, button) in store.dictionary(forKey: "layout") as? [String: String] ?? [:] {
            if let slot = PadSlot(rawValue: slot), let button = PadButton(rawValue: button) {
                saved[slot] = button
            }
        }
        buttons = PadLayout(edgeWidth: 0.12, buttons: saved).buttons // default when incomplete
    }

    func action(for edge: Edge) -> EdgeAction { actions[edge] ?? .none }

    private func save() {
        for (edge, action) in actions {
            defaults.set(action.rawValue, forKey: "action.\(edge.rawValue)")
        }
        defaults.set(trigger.rawValue, forKey: "trigger")
        defaults.set(sensitivity, forKey: "sensitivity")
        defaults.set(edgeWidth, forKey: "edgeWidth")
        defaults.set(enabled, forKey: "enabled")
        defaults.set(showPanel, forKey: "showPanel")
        defaults.set(skipSeconds, forKey: "skipSeconds")
        var names: [String: String] = [:]
        for (slot, button) in buttons { names[slot.rawValue] = button.rawValue }
        defaults.set(names, forKey: "layout")
        Controller.shared.applySettings(self)
    }
}

struct SettingsView: View {
    @ObservedObject var settings: Settings
    @State private var directScreenshots = ScreenshotTool.isDirect
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            TrackpadDiagram(settings: settings)
            edgePickers
            Divider()
            options
        }
        .padding(24)
        .frame(width: 480)
    }

    private var header: some View {
        HStack(spacing: 12) {
            Image(nsImage: NSApplication.shared.applicationIconImage)
                .resizable()
                .frame(width: 56, height: 56)
            VStack(alignment: .leading, spacing: 3) {
                Text("EdgeSlide").font(.title2.bold())
                Text("Hold \(settings.trigger.title), then slide along an edge or click a button.")
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Toggle("Enabled", isOn: $settings.enabled)
                .toggleStyle(.switch)
                .labelsHidden()
        }
    }

    private var edgePickers: some View {
        Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 10) {
            ForEach(Edge.allCases, id: \.self) { edge in
                GridRow {
                    Text("\(edge.rawValue.capitalized) \(edge.isVertical ? "slide" : "swipe")")
                    Picker("", selection: binding(for: edge)) {
                        ForEach(EdgeAction.allCases) { action in
                            Text(action.title).tag(action)
                        }
                    }
                    .labelsHidden()
                }
            }
        }
    }

    private var options: some View {
        Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 12) {
            GridRow {
                Text("Key")
                Picker("", selection: $settings.trigger) {
                    ForEach(TriggerKey.allCases) { key in
                        Text(key.title).tag(key)
                    }
                }
                .labelsHidden()
            }
            GridRow {
                Text("Skip by")
                Picker("", selection: $settings.skipSeconds) {
                    ForEach(Settings.skipChoices, id: \.self) { seconds in
                        Text("\(seconds) sec").tag(seconds)
                    }
                }
                .labelsHidden()
            }
            GridRow {
                Text("Speed")
                Slider(value: $settings.sensitivity, in: 0.4...2.5)
            }
            GridRow {
                Text("Edge size")
                Slider(value: $settings.edgeWidth, in: 0.08...0.18)
            }
            GridRow {
                Text("Panel")
                Toggle("Show the colour trackpad on screen", isOn: $settings.showPanel)
            }
            GridRow {
                Text("Screenshot")
                if directScreenshots {
                    Text("Instant, with the + cursor").foregroundStyle(.secondary)
                } else {
                    Button("Allow instant screenshots…") {
                        ScreenshotTool.askForPermission()
                        directScreenshots = ScreenshotTool.isDirect
                    }
                }
            }
            GridRow {
                Text("Startup")
                Toggle("Open at login", isOn: Binding(
                    get: { launchAtLogin },
                    set: { setLaunchAtLogin($0) }
                ))
            }
        }
    }

    private func binding(for edge: Edge) -> Binding<EdgeAction> {
        Binding(
            get: { settings.action(for: edge) },
            set: { settings.actions[edge] = $0 }
        )
    }

    private func setLaunchAtLogin(_ on: Bool) {
        do {
            if on {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            NSAlert(error: error).runModal()
        }
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }
}

/// A live picture of the trackpad. In edit mode its buttons wiggle and can be
/// dragged around, like apps on an iPhone: the one underneath moves out of the
/// way at once, and comes back if the dragged one moves on.
private struct TrackpadDiagram: View {
    @ObservedObject var settings: Settings

    private enum Item: Hashable {
        case slot(PadSlot)
        case side(Edge)
    }

    @State private var editing = false
    @State private var dragged: Item?
    /// The item under the dragged one. It is shown in the dragged one's place.
    @State private var target: Item?
    /// The dropped button is gliding into its new place.
    @State private var settling = false
    @State private var offset = CGSize.zero

    private let width = 340.0
    private var height: Double { width / GestureEngine.aspect }
    private var side: Double { width * settings.edgeWidth }
    private var bar: Double { height * settings.layout.edgeHeight }

    private static let items: [Item] =
        [.side(.left), .side(.right)] + PadSlot.allCases.map { Item.slot($0) }

    var body: some View {
        VStack(spacing: 10) {
            TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !editing)) { context in
                pad(time: context.date.timeIntervalSinceReferenceDate)
            }
            controls
        }
        .frame(maxWidth: .infinity)
        .opacity(settings.enabled ? 1 : 0.4)
    }

    private var controls: some View {
        HStack {
            Text(editing ? "Drag a button to its new place." : "Want another order?")
                .font(.callout)
                .foregroundStyle(.secondary)
            Spacer()
            if editing {
                Button("Reset") {
                    withAnimation(.spring()) { settings.buttons = PadLayout.defaultButtons }
                }
            }
            Button(editing ? "Done" : "Edit layout") {
                editing.toggle()
                guard !settling else { return } // finishes by itself
                dragged = nil
                target = nil
                offset = .zero
            }
        }
        .frame(width: width)
    }

    private func pad(time: Double) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(LinearGradient(
                    colors: [Color(red: 0.16, green: 0.09, blue: 0.32), Color(red: 0.03, green: 0.12, blue: 0.22)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ))
            ForEach(TrackpadDiagram.items, id: \.self) { item in
                tile(item, time: time)
            }
        }
        .frame(width: width, height: height)
        .coordinateSpace(name: "pad")
    }

    private func tile(_ item: Item, time: Double) -> some View {
        let isDragged = dragged == item
        let isMovedAway = !isDragged && dragged != nil && target == item
        // Where it is shown: a button that made room sits in the gap.
        let home = rect(of: item)
        let frame = isMovedAway ? rect(of: dragged ?? item) : home
        // The dragged one takes the shape of the place it is over.
        let shape = isDragged ? rect(of: target ?? item) : frame
        let lifted = isDragged && !settling
        return face(of: item, width: Double(shape.width) - 8, height: Double(shape.height) - 8)
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(Color.white.opacity(lifted ? 0.9 : 0.2), lineWidth: lifted ? 2 : 1)
            )
            .scaleEffect(lifted ? 1.12 : 1)
            .rotationEffect(.degrees(wiggle(item, time: time, still: isDragged)))
            .shadow(color: Color.black.opacity(lifted ? 0.5 : 0), radius: 10)
            .position(x: frame.midX, y: frame.midY)
            .offset(isDragged ? offset : .zero)
            .zIndex(isDragged ? 1 : 0)
            .gesture(drag(item), including: editing ? .all : .none)
    }

    private func wiggle(_ item: Item, time: Double, still: Bool) -> Double {
        guard editing, !still else { return 0 }
        // A different phase each, so they do not move as one block.
        let phase = Double(TrackpadDiagram.items.firstIndex(of: item) ?? 0) * 1.3
        return sin(time * 20 + phase) * 1.5
    }

    private func drag(_ item: Item) -> some Gesture {
        DragGesture(minimumDistance: 2, coordinateSpace: .named("pad"))
            .onChanged { value in
                guard !settling else { return }
                dragged = item
                offset = value.translation
                let spot = place(at: value.location, for: item)
                let under = spot == item ? nil : spot
                if under != target {
                    withAnimation(TrackpadDiagram.spring) { target = under }
                }
            }
            .onEnded { _ in
                guard !settling, dragged == item else { return }
                drop(item)
            }
    }

    private static let spring = Animation.spring(response: 0.3, dampingFraction: 0.75)

    private func drop(_ item: Item) {
        guard let destination = target else {
            withAnimation(TrackpadDiagram.spring) {
                dragged = nil
                offset = .zero
            }
            return
        }
        // Glide into place first. Then store the swap without any animation,
        // since everything is already where it belongs.
        let from = rect(of: item)
        let to = rect(of: destination)
        withAnimation(TrackpadDiagram.spring) {
            settling = true
            offset = CGSize(width: to.midX - from.midX, height: to.midY - from.midY)
        }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 380_000_000)
            var instant = Transaction()
            instant.disablesAnimations = true
            withTransaction(instant) {
                swap(item, destination)
                dragged = nil
                target = nil
                offset = .zero
                settling = false
            }
        }
    }

    /// Buttons swap with buttons, and the two side strips with each other.
    private func place(at point: CGPoint, for item: Item) -> Item? {
        switch item {
        case .slot:
            let x = Double(point.x) / width
            let y = 1 - Double(point.y) / height
            return settings.layout.slot(x: x, y: y).map { Item.slot($0) }
        case .side:
            return Double(point.x) < width / 2 ? .side(.left) : .side(.right)
        }
    }

    private func swap(_ first: Item, _ second: Item) {
        guard first != second else { return }
        switch (first, second) {
        case (.slot(let a), .slot(let b)):
            var layout = settings.layout
            layout.swap(a, b)
            settings.buttons = layout.buttons
        case (.side(let a), .side(let b)):
            var actions = settings.actions
            actions[a] = settings.action(for: b)
            actions[b] = settings.action(for: a)
            settings.actions = actions
        default:
            break
        }
    }

    private func rect(of item: Item) -> CGRect {
        let top = (width - side * 2) / 3
        let bottom = (width - side * 2) / 2
        let low = height - bar
        switch item {
        case .side(let edge):
            return CGRect(x: edge == .left ? 0 : width - side, y: bar, width: side, height: height - bar * 2)
        case .slot(let slot):
            switch slot {
            case .topLeft: return CGRect(x: 0, y: 0, width: side, height: bar)
            case .top1: return CGRect(x: side, y: 0, width: top, height: bar)
            case .top2: return CGRect(x: side + top, y: 0, width: top, height: bar)
            case .top3: return CGRect(x: side + top * 2, y: 0, width: top, height: bar)
            case .topRight: return CGRect(x: width - side, y: 0, width: side, height: bar)
            case .bottomLeft: return CGRect(x: 0, y: low, width: side, height: bar)
            case .bottom1: return CGRect(x: side, y: low, width: bottom, height: bar)
            case .bottom2: return CGRect(x: side + bottom, y: low, width: bottom, height: bar)
            case .bottomRight: return CGRect(x: width - side, y: low, width: side, height: bar)
            }
        }
    }

    @ViewBuilder
    private func face(of item: Item, width: Double, height: Double) -> some View {
        switch item {
        case .slot(let slot):
            let button = settings.layout.button(in: slot)
            plate(button.colors, width: width, height: height) {
                PadIcon(symbol: button.symbol, button: button, seconds: settings.skipSeconds, size: 15)
            }
        case .side(let edge):
            let action = settings.action(for: edge)
            plate(action.colors, width: width, height: height) {
                Image(systemName: action.symbol).font(.system(size: 15, weight: .bold))
            }
            .opacity(action == EdgeAction.none ? 0.3 : 1)
        }
    }

    private func plate<Icon: View>(
        _ colors: [Color], width: Double, height: Double, @ViewBuilder icon: () -> Icon
    ) -> some View {
        RoundedRectangle(cornerRadius: 11, style: .continuous)
            .fill(LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing))
            .frame(width: width, height: height)
            .overlay(icon().foregroundColor(.white))
    }
}
