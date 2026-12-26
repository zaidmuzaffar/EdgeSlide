import Foundation

/// Pure gesture logic. No AppKit here, so it can be tested on its own.

enum Edge: String, CaseIterable, Hashable {
    case left, right, top, bottom

    var isVertical: Bool { self == .left || self == .right }
}

struct Touch {
    var id: Int32
    /// Normalised trackpad position: (0,0) is bottom-left, (1,1) is top-right.
    var x: Double
    var y: Double
}

enum GestureEvent: Equatable {
    case began(Edge)
    /// Total signed distance since the gesture began. Up and right are positive.
    case moved(Edge, Double)
    case ended(Edge)
}

struct GestureEngine {
    /// Trackpad width divided by height. Measured from the real trackpad at
    /// launch, so strips are equally thick and the on-screen pad has its shape.
    static var aspect = 1.6

    /// Thickness of a side strip as a fraction of the trackpad's width.
    var edgeWidth = 0.12
    /// The same physical thickness, as a fraction of the trackpad's height.
    var edgeHeight: Double { edgeWidth * Self.aspect }
    /// With the pad on screen only the side strips slide. The corners, top and
    /// bottom hold buttons, which PressDetector looks after.
    var sidesOnly = false
    /// Travel needed before a touch counts as a slide.
    var threshold = 0.02

    private enum State {
        case idle
        /// This touch cannot start a gesture; wait for it to lift.
        case rejected(Int32)
        case pending(Touch, [Edge])
        case active(Touch, Edge)
    }

    private var state = State.idle

    init() {}

    mutating func process(_ touches: [Touch], modifierDown: Bool) -> [GestureEvent] {
        guard modifierDown, touches.count == 1, let touch = touches.first else {
            return finish()
        }

        switch state {
        case .idle:
            begin(touch)
            return []

        case .rejected(let id):
            if id != touch.id { begin(touch) }
            return []

        case .pending(let start, let edges):
            guard start.id == touch.id else {
                begin(touch)
                return []
            }
            let dx = touch.x - start.x
            let dy = touch.y - start.y
            guard max(abs(dx), abs(dy)) >= threshold else { return [] }

            // In a corner two edges match, so the direction of travel decides.
            let vertical = abs(dy) > abs(dx)
            guard let edge = edges.first(where: { $0.isVertical == vertical }) else {
                state = .rejected(touch.id)
                return []
            }
            state = .active(touch, edge)
            return [.began(edge)]

        case .active(let start, let edge):
            guard start.id == touch.id else {
                let events = finish()
                begin(touch)
                return events
            }
            // Wandering off to another part of the trackpad ends the slide.
            guard stripsAway(touch, from: edge) <= 2 else {
                let events = finish()
                state = .rejected(touch.id)
                return events
            }
            let distance = edge.isVertical ? touch.y - start.y : touch.x - start.x
            return [.moved(edge, distance)]
        }
    }

    /// Distance from the edge, counted in strip thicknesses.
    private func stripsAway(_ touch: Touch, from edge: Edge) -> Double {
        switch edge {
        case .left: return touch.x / edgeWidth
        case .right: return (1 - touch.x) / edgeWidth
        case .top: return (1 - touch.y) / edgeHeight
        case .bottom: return touch.y / edgeHeight
        }
    }

    private mutating func begin(_ touch: Touch) {
        var edges: [Edge] = []
        if touch.x <= edgeWidth { edges.append(.left) }
        if touch.x >= 1 - edgeWidth { edges.append(.right) }
        if touch.y >= 1 - edgeHeight { edges.append(.top) }
        if touch.y <= edgeHeight { edges.append(.bottom) }
        if sidesOnly && edges.contains(where: { !$0.isVertical }) { edges = [] }
        state = edges.isEmpty ? .rejected(touch.id) : .pending(touch, edges)
    }

    private mutating func finish() -> [GestureEvent] {
        defer { state = .idle }
        if case .active(_, let edge) = state { return [.ended(edge)] }
        return []
    }
}

/// Turns one long touch into separate next / previous flicks, so neither the
/// finger nor the key has to be lifted between them.
struct FlickDetector {
    var travel = 0.10
    /// Holding still this long makes the next movement a new flick.
    var pause = 0.15

    private var anchor = 0.0
    private var last = 0.0
    private var lastMove: Double
    /// Direction of a flick still in progress, or 0 when ready for a new one.
    private var direction = 0.0

    init(time: Double) { lastMove = time }

    /// Returns 1 for a flick right, -1 for left, nil for neither.
    mutating func update(_ distance: Double, time: Double) -> Int? {
        if time - lastMove > pause {
            direction = 0
            anchor = last
        }
        if abs(distance - last) > 0.004 {
            last = distance
            lastMove = time
        }
        if direction != 0 {
            // Same flick going on: follow it, and only fire on a turn back.
            if (distance - anchor) * direction > 0 { anchor = distance }
            guard (anchor - distance) * direction >= travel else { return nil }
        } else if abs(distance - anchor) < travel {
            return nil
        }
        direction = distance > anchor ? 1 : -1
        anchor = distance
        return Int(direction)
    }
}

enum PadButton: String, CaseIterable, Hashable {
    case previous, back, playPause, forward, next
    case keepAwake, screenshotFull, screenshotArea, mute
}

enum PadHit: Equatable {
    /// `positive` is the up or right half of the strip.
    case edge(Edge, positive: Bool)
    case button(PadButton)
}

/// The places on the pad that hold a button. Any button can go in any of them.
enum PadSlot: String, CaseIterable, Hashable {
    case topLeft, top1, top2, top3, topRight
    case bottomLeft, bottom1, bottom2, bottomRight

    static let topRow: [PadSlot] = [.top1, .top2, .top3]
    static let bottomRow: [PadSlot] = [.bottom1, .bottom2]
}

/// Where things are on the on-screen pad, in the same 0...1 space as touches:
/// buttons in the corners, top and bottom, level strips at the sides, middle empty.
struct PadLayout: Equatable {
    static let defaultButtons: [PadSlot: PadButton] = [
        .topLeft: .previous, .top1: .back, .top2: .playPause, .top3: .forward, .topRight: .next,
        .bottomLeft: .keepAwake, .bottom1: .screenshotArea, .bottom2: .screenshotFull, .bottomRight: .mute
    ]

    var edgeWidth: Double
    var buttons: [PadSlot: PadButton]
    var edgeHeight: Double { edgeWidth * GestureEngine.aspect }

    init(edgeWidth: Double, buttons: [PadSlot: PadButton] = PadLayout.defaultButtons) {
        self.edgeWidth = edgeWidth
        // Every button exactly once, or a saved layout is not usable.
        let complete = Set(buttons.keys).count == PadSlot.allCases.count
            && Set(buttons.values).count == PadButton.allCases.count
        self.buttons = complete ? buttons : PadLayout.defaultButtons
    }

    func button(in slot: PadSlot) -> PadButton {
        buttons[slot] ?? PadLayout.defaultButtons[slot] ?? .playPause
    }

    mutating func swap(_ first: PadSlot, _ second: PadSlot) {
        let moved = button(in: first)
        buttons[first] = button(in: second)
        buttons[second] = moved
    }

    func slot(x: Double, y: Double) -> PadSlot? {
        guard (0...1).contains(x), (0...1).contains(y) else { return nil }
        let left = x <= edgeWidth
        let right = x >= 1 - edgeWidth
        if y >= 1 - edgeHeight {
            return left ? .topLeft : right ? .topRight : nearest(in: PadSlot.topRow, x: x)
        }
        if y <= edgeHeight {
            return left ? .bottomLeft : right ? .bottomRight : nearest(in: PadSlot.bottomRow, x: x)
        }
        return nil
    }

    private func nearest(in row: [PadSlot], x: Double) -> PadSlot {
        let position = (x - edgeWidth) / (1 - edgeWidth * 2)
        return row[max(0, min(row.count - 1, Int(position * Double(row.count))))]
    }

    func hit(x: Double, y: Double) -> PadHit? {
        if let slot = slot(x: x, y: y) { return .button(button(in: slot)) }
        guard (0...1).contains(x), (0...1).contains(y) else { return nil }
        if x <= edgeWidth { return .edge(.left, positive: y >= 0.5) }
        if x >= 1 - edgeWidth { return .edge(.right, positive: y >= 0.5) }
        return nil
    }
}

/// Adds up skips made shortly after each other: +10, +20, +10 ...
struct SkipCounter {
    static let timeout = 3.0
    private var total = 0
    private var last = 0.0

    init() {}

    mutating func add(_ seconds: Int, time: Double) -> Int {
        if time - last > Self.timeout { total = 0 }
        last = time
        total += seconds
        return total
    }
}

/// Decides who owns the trackpad while the pad is showing: a finger that lands
/// on a button or strip is held by EdgeSlide until it lifts. Everything else,
/// including two-finger scrolling, stays with macOS.
struct FingerGate {
    enum Phase: Equatable { case held, free, empty }

    private var id: Int32?
    private var held = false
    private var multiple = false

    init() {}

    mutating func update(_ touches: [Touch], isTarget: (Touch) -> Bool) -> Phase {
        guard let touch = touches.first else {
            self = FingerGate()
            return .empty
        }
        if touches.count > 1 { multiple = true }
        // A finger left over from a scroll is still part of that scroll.
        if multiple { return .free }
        if id != touch.id {
            id = touch.id
            held = isTarget(touch)
        }
        return held ? .held : .free
    }
}

enum PadGesture: Equatable {
    case press(x: Double, y: Double)
    /// A quick swipe along the top or bottom row.
    case swipe(Edge, forward: Bool)
}

/// Reads presses, taps and swipes from the trackpad itself. macOS does not
/// deliver a click every time at the rim of the trackpad, so clicks are not used.
///
/// A finger that lands on a button can move slowly to choose another one: the
/// button under it when it lifts is pressed. Moving fast along a row is a swipe.
/// A finger that lands on a side strip only presses it with a short tap, since
/// moving there changes the level.
struct PressDetector {
    static let swipeDistance = 0.15
    /// Trackpad widths a second.
    static let swipeSpeed = 0.7

    private var start: Touch?
    private var last: Touch?
    private var startTime = 0.0
    private var onButton = false
    private var row: Edge?
    private var moved = false
    private var used = false
    private var buttonWasDown = false
    /// Positions in the last moments, for the speed at lift-off.
    private var recent: [(x: Double, time: Double)] = []

    init() {}

    mutating func update(_ touch: Touch?, layout: PadLayout, buttonDown: Bool, time: Double) -> PadGesture? {
        guard let touch else {
            defer { self = PressDetector() }
            return lifted(at: time)
        }
        if start?.id != touch.id {
            self = PressDetector()
            start = touch
            startTime = time
            buttonWasDown = buttonDown
            if case .button? = layout.hit(x: touch.x, y: touch.y) { onButton = true }
            if touch.y >= 1 - layout.edgeHeight { row = .top }
            if touch.y <= layout.edgeHeight { row = .bottom }
        }
        last = touch
        recent.append((touch.x, time))
        recent.removeAll { time - $0.time > 0.12 }
        if let start, max(abs(touch.x - start.x), abs(touch.y - start.y)) > 0.03 { moved = true }

        defer { buttonWasDown = buttonDown }
        guard buttonDown, !buttonWasDown else { return nil }
        used = true
        return .press(x: touch.x, y: touch.y)
    }

    private func lifted(at time: Double) -> PadGesture? {
        guard let start, let last, !used else { return nil }
        let press = PadGesture.press(x: last.x, y: last.y)
        let duration = time - startTime
        guard onButton else { return !moved && duration < 0.35 ? press : nil }

        let dx = last.x - start.x
        let dy = last.y - start.y
        var speed = 0.0
        if let first = recent.first, let end = recent.last, end.time > first.time {
            speed = abs(end.x - first.x) / (end.time - first.time)
        }
        let fast = speed >= Self.swipeSpeed || duration < 0.35
        if let row, fast, abs(dx) >= Self.swipeDistance, abs(dx) > abs(dy) * 1.5 {
            return .swipe(row, forward: dx > 0)
        }
        return press
    }
}
