//  LayoutEngine.swift  (iPad)
//
//  Computes the letterboxed active region and the top/bottom button bars
//  (Phase 5b). When we map the Mac screen into the iPad preserving aspect
//  ratio, the Mac (wider, e.g. 16:10) fills the iPad's full width but not
//  its full height (iPad ~1.43:1), leaving strips top and bottom. Those
//  strips are exactly where the shortcut buttons live.
//
//  Recomputed whenever APP_CHANGED reports a (possibly new) Mac screen size
//  or the iPad's own bounds change (rotation, Stage Manager resize).

import CoreGraphics

public struct TabletLayout: Equatable {
    /// The region whose touches become CURSOR_MOVE/pencil input.
    public let activeRegion: CGRect
    /// Local-only button strips (touches here become SHORTCUT_TRIGGER).
    public let topBar: CGRect
    public let bottomBar: CGRect

    /// Map a point in iPad view coordinates to normalized [0,1] within the
    /// active region. Returns nil if the point is outside the active region.
    public func normalize(_ point: CGPoint) -> CGPoint? {
        guard activeRegion.contains(point), activeRegion.width > 0, activeRegion.height > 0
        else { return nil }
        return CGPoint(x: (point.x - activeRegion.minX) / activeRegion.width,
                       y: (point.y - activeRegion.minY) / activeRegion.height)
    }

    public func zone(for point: CGPoint) -> Zone {
        if activeRegion.contains(point) { return .active }
        if topBar.contains(point) { return .topBar }
        if bottomBar.contains(point) { return .bottomBar }
        return .outside
    }

    public enum Zone { case active, topBar, bottomBar, outside }
}

public enum LayoutEngine {
    /// - Parameters:
    ///   - ipadSize: the iPad drawing bounds in points (landscape).
    ///   - macWidth/macHeight: Mac screen size from APP_CHANGED.
    public static func compute(ipadSize: CGSize, macWidth: CGFloat, macHeight: CGFloat) -> TabletLayout {
        let ipadW = ipadSize.width
        let ipadH = ipadSize.height

        // Guard against zero/garbage so we never divide by zero on first frame.
        guard ipadW > 0, ipadH > 0, macWidth > 0, macHeight > 0 else {
            let full = CGRect(origin: .zero, size: ipadSize)
            return TabletLayout(activeRegion: full, topBar: .zero, bottomBar: .zero)
        }

        let macRatio = macWidth / macHeight
        // Active region is full width, height derived from the Mac aspect ratio.
        var activeHeight = ipadW / macRatio

        if activeHeight <= ipadH {
            // Normal case: Mac is wider than the iPad → letterbox top/bottom.
            let barHeight = (ipadH - activeHeight) / 2
            let active = CGRect(x: 0, y: barHeight, width: ipadW, height: activeHeight)
            let top = CGRect(x: 0, y: 0, width: ipadW, height: barHeight)
            let bottom = CGRect(x: 0, y: ipadH - barHeight, width: ipadW, height: barHeight)
            return TabletLayout(activeRegion: active, topBar: top, bottomBar: bottom)
        } else {
            // Mac is *taller* in ratio than the iPad (e.g. portrait external
            // display): pillarbox instead — full height, narrower width, and
            // no top/bottom bars. Buttons simply aren't shown in this case.
            activeHeight = ipadH
            let activeWidth = ipadH * macRatio
            let x = (ipadW - activeWidth) / 2
            let active = CGRect(x: x, y: 0, width: activeWidth, height: activeHeight)
            return TabletLayout(activeRegion: active, topBar: .zero, bottomBar: .zero)
        }
    }
}
