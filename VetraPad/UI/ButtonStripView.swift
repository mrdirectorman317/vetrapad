//  ButtonStripView.swift  (iPad)
//
//  Renders one bar's worth of shortcut buttons (Phase 5c). Lives in the
//  letterbox strips above/below the active region. A tap fires
//  SHORTCUT_TRIGGER(id); the Mac resolves the id against the active app's
//  profile. Redraws instantly when APP_CHANGED swaps the profile.

import SwiftUI

struct ButtonStripView: View {
    let buttons: [BarButton]
    let onTrigger: (UInt16) -> Void

    var body: some View {
        HStack(spacing: 10) {
            ForEach(buttons) { button in
                StripButton(button: button) { onTrigger(button.id) }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct StripButton: View {
    let button: BarButton
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 3) {
                if let symbol = button.systemImage {
                    Image(systemName: symbol).font(.system(size: 18, weight: .medium))
                }
                Text(button.label)
                    .font(.system(size: 11, weight: .medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.vertical, 6)
            .foregroundStyle(.white.opacity(0.9))
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(StripButtonStyle())
    }
}

/// Press feedback that reads as physical: the button brightens and settles
/// slightly under the finger, springing back on release. Driven by the
/// button style's own isPressed, so highlight and action can never disagree
/// (the old DragGesture overlay could stick "pressed" if a touch was
/// cancelled mid-tap).
private struct StripButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.white.opacity(configuration.isPressed ? 0.24 : 0.08))
            )
            .scaleEffect(configuration.isPressed ? 0.96 : 1.0)
            .animation(.spring(response: 0.22, dampingFraction: 0.75),
                       value: configuration.isPressed)
    }
}
