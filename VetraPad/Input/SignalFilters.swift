//  SignalFilters.swift  (iPad)
//
//  The "feel" layer. Raw Pencil samples are jittery and arrive at an uneven
//  rate; pushed straight to a remote cursor they look nervous. This file
//  cleans the stream the way a good drawing app does:
//
//    • OneEuroFilter — speed-adaptive low-pass on position. At slow speeds it
//      smooths hard (kills the shake when you're placing a point); at high
//      speeds it barely filters (so fast strokes stay crisp and low-latency).
//      This is the standard Casiez/Roussel/Vogel "1€ filter".
//    • PressureCurve — normalizes + reshapes Pencil force into a response
//      curve, with a light low-pass so pressure doesn't stair-step.
//
//  All tuning lives in InkTuning so it's one place to adjust the feel.

import Foundation
import CoreGraphics

struct InkTuning {
    // Position smoothing (1€ filter).
    var minCutoff: Double = 1.1     // lower = smoother when still (more jitter removed)
    var beta: Double = 0.02         // higher = less lag when moving fast
    var derivativeCutoff: Double = 1.0

    // Pressure response.
    var pressureGamma: Double = 1.0     // <1 easier to reach full; >1 firmer
    var pressureFloor: Double = 0.0     // force below this reads as 0
    var pressureCeiling: Double = 1.0   // force at/above this reads as full
    var pressureSmoothing: Double = 0.35 // 0 = raw, 1 = heavily smoothed

    static let `default` = InkTuning()
}

// MARK: - 1€ filter

private final class LowPass {
    private(set) var value: Double = 0
    private var initialized = false

    func filter(_ x: Double, alpha: Double) -> Double {
        if !initialized {
            initialized = true
            value = x
        } else {
            value = alpha * x + (1 - alpha) * value
        }
        return value
    }

    func reset() { initialized = false; value = 0 }
    var hasValue: Bool { initialized }
}

final class OneEuroFilter {
    var minCutoff: Double
    var beta: Double
    var dCutoff: Double

    private let xFilter = LowPass()
    private let dxFilter = LowPass()
    private var lastTime: TimeInterval?

    init(minCutoff: Double, beta: Double, dCutoff: Double) {
        self.minCutoff = minCutoff
        self.beta = beta
        self.dCutoff = dCutoff
    }

    private func alpha(cutoff: Double, dt: Double) -> Double {
        let tau = 1.0 / (2.0 * .pi * cutoff)
        return 1.0 / (1.0 + tau / dt)
    }

    func filter(_ x: Double, timestamp: TimeInterval) -> Double {
        defer { lastTime = timestamp }
        guard let last = lastTime else {
            return xFilter.filter(x, alpha: 1.0)   // first sample passes through
        }
        let dt = max(timestamp - last, 1.0 / 1000.0)     // guard tiny/zero dt
        let prev = xFilter.hasValue ? xFilter.value : x
        let dx = (x - prev) / dt
        let edx = dxFilter.filter(dx, alpha: alpha(cutoff: dCutoff, dt: dt))
        let cutoff = minCutoff + beta * abs(edx)          // speed-adaptive cutoff
        return xFilter.filter(x, alpha: alpha(cutoff: cutoff, dt: dt))
    }

    func reset() {
        xFilter.reset()
        dxFilter.reset()
        lastTime = nil
    }
}

// MARK: - Pressure

final class PressureCurve {
    var tuning: InkTuning
    private let smoother = LowPass()

    init(tuning: InkTuning) { self.tuning = tuning }

    /// Map raw normalized force [0,1] through floor/ceiling remap → gamma →
    /// light low-pass. Returns [0,1].
    func process(_ rawForce: Double) -> Double {
        let span = max(tuning.pressureCeiling - tuning.pressureFloor, 0.0001)
        let remapped = ((rawForce - tuning.pressureFloor) / span).clamped(to: 0...1)
        let curved = pow(remapped, tuning.pressureGamma)
        // pressureSmoothing 0→alpha 1 (raw), 1→alpha ~0.1 (smooth)
        let alpha = 1.0 - (tuning.pressureSmoothing * 0.9)
        return smoother.filter(curved, alpha: alpha).clamped(to: 0...1)
    }

    func reset() { smoother.reset() }
}

// MARK: - Combined pen smoother

/// Smooths one continuous stroke. Reset it at pen-down so a new stroke doesn't
/// glide out of where the last one ended.
final class PencilSmoother {
    private let xFilter: OneEuroFilter
    private let yFilter: OneEuroFilter
    private let pressure: PressureCurve

    init(tuning: InkTuning = .default) {
        xFilter = OneEuroFilter(minCutoff: tuning.minCutoff, beta: tuning.beta, dCutoff: tuning.derivativeCutoff)
        yFilter = OneEuroFilter(minCutoff: tuning.minCutoff, beta: tuning.beta, dCutoff: tuning.derivativeCutoff)
        pressure = PressureCurve(tuning: tuning)
    }

    func smooth(x: Double, y: Double, force: Double, timestamp: TimeInterval)
        -> (x: Double, y: Double, pressure: Double) {
        (xFilter.filter(x, timestamp: timestamp),
         yFilter.filter(y, timestamp: timestamp),
         pressure.process(force))
    }

    func reset() {
        xFilter.reset()
        yFilter.reset()
        pressure.reset()
    }
}

extension Comparable {
    func clamped(to range: ClosedRange<Self>) -> Self {
        min(max(self, range.lowerBound), range.upperBound)
    }
}
