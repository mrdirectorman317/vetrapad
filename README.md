# VetraPad (iPad)

The iPad half of a wired, low-latency pen + touch input surface for macOS —
turns an iPad Pro into a "giant trackpad" / pen tablet over USB-C, in the same
category as Astropad Slate but with a true USB tunnel (no Wi-Fi in the data
path), native right/middle click, and per-app shortcut strips.

The Mac half lives in the **VetraProcesses** repo. They talk over a shared
binary packet protocol.

```
[VetraPad · iPad]  --touch/pencil--> packets --> TCP :2345 (NWListener)
        ^                                              |
        | usbmux tunnel over USB-C (iproxy / usbmuxd)  |
        v                                              v
[VetraProcesses · Mac] <-- connects localhost:2345 -- decodes --> CGEvent
```

## What's here

| Area | Files |
|------|-------|
| Wire protocol (shared, keep identical with the Mac repo) | `VetraPad/Shared/PacketProtocol.swift` |
| Profile model (shared) | `VetraPad/Shared/ProfileModel.swift` |
| USB/TCP listener | `VetraPad/Transport/PadServer.swift` |
| Letterbox / active-region math | `VetraPad/Layout/LayoutEngine.swift` |
| Pen + touch capture, gestures | `VetraPad/Input/InputCaptureView.swift` |
| Button strips + status UI | `VetraPad/UI/*` |
| App wiring | `VetraPad/App/*` |

## Build

The Xcode project is generated from `project.yml` with
[XcodeGen](https://github.com/yonaskolb/XcodeGen) so the repo stays diff-friendly
(no checked-in `.pbxproj`).

```bash
brew install xcodegen
xcodegen generate            # creates VetraPad.xcodeproj
open VetraPad.xcodeproj
```

Then in Xcode: set your development team under **Signing & Capabilities**,
select your iPad as the run destination, and run. It's a personal/sideloaded
app — a free personal team is fine.

## Gestures (v1)

| Input | Result |
|-------|--------|
| Pencil contact + move | draw (left button held) |
| Pencil hover | move cursor, no click |
| One finger move | move cursor (trackpad glide) |
| One finger tap | left click |
| Two-finger tap | right click |
| Three-finger tap | middle click |
| Finger tap while drawing | right click (pen + finger combo) |
| Two-finger drag | scroll |
| Pencil double-tap (Pencil 2) | GESTURE → right-click (Mac default) |
| Pencil squeeze (Pencil Pro) | GESTURE → undo (Mac default) |

These live in `InputCaptureView.swift` and are deliberately easy to retune
(`tapMaxMovement`, `tapMaxDuration`, thresholds). Pencil gesture actions are
mapped on the Mac side (`AppModel.handleGesture`).

## Feel / polish (the Apple-like part)

`SignalFilters.swift` + `InputCaptureView.swift`:

- **1€ (One Euro) smoothing** on position — a speed-adaptive low-pass that
  removes hand jitter when you're placing a point but barely touches fast
  strokes, so lines stay crisp and low-latency. Reset at every pen-down so a
  new stroke never glides out of the previous one.
- **Coalesced-touch sampling** — every intermediate Pencil sample the panel
  captured between display refreshes (up to ~240 Hz) is sent, so quick strokes
  keep their curvature instead of becoming straight segments.
- **Pressure curve** — raw Pencil force is normalized, reshaped through a
  floor/ceiling + gamma curve, and lightly smoothed so pressure doesn't
  stair-step. All knobs live in `InkTuning`.
- **Palm rejection** — while the Pencil is touching *or hovering*, wide /
  near-tip finger contacts are treated as palm and dropped, including
  retroactively when the palm lands a beat before the tip. Small deliberate
  taps still pass, so the pen+finger right-click combo keeps working.
- Predicted touches are intentionally **not** used — they reduce latency for
  local ink but would make a remote cursor overshoot and snap back.

## Shared files (important)

`Shared/PacketProtocol.swift` and `Shared/ProfileModel.swift` are **byte-identical
copies** of the same files in the VetraProcesses repo. If you edit one, copy it
verbatim to the other or the two ends will disagree about the wire format. A
mismatch is silent — packets just decode wrong.

## Status

Implements the full build order from the spec end to end: USB transport, packet
protocol, input capture, event injection (Mac side), letterbox button zones,
per-app profiles, and the Keyboard Maestro bridge. It has **not yet been
compiled/run on device** (developed on Linux); treat the first Xcode build as
the Phase-1 "ping over the cable" milestone.
