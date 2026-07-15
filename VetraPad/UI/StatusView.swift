//  StatusView.swift  (iPad)
//
//  Connection indicator. Disconnected: a centered, softly pulsing card that
//  tells you exactly what to do next. Connected: a small capsule pill that
//  stays out of the way (Slate-style dark UI — the surface should feel like
//  a blank tablet, not an app). ContentView animates the swap between the
//  two, so connecting feels like the surface "waking up".

import SwiftUI

struct StatusView: View {
    let connected: Bool
    let text: String

    var body: some View {
        if connected {
            HStack(spacing: 6) {
                Circle()
                    .fill(.green)
                    .frame(width: 7, height: 7)
                Text("Connected")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.white.opacity(0.45))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(Capsule().fill(Color.white.opacity(0.06)))
            .padding(10)
            .transition(.opacity)
        } else {
            VStack(spacing: 18) {
                PulsingCableIcon()
                VStack(spacing: 6) {
                    Text("Waiting for Your Mac")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.85))
                    Text(text)
                        .font(.callout)
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.white.opacity(0.5))
                        .frame(maxWidth: 360)
                }
            }
            .padding(28)
            .transition(.opacity.combined(with: .scale(scale: 0.97)))
        }
    }
}

/// A slow breathing pulse — signals "alive and waiting" without demanding
/// attention the way a spinner would.
private struct PulsingCableIcon: View {
    @State private var pulsing = false

    var body: some View {
        Image(systemName: "cable.connector")
            .font(.system(size: 42, weight: .thin))
            .foregroundStyle(.white.opacity(pulsing ? 0.65 : 0.3))
            .onAppear {
                withAnimation(.easeInOut(duration: 1.4).repeatForever(autoreverses: true)) {
                    pulsing = true
                }
            }
    }
}
