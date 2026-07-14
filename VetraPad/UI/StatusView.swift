//  StatusView.swift  (iPad)
//
//  Minimal connection indicator, shown centered in the active region when
//  disconnected and as a small unobtrusive dot when connected (Slate-style
//  dark UI — the surface should feel like a blank tablet, not an app).

import SwiftUI

struct StatusView: View {
    let connected: Bool
    let text: String

    var body: some View {
        if connected {
            HStack(spacing: 6) {
                Circle().fill(.green).frame(width: 8, height: 8)
                Text("VetraPad").font(.caption2).foregroundStyle(.white.opacity(0.4))
            }
            .padding(8)
        } else {
            VStack(spacing: 14) {
                Image(systemName: "cable.connector")
                    .font(.system(size: 44, weight: .thin))
                    .foregroundStyle(.white.opacity(0.5))
                Text(text)
                    .font(.callout)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.white.opacity(0.6))
                    .frame(maxWidth: 320)
            }
            .padding(24)
        }
    }
}
