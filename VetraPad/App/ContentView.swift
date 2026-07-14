//  ContentView.swift  (iPad)
//
//  Composes the surface: a black canvas with the input-capture layer filling
//  the active region and the button strips filling the letterbox bars. The
//  whole thing is driven by AppModel.layout, which recomputes on rotation
//  and on APP_CHANGED from the Mac.

import SwiftUI

struct ContentView: View {
    @StateObject private var model = AppModel()

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                Color.black.ignoresSafeArea()

                // Active region: the "giant trackpad" that captures pen/touch.
                InputCaptureRepresentable(model: model)
                    .frame(width: model.layout.activeRegion.width,
                           height: model.layout.activeRegion.height)
                    .offset(x: model.layout.activeRegion.minX,
                            y: model.layout.activeRegion.minY)
                    // Subtle border so the mapped area is visible on the dark UI.
                    .overlay(
                        Rectangle()
                            .strokeBorder(Color.white.opacity(0.08), lineWidth: 1)
                            .frame(width: model.layout.activeRegion.width,
                                   height: model.layout.activeRegion.height)
                            .offset(x: model.layout.activeRegion.minX,
                                    y: model.layout.activeRegion.minY),
                        alignment: .topLeading
                    )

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

                // Status overlay (centered when disconnected, corner dot when up).
                StatusView(connected: model.connected, text: model.statusText)
                    .frame(width: geo.size.width, height: geo.size.height,
                           alignment: model.connected ? .topTrailing : .center)
            }
            .onAppear {
                model.updateIpadSize(geo.size)
                model.start()
            }
            .onChange(of: geo.size) { newSize in
                model.updateIpadSize(newSize)
            }
        }
        .statusBarHidden(true)
        .persistentSystemOverlays(.hidden)
    }
}
