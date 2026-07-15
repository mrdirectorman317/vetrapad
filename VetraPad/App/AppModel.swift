//  AppModel.swift  (iPad)
//
//  iPad-side conductor. Owns the PadServer (listener), the current layout,
//  and the profile set the Mac has synced. Capture callbacks funnel through
//  here into packets; inbound APP_CHANGED / PROFILE_SYNC packets update the
//  UI (button strips + letterbox).

import SwiftUI
import Combine

@MainActor
final class AppModel: ObservableObject {
    @Published private(set) var connected = false
    @Published private(set) var statusText = "Waiting for Mac…"
    @Published private(set) var layout = TabletLayout(activeRegion: .zero, topBar: .zero, bottomBar: .zero)
    @Published private(set) var profiles = ProfileSet()
    @Published private(set) var currentBundleId: String?

    /// The strips currently shown, derived from the active app's profile.
    var currentProfile: AppProfile { profiles.profile(for: currentBundleId) }

    private let server = PadServer()
    private var ipadSize: CGSize = .zero
    // Default assumption until the Mac reports its real size (16:10 laptop).
    private var macSize = CGSize(width: 1440, height: 900)

    // MARK: Lifecycle

    func start() {
        server.onStateChange = { [weak self] state in
            Task { @MainActor in self?.handleState(state) }
        }
        server.onPacket = { [weak self] packet in
            Task { @MainActor in self?.handleInbound(packet) }
        }
        server.start()
    }

    func stop() { server.stop() }

    /// Called when the app returns to the foreground: iOS may have killed the
    /// listener while we were suspended. Restart only if it's actually down —
    /// never yank a live connection out from under the user.
    func ensureRunning() {
        switch server.state {
        case .idle, .failed: server.start()
        case .listening, .connected: break
        }
    }

    // MARK: Layout inputs

    func updateIpadSize(_ size: CGSize) {
        guard size != ipadSize else { return }
        ipadSize = size
        recomputeLayout()
    }

    private func recomputeLayout() {
        layout = LayoutEngine.compute(ipadSize: ipadSize,
                                      macWidth: macSize.width,
                                      macHeight: macSize.height)
    }

    // MARK: Outbound (called by capture view + button strips)

    func sendCursor(x: Float, y: Float, pressure: Float, tilt: Float) {
        server.send(.cursorMove(x: x, y: y, pressure: pressure, tilt: tilt))
    }
    func sendButton(_ button: MouseButton, isDown: Bool) {
        server.send(isDown ? .buttonDown(button) : .buttonUp(button))
    }
    func sendScroll(dx: Float, dy: Float) {
        server.send(.scroll(dx: dx, dy: dy))
    }
    func triggerShortcut(id: UInt16) {
        server.send(.shortcutTrigger(buttonId: id))
    }
    func sendGesture(id: UInt8) {
        server.send(.gesture(id: id))
    }

    // MARK: Inbound

    private func handleState(_ state: PadServer.State) {
        switch state {
        case .idle:       connected = false; statusText = "Starting…"
        case .listening:  connected = false; statusText = "Connect the USB\u{2011}C cable and open VetraProcesses on your Mac."
        case .connected:  connected = true;  statusText = "Connected"
        case let .failed(reason): connected = false; statusText = "Something went wrong: \(reason)"
        }
    }

    private func handleInbound(_ packet: Packet) {
        switch packet {
        case let .appChanged(bundleId, w, h):
            currentBundleId = bundleId.isEmpty ? nil : bundleId
            if w > 0, h > 0 {
                macSize = CGSize(width: CGFloat(w), height: CGFloat(h))
                recomputeLayout()
            }
        case let .profileSync(json):
            if let set = try? JSONDecoder().decode(ProfileSet.self, from: json) {
                profiles = set
            }
        case .heartbeat:
            break
        default:
            // cursor/button/scroll/gesture/shortcut are iPad→Mac only.
            break
        }
    }
}
