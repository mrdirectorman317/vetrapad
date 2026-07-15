//  InputCaptureRepresentable.swift  (iPad)
//
//  Bridges the UIKit InputCaptureView into SwiftUI and keeps its layout +
//  callbacks in sync with the AppModel.

import SwiftUI

struct InputCaptureRepresentable: UIViewRepresentable {
    @ObservedObject var model: AppModel

    func makeUIView(context: Context) -> InputCaptureView {
        let view = InputCaptureView()
        view.onCursorMove = { [weak model] x, y, pressure, tilt in
            model?.sendCursor(x: x, y: y, pressure: pressure, tilt: tilt)
        }
        view.onButton = { [weak model] button, isDown in
            model?.sendButton(button, isDown: isDown)
        }
        view.onScroll = { [weak model] dx, dy in
            model?.sendScroll(dx: dx, dy: dy)
        }
        view.onGesture = { [weak model] id in
            model?.sendGesture(id: id)
        }
        view.layout = model.layout
        return view
    }

    func updateUIView(_ uiView: InputCaptureView, context: Context) {
        uiView.layout = model.layout
    }
}
