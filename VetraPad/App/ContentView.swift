//  ContentView.swift  (iPad)
//
//  Composes the surface: a black canvas with a full-bleed input-capture layer
//  underneath and the button strips laid over the letterbox bars. The capture
//  view MUST fill the whole screen: InputCaptureView does its own zone test
//  and normalization against AppModel.layout, which is expressed in these
//  full-screen coordinates. (Framing it to just the active region would shift
//  every touch by the top bar's height.) The strips sit above it in Z, so
//  taps on buttons never reach the capture layer.
//
//  Layout is driven by AppModel.layout, which recomputes on rotation and on
//  APP_CHANGED from the Mac; changes animate so the surface glides between
//  letterbox shapes instead of snapping.

import SwiftUI

struct ContentView: View {
    @StateObject private var model = AppModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                Color.black.ignoresSafeArea()

                // Full-screen capture layer (see header comment).
                InputCaptureRepresentable(model: model)
                    .frame(width: geo.size.width, height: geo.size.height)

                // Hairline marking the mapped active region on the dark UI.
                Rectangle()
                    .strokeBorder(Color.white.opacity(0.08), lineWidth: 1)
                    .frame(width: model.layout.activeRegion.width,
                           height: model.layout.activeRegion.height)
                    .offset(x: model.layout.activeRegion.minX,
                            y: model.layout.activeRegion.minY)
                    .allowsHitTesting(false)

                // Top / bottom button strips (only when there's a bar to fill).
                if model.layout.topBar.height > 1 {
                    ButtonStripView(buttons: model.currentProfile.topBar,
                                    onTrigger: { model.triggerShortcut(id: $0) })
                        .frame(width: model.layout.topBar.width,
                               height: model.layout.topBar.height)
                        .offset(x: model.layout.topBar.minX, y: model.layout.topBar.minY)

                    ButtonStripView(buttons: model.currentProfile.bottomBar,
                                    onTrigger: { model.triggerShortcut(id: $0) })
                        .frame(width: model.layout.bottomBar.width,
                               height: model.layout.bottomBar.height)
                        .offset(x: model.layout.bottomBar.minX, y: model.layout.bottomBar.minY)
                }

                // Status overlay (centered when disconnected, corner pill when up).
                StatusView(connected: model.connected, text: model.statusText)
                    .frame(width: geo.size.width, height: geo.size.height,
                           alignment: model.connected ? .topTrailing : .center)
                    .allowsHitTesting(false)
            }
            .animation(.easeInOut(duration: 0.35), value: model.connected)
            .animation(.easeInOut(duration: 0.3), value: model.layout)
            .onAppear {
                model.updateIpadSize(geo.size)
                model.start()
            }
            .onChange(of: geo.size) { newSize in
                model.updateIpadSize(newSize)
            }
            .onChange(of: scenePhase) { phase in
                // Coming back from the background: the listener may have been
                // torn down while suspended. Revive it without disturbing a
                // link that survived.
                if phase == .active { model.ensureRunning() }
            }
        }
        .statusBarHidden(true)
        .persistentSystemOverlays(.hidden)
    }
}
