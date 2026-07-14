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
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct StripButton: View {
    let button: BarButton
    let action: () -> Void
    @State private var pressed = false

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
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.white.opacity(pressed ? 0.22 : 0.10))
            )
            .foregroundStyle(.white.opacity(0.9))
        }
        .buttonStyle(.plain)
        // Immediate visual feedback so a tap feels instant even before the
        // Mac reacts.
        .simultaneousGesture(
            DragGesture(minimumDistance: 0)
                .onChanged { _ in pressed = true }
                .onEnded { _ in pressed = false }
        )
    }
}
