// Checks the rules in Engine.swift. No trackpad or screen needed.
// Run with:  bash test.sh

import Foundation

var failures = 0

func check(_ name: String, _ passed: Bool) {
    print(passed ? "PASS  \(name)" : "FAIL  \(name)")
    if !passed { failures += 1 }
}

typealias Point = (x: Double, y: Double)

func touch(_ x: Double, _ y: Double, id: Int32 = 1) -> Touch { Touch(id: id, x: x, y: y) }

// MARK: - Slides (GestureEngine)

func slide(_ points: [Point], keyDown: Bool = true, sidesOnly: Bool = false) -> [GestureEvent] {
    var engine = GestureEngine()
    engine.sidesOnly = sidesOnly
    var events: [GestureEvent] = []
    for point in points {
        events += engine.process([touch(point.x, point.y)], modifierDown: keyDown)
    }
    return events + engine.process([], modifierDown: keyDown)
}

let up = slide([(0.95, 0.3), (0.95, 0.4), (0.95, 0.6)])
check("sliding up the right edge starts, moves and ends", up.count == 3 && up.first == .began(.right) && up.last == .ended(.right))
if case .moved(_, let distance) = up[1] {
    check("up is a positive distance", abs(distance - 0.2) < 0.0001)
} else {
    check("up is a positive distance", false)
}
check("left edge works downwards", slide([(0.05, 0.8), (0.05, 0.6)]).first == .began(.left))
check("nothing happens without the key", slide([(0.95, 0.3), (0.95, 0.6)], keyDown: false).isEmpty)
check("a slide cannot start in the middle", slide([(0.5, 0.5), (0.95, 0.5), (0.95, 0.9)]).isEmpty)
check("moving away from the edge is not a slide", slide([(0.95, 0.5), (0.7, 0.5), (0.7, 0.9)]).isEmpty)
check("in a corner the direction decides", slide([(0.95, 0.95), (0.95, 0.8)]).first == .began(.right)
    && slide([(0.95, 0.95), (0.8, 0.95)]).first == .began(.top))
check("small drift keeps the slide going", slide([(0.95, 0.3), (0.95, 0.4), (0.8, 0.6)]).count == 3)
let wander = slide([(0.5, 0.95), (0.6, 0.95), (0.65, 0.8), (0.7, 0.1), (0.8, 0.1)])
check("wandering off ends the slide", wander.count == 3 && wander.last == .ended(.top))
check("with the pad open only the sides slide", slide([(0.5, 0.95), (0.7, 0.95)], sidesOnly: true).isEmpty
    && slide([(0.95, 0.7), (0.95, 0.5)], sidesOnly: true).first == .began(.right))

var interrupted = GestureEngine()
_ = interrupted.process([touch(0.95, 0.3)], modifierDown: true)
_ = interrupted.process([touch(0.95, 0.5)], modifierDown: true)
check("a second finger ends the slide",
      interrupted.process([touch(0.95, 0.5), touch(0.5, 0.5, id: 2)], modifierDown: true) == [.ended(.right)])

// MARK: - Layout (PadLayout)

let layout = PadLayout(edgeWidth: 0.12)
check("corner buttons reach the very rim", layout.hit(x: 0, y: 1) == .button(.previous)
    && layout.hit(x: 1, y: 1) == .button(.next)
    && layout.hit(x: 0, y: 0) == .button(.keepAwake)
    && layout.hit(x: 1, y: 0) == .button(.mute))
check("top row is in order", [0.2, 0.5, 0.8].map { layout.hit(x: $0, y: 0.9) }
    == [.button(.back), .button(.playPause), .button(.forward)])
check("bottom row is in order", [0.3, 0.7].map { layout.hit(x: $0, y: 0.1) }
    == [.button(.screenshotArea), .button(.screenshotFull)])
check("sides have an up and a down half", layout.hit(x: 0.95, y: 0.7) == .edge(.right, positive: true)
    && layout.hit(x: 0.05, y: 0.3) == .edge(.left, positive: false))
check("the middle is empty", layout.hit(x: 0.5, y: 0.5) == nil)

var swapped = layout
swapped.swap(.top1, .bottomRight)
check("swapping moves both buttons", swapped.hit(x: 0.2, y: 0.9) == .button(.mute)
    && swapped.hit(x: 0.95, y: 0.05) == .button(.back))
check("swapping never loses a button", Set(swapped.buttons.values).count == PadButton.allCases.count)
check("a broken saved layout falls back to the default",
      PadLayout(edgeWidth: 0.12, buttons: [.top1: .mute]).buttons == PadLayout.defaultButtons)

// MARK: - Who owns the finger (FingerGate)

func gate(_ frames: [[Touch]]) -> [FingerGate.Phase] {
    var gate = FingerGate()
    return frames.map { gate.update($0) { layout.hit(x: $0.x, y: $0.y) != nil } }
}

check("a finger that lands on a button is held until it lifts",
      gate([[touch(0.95, 0.5)], [touch(0.5, 0.5)], []]) == [.held, .held, .empty])
check("a finger from the middle stays free", gate([[touch(0.5, 0.5)], [touch(0.95, 0.5)]]) == [.free, .free])
check("two-finger scrolling stays free",
      gate([[touch(0.95, 0.5), touch(0.6, 0.5, id: 2)], [touch(0.95, 0.5)], []]) == [.free, .free, .empty])

// MARK: - Presses and swipes (PressDetector)

/// Moves one finger in a straight line at 100 frames a second, rests, then lifts.
func gestures(from: Point, to: Point, seconds: Double, rest: Double = 0) -> [PadGesture] {
    var detector = PressDetector()
    var found: [PadGesture] = []
    let moving = max(1, Int((seconds * 100).rounded()))
    let resting = Int((rest * 100).rounded())
    for frame in 0...(moving + resting) {
        let part = min(1, Double(frame) / Double(moving))
        let finger = touch(from.x + (to.x - from.x) * part, from.y + (to.y - from.y) * part)
        if let gesture = detector.update(finger, layout: layout, buttonDown: false, time: Double(frame) / 100) {
            found.append(gesture)
        }
    }
    let end = Double(moving + resting + 1) / 100
    if let gesture = detector.update(nil, layout: layout, buttonDown: false, time: end) { found.append(gesture) }
    return found
}

/// What a single press hit, or nil when it was not exactly one press.
func pressed(_ found: [PadGesture]) -> PadHit? {
    guard found.count == 1, case .press(let x, let y) = found[0] else { return nil }
    return layout.hit(x: x, y: y)
}

check("fast swipe right skips forward", gestures(from: (0.3, 0.93), to: (0.7, 0.93), seconds: 0.25) == [.swipe(.top, forward: true)])
check("fast swipe left skips back", gestures(from: (0.7, 0.93), to: (0.3, 0.93), seconds: 0.25) == [.swipe(.top, forward: false)])
check("a slow move presses where it lifts", pressed(gestures(from: (0.2, 0.93), to: (0.5, 0.93), seconds: 1.2)) == .button(.playPause))
check("stopping before lifting is a press", pressed(gestures(from: (0.2, 0.93), to: (0.8, 0.93), seconds: 0.4, rest: 0.4)) == .button(.forward))
check("lifting in the middle does nothing", pressed(gestures(from: (0.5, 0.93), to: (0.5, 0.5), seconds: 1)) == nil)
check("a tap presses", pressed(gestures(from: (0.95, 0.95), to: (0.95, 0.95), seconds: 0.1)) == .button(.next))
check("changing the volume never presses a button", gestures(from: (0.95, 0.5), to: (0.95, 0.95), seconds: 0.3).isEmpty)

var physical = PressDetector()
let clicks = [(false, 0.0), (true, 0.1), (true, 0.2), (false, 0.3)].compactMap {
    physical.update(touch(0.95, 0.95), layout: layout, buttonDown: $0.0, time: $0.1)
}
check("a physical press counts once", clicks.count == 1
    && physical.update(nil, layout: layout, buttonDown: false, time: 0.4) == nil)

// MARK: - Running total (SkipCounter)

var skips = SkipCounter()
check("skips add up and cancel out", [(10, 10.0), (10, 11.0), (10, 12.0), (-10, 13.0)].map { skips.add($0.0, time: $0.1) } == [10, 20, 30, 20])
check("the total starts again after a pause", skips.add(-10, time: 20) == -10)

print(failures == 0 ? "\nAll checks passed." : "\n\(failures) failed.")
exit(failures == 0 ? 0 : 1)
