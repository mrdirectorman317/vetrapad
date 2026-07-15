//  InputCaptureView.swift  (iPad)
//
//  Phase 3 input capture + the "feel" polish. A full-screen UIView that turns
//  Pencil/finger touches inside the active region into packets, with:
//
//    • Coalesced-touch sampling  — pulls every intermediate Pencil sample the
//      display captured between frames (up to ~240 Hz) so fast strokes keep
//      full fidelity instead of drawing straight segments between vsyncs.
//    • 1€ smoothing              — jitter-free when placing a point, crisp and
//      low-latency when moving fast (see SignalFilters.swift). Reset at each
//      pen-down so a new stroke doesn't glide out of the last one.
//    • Pressure curve            — normalized force reshaped + lightly smoothed.
//    • Palm rejection            — while the Pencil is touching OR hovering,
//      large / near-Pencil finger contacts are treated as palm and dropped,
//      including retroactively when the palm lands a moment before the tip.
//
//  Predicted touches are deliberately NOT used: they cut perceived latency for
//  *local* ink but would make a *remote* cursor overshoot then snap back.
//
//  Gestures:
//    Pencil contact + move  → draw (left held)      One finger tap  → left
//    Pencil hover           → move, no button       Two-finger tap  → right
//    One finger move        → move (glide)          Three-finger tap→ middle
//    Finger tap while drawing → right (pen+finger)  Two-finger drag → scroll
//    Pencil double-tap      → GESTURE(doubleTap)    Pencil squeeze  → GESTURE(squeeze)

import UIKit

enum PadGesture: UInt8 {
    case doubleTap = 1      // Pencil 2 double-tap (M1 iPad Pro supports this)
    case squeeze   = 2      // Pencil Pro squeeze
}

final class InputCaptureView: UIView, UIPencilInteractionDelegate {
    var layout: TabletLayout = TabletLayout(activeRegion: .zero, topBar: .zero, bottomBar: .zero)

    var onCursorMove: ((_ x: Float, _ y: Float, _ pressure: Float, _ tilt: Float) -> Void)?
    var onButton: ((_ button: MouseButton, _ isDown: Bool) -> Void)?
    var onScroll: ((_ dx: Float, _ dy: Float) -> Void)?
    var onGesture: ((_ id: UInt8) -> Void)?

    var tuning: InkTuning = .default {
        didSet { smoother = PencilSmoother(tuning: tuning) }
    }

    // Tuning
    private let tapMaxMovement: CGFloat = 12
    private let tapMaxDuration: TimeInterval = 0.35
    private let cursorThrottle: TimeInterval = 1.0 / 120.0   // hover/finger cap
    private let palmMajorRadius: CGFloat = 30                // points; palms are wide
    private let palmProximity: CGFloat = 64                  // points from the tip

    // Smoothing
    private var smoother = PencilSmoother(tuning: .default)

    // Per-touch bookkeeping
    private var pencilTouch: UITouch?
    private var fingerTouches: [UITouch] = []
    private var fingerStart: [UITouch: (point: CGPoint, time: Date)] = [:]
    private var rejected: Set<UITouch> = []      // palm / suppressed contacts
    private var pencilHovering = false
    private var lastPencilLocation: CGPoint?

    // Session state
    private var sessionStart = Date()
    private var maxConcurrentFingers = 0
    private var pencilActiveThisSession = false
    private var didScroll = false
    private var lastCursorSend = Date.distantPast
    private var lastTwoFingerCentroid: CGPoint?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isMultipleTouchEnabled = true
        backgroundColor = .clear
        addGestureRecognizer(UIHoverGestureRecognizer(target: self, action: #selector(handleHover(_:))))
        let pencil = UIPencilInteraction()
        pencil.delegate = self
        addInteraction(pencil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) not used") }

    // MARK: - Touches

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        // A rejected palm never enters fingerTouches, so it can't block the
        // start of a real pointing session here.
        if fingerTouches.isEmpty && pencilTouch == nil { beginSession() }

        for touch in touches {
            guard layout.zone(for: touch.location(in: self)) == .active else { continue }

            if touch.type == .pencil {
                pencilTouch = touch
                pencilActiveThisSession = true
                lastPencilLocation = touch.location(in: self)
                smoother.reset()                       // new stroke → fresh filter
                // Retroactive palm rejection: a palm often lands just before
                // the tip. Drop any wide finger contacts already down.
                sweepPalmsNowThatPencilIsDown()
                sendPencil(touch, event: event)
                onButton?(.left, true)                 // pen down = left held
            } else {
                if isLikelyPalm(touch) { rejected.insert(touch); continue }
                fingerTouches.append(touch)
                fingerStart[touch] = (touch.location(in: self), Date())
                maxConcurrentFingers = max(maxConcurrentFingers, fingerTouches.count)
                if fingerTouches.count == 2 { lastTwoFingerCentroid = centroid(of: fingerTouches) }
            }
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        if let pencil = pencilTouch, touches.contains(pencil) {
            lastPencilLocation = pencil.location(in: self)
            sendPencil(pencil, event: event)           // coalesced + smoothed draw
        }

        let liveFingers = fingerTouches.filter { !rejected.contains($0) }
        guard !liveFingers.isEmpty else { return }

        if liveFingers.count >= 2 {
            let current = centroid(of: liveFingers)
            if let last = lastTwoFingerCentroid {
                let dx = current.x - last.x
                let dy = current.y - last.y
                if abs(dx) + abs(dy) > 0.1 {
                    didScroll = true
                    onScroll?(Float(dx), Float(dy))
                }
            }
            lastTwoFingerCentroid = current
        } else if pencilTouch == nil, let finger = liveFingers.first, touches.contains(finger) {
            sendFinger(finger)                         // single-finger glide
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        if let pencil = pencilTouch, touches.contains(pencil) {
            onButton?(.left, false)
            pencilTouch = nil
        }

        for touch in touches where touch.type != .pencil {
            let wasRejected = rejected.remove(touch) != nil
            let wasTap = isFingerTap(touch)
            fingerTouches.removeAll { $0 == touch }
            fingerStart[touch] = nil
            // Quick stationary finger tap while drawing = pen+finger right-click.
            if !wasRejected, wasTap, pencilActiveThisSession {
                clickThenRelease(.right)
            }
        }

        if liveFingerCount() < 2 { lastTwoFingerCentroid = nil }
        if fingerTouches.isEmpty && pencilTouch == nil { endSession() }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        if let pencil = pencilTouch, touches.contains(pencil) {
            onButton?(.left, false)
            pencilTouch = nil
        }
        for touch in touches where touch.type != .pencil {
            rejected.remove(touch)
            fingerTouches.removeAll { $0 == touch }
            fingerStart[touch] = nil
        }
        if fingerTouches.isEmpty && pencilTouch == nil { endSession() }
    }

    // MARK: - Hover (Pencil near surface, not touching)

    @objc private func handleHover(_ recognizer: UIHoverGestureRecognizer) {
        switch recognizer.state {
        case .began:
            pencilHovering = true
            smoother.reset()
        case .ended, .cancelled, .failed:
            pencilHovering = false
        default:
            break
        }
        guard pencilTouch == nil else { return }       // contact wins over hover
        guard recognizer.state == .began || recognizer.state == .changed else { return }
        guard let n = layout.normalize(recognizer.location(in: self)) else { return }
        lastPencilLocation = recognizer.location(in: self)
        let (sx, sy, _) = smoother.smooth(x: Double(n.x), y: Double(n.y),
                                          force: 0, timestamp: ProcessInfo.processInfo.systemUptime)
        emitThrottled(x: Float(sx), y: Float(sy), pressure: 0, tilt: 0)
    }

    // MARK: - UIPencilInteractionDelegate

    // Classic double-tap (Pencil 2 / iPad Pro M1). Deprecated on 17.5+ but
    // still delivered, so it covers the widest range of hardware.
    func pencilInteractionDidTap(_ interaction: UIPencilInteraction) {
        onGesture?(PadGesture.doubleTap.rawValue)
    }

    // Pencil Pro squeeze. The delegate can fire several times across a single
    // squeeze; debounce so we emit one gesture per physical squeeze without
    // depending on the exact phase-enum case names.
    private var lastSqueeze = Date.distantPast
    @available(iOS 17.5, *)
    func pencilInteraction(_ interaction: UIPencilInteraction,
                           didReceiveSqueeze squeeze: UIPencilInteraction.Squeeze) {
        let now = Date()
        guard now.timeIntervalSince(lastSqueeze) > 0.4 else { return }
        lastSqueeze = now
        onGesture?(PadGesture.squeeze.rawValue)
    }

    // MARK: - Palm rejection

    private func isLikelyPalm(_ touch: UITouch) -> Bool {
        // Only suppress fingers when the Pencil is engaged (touching/hovering).
        guard pencilTouch != nil || pencilHovering else { return false }
        if touch.majorRadius > palmMajorRadius { return true }
        if let tip = lastPencilLocation {
            let p = touch.location(in: self)
            let d = hypot(p.x - tip.x, p.y - tip.y)
            if d < palmProximity && touch.majorRadius > palmMajorRadius * 0.5 { return true }
        }
        return false
    }

    private func sweepPalmsNowThatPencilIsDown() {
        for finger in fingerTouches where finger.majorRadius > palmMajorRadius {
            rejected.insert(finger)
            fingerStart[finger] = nil
        }
        fingerTouches.removeAll { rejected.contains($0) }
        if liveFingerCount() < 2 { lastTwoFingerCentroid = nil }
    }

    private func liveFingerCount() -> Int {
        fingerTouches.filter { !rejected.contains($0) }.count
    }

    // MARK: - Session helpers

    private func beginSession() {
        sessionStart = Date()
        maxConcurrentFingers = 0
        pencilActiveThisSession = false
        didScroll = false
        // Fresh filter state so a finger glide never eases out of wherever the
        // previous stroke's smoothing left off. (Pen-down resets again itself.)
        smoother.reset()
    }

    private func endSession() {
        guard !pencilActiveThisSession, !didScroll, maxConcurrentFingers > 0,
              Date().timeIntervalSince(sessionStart) < tapMaxDuration else { return }
        switch maxConcurrentFingers {
        case 1: clickThenRelease(.left)
        case 2: clickThenRelease(.right)
        default: clickThenRelease(.middle)
        }
    }

    private func isFingerTap(_ touch: UITouch) -> Bool {
        guard let start = fingerStart[touch] else { return false }
        let now = touch.location(in: self)
        let drift = hypot(now.x - start.point.x, now.y - start.point.y)
        return drift <= tapMaxMovement && Date().timeIntervalSince(start.time) < tapMaxDuration
    }

    // MARK: - Emitters

    /// Send every coalesced sample for this Pencil move, each smoothed with its
    /// own timestamp. No throttle: coalesced samples are the real motion and
    /// the payload is tiny over USB.
    private func sendPencil(_ touch: UITouch, event: UIEvent?) {
        let samples = event?.coalescedTouches(for: touch) ?? [touch]
        for sample in samples {
            guard let n = layout.normalize(sample.location(in: self)) else { continue }
            let rawForce = sample.maximumPossibleForce > 0
                ? Double(sample.force / sample.maximumPossibleForce) : 0
            let (sx, sy, sp) = smoother.smooth(x: Double(n.x), y: Double(n.y),
                                               force: rawForce, timestamp: sample.timestamp)
            // altitudeAngle: π/2 = perpendicular (no tilt), smaller = more tilt.
            let tilt = Float((.pi / 2 - sample.altitudeAngle) / (.pi / 2))
            onCursorMove?(Float(sx), Float(sy), Float(sp), tilt)
        }
    }

    private func sendFinger(_ touch: UITouch) {
        guard let n = layout.normalize(touch.location(in: self)) else { return }
        let (sx, sy, _) = smoother.smooth(x: Double(n.x), y: Double(n.y),
                                          force: 0, timestamp: touch.timestamp)
        emitThrottled(x: Float(sx), y: Float(sy), pressure: 0, tilt: 0)
    }

    private func emitThrottled(x: Float, y: Float, pressure: Float, tilt: Float) {
        let now = Date()
        guard now.timeIntervalSince(lastCursorSend) >= cursorThrottle else { return }
        lastCursorSend = now
        onCursorMove?(x, y, pressure, tilt)
    }

    private func clickThenRelease(_ button: MouseButton) {
        onButton?(button, true)
        onButton?(button, false)
    }

    private func centroid(of touches: [UITouch]) -> CGPoint {
        guard !touches.isEmpty else { return .zero }
        var sum = CGPoint.zero
        for t in touches {
            let p = t.location(in: self)
            sum.x += p.x; sum.y += p.y
        }
        return CGPoint(x: sum.x / CGFloat(touches.count), y: sum.y / CGFloat(touches.count))
    }
}
