//  InputCaptureView.swift  (iPad)
//
//  Phase 3 input capture. A full-screen UIView that turns Pencil/finger
//  touches inside the active region into packets:
//
//    • Pencil contact           → left button held + CURSOR_MOVE (natural draw)
//    • Pencil hover             → CURSOR_MOVE, no button (via hover recognizer)
//    • Single-finger move       → CURSOR_MOVE, no button (trackpad glide)
//    • Single-finger tap        → left click
//    • Two-finger tap           → right click
//    • Three-finger tap         → middle click
//    • Finger tap WHILE drawing → right click  (the pen+finger combo, §Phase 3)
//    • Two-finger drag          → SCROLL
//
//  Touches in the top/bottom bars are handled by the SwiftUI ButtonStrip
//  overlay (which sits above this view), so we mostly see active-region
//  touches — but we zone-check every touch defensively.
//
//  Tap-vs-move is tracked PER touch (a finger's own displacement), so the
//  Pencil moving during a draw doesn't invalidate a stationary finger tap.

import UIKit

final class InputCaptureView: UIView {
    var layout: TabletLayout = TabletLayout(activeRegion: .zero, topBar: .zero, bottomBar: .zero)

    var onCursorMove: ((_ x: Float, _ y: Float, _ pressure: Float, _ tilt: Float) -> Void)?
    var onButton: ((_ button: MouseButton, _ isDown: Bool) -> Void)?
    var onScroll: ((_ dx: Float, _ dy: Float) -> Void)?

    // Tuning
    private let tapMaxMovement: CGFloat = 12         // points a "tap" may drift
    private let tapMaxDuration: TimeInterval = 0.35
    private let cursorThrottle: TimeInterval = 1.0 / 120.0   // cap at ProMotion 120 Hz

    // Per-touch bookkeeping
    private var pencilTouch: UITouch?
    private var fingerTouches: [UITouch] = []
    private var fingerStart: [UITouch: (point: CGPoint, time: Date)] = [:]

    // Session state (first-down → all-up)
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
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) not used") }

    // MARK: - Touches

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        if fingerTouches.isEmpty && pencilTouch == nil { beginSession() }

        for touch in touches {
            guard layout.zone(for: touch.location(in: self)) == .active else { continue }
            if touch.type == .pencil {
                pencilTouch = touch
                pencilActiveThisSession = true
                sendCursor(for: touch)
                onButton?(.left, true)          // pen down = left held (draw)
            } else {
                fingerTouches.append(touch)
                fingerStart[touch] = (touch.location(in: self), Date())
                maxConcurrentFingers = max(maxConcurrentFingers, fingerTouches.count)
                if fingerTouches.count == 2 { lastTwoFingerCentroid = centroid(of: fingerTouches) }
            }
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        if let pencil = pencilTouch, touches.contains(pencil) {
            sendCursor(for: pencil)              // drag/draw
        }

        guard !fingerTouches.isEmpty else { return }

        if fingerTouches.count >= 2 {
            // Two-finger drag → scroll.
            let current = centroid(of: fingerTouches)
            if let last = lastTwoFingerCentroid {
                let dx = current.x - last.x
                let dy = current.y - last.y
                if abs(dx) + abs(dy) > 0.1 {
                    didScroll = true
                    onScroll?(Float(dx), Float(dy))
                }
            }
            lastTwoFingerCentroid = current
        } else if pencilTouch == nil, let finger = fingerTouches.first, touches.contains(finger) {
            // Single-finger glide → cursor move, no button.
            sendCursor(for: finger)
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        // Pencil up → release the draw button.
        if let pencil = pencilTouch, touches.contains(pencil) {
            onButton?(.left, false)
            pencilTouch = nil
        }

        for touch in touches where touch.type != .pencil {
            let wasTap = isFingerTap(touch)
            fingerTouches.removeAll { $0 == touch }
            fingerStart[touch] = nil
            // A quick, stationary finger tap while the Pencil is drawing is
            // the pen+finger right-click combo. Fire it immediately.
            if wasTap, pencilActiveThisSession {
                clickThenRelease(.right)
            }
        }

        if fingerTouches.count < 2 { lastTwoFingerCentroid = nil }
        if fingerTouches.isEmpty && pencilTouch == nil { endSession() }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        if let pencil = pencilTouch, touches.contains(pencil) {
            onButton?(.left, false)
            pencilTouch = nil
        }
        for touch in touches where touch.type != .pencil {
            fingerTouches.removeAll { $0 == touch }
            fingerStart[touch] = nil
        }
        if fingerTouches.isEmpty && pencilTouch == nil { endSession() }
    }

    // MARK: - Hover (Pencil near surface, not touching)

    @objc private func handleHover(_ recognizer: UIHoverGestureRecognizer) {
        guard pencilTouch == nil else { return }        // contact wins
        guard let n = layout.normalize(recognizer.location(in: self)) else { return }
        throttledCursor(x: Float(n.x), y: Float(n.y), pressure: 0, tilt: 0)
    }

    // MARK: - Session helpers

    private func beginSession() {
        sessionStart = Date()
        maxConcurrentFingers = 0
        pencilActiveThisSession = false
        didScroll = false
    }

    private func endSession() {
        // Finger-only tap → click by how many fingers were down at once.
        // (Pen+finger taps were already handled per-finger above.)
        guard !pencilActiveThisSession, !didScroll, maxConcurrentFingers > 0,
              Date().timeIntervalSince(sessionStart) < tapMaxDuration else { return }
        switch maxConcurrentFingers {
        case 1: clickThenRelease(.left)
        case 2: clickThenRelease(.right)
        default: clickThenRelease(.middle)
        }
    }

    /// Was this individual finger a quick, stationary tap (its own motion)?
    private func isFingerTap(_ touch: UITouch) -> Bool {
        guard let start = fingerStart[touch] else { return false }
        let now = touch.location(in: self)
        let drift = hypot(now.x - start.point.x, now.y - start.point.y)
        return drift <= tapMaxMovement && Date().timeIntervalSince(start.time) < tapMaxDuration
    }

    // MARK: - Emitters

    private func sendCursor(for touch: UITouch) {
        guard let n = layout.normalize(touch.location(in: self)) else { return }
        let pressure = touch.maximumPossibleForce > 0
            ? Float(touch.force / touch.maximumPossibleForce) : 0
        // altitudeAngle: π/2 = perpendicular (no tilt), smaller = more tilted.
        let tilt: Float = touch.type == .pencil
            ? Float((.pi / 2 - touch.altitudeAngle) / (.pi / 2)) : 0
        throttledCursor(x: Float(n.x), y: Float(n.y), pressure: pressure, tilt: tilt)
    }

    private func throttledCursor(x: Float, y: Float, pressure: Float, tilt: Float) {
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
