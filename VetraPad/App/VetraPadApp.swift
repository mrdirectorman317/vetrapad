//  VetraPadApp.swift  (iPad)
//
//  App entry point. Forces landscape (the surface is designed landscape,
//  matching the Mac's aspect ratio) and keeps the screen awake while the
//  app is foregrounded so the tablet doesn't dim mid-stroke.

import SwiftUI

@main
struct VetraPadApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
                .preferredColorScheme(.dark)
                .onAppear { UIApplication.shared.isIdleTimerDisabled = true }
                .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
        }
    }
}
