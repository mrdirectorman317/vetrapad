# HANDOFF — VetraPad / VetraProcesses

> Read this first. It's everything a new session (or human) needs to pick up the
> project instantly. Identical copies live in **both** repos.
> Last updated: 2026-07-15, after the design/polish pass.

## What this project is

A wired, low-latency pen + touch input surface for macOS: an iPad Pro becomes a
"giant trackpad" / pen tablet for a Mac over a **USB-C cable** (no Wi-Fi in the
data path). Same category as Astropad Slate, plus native right/middle click and
per-app shortcut button strips. It is a personal, sideloaded/dev-signed tool —
not App Store bound.

It is **two repos, one system**:

| Repo | App | Role |
|------|-----|------|
| `mrdirectorman317/vetrapad` | **VetraPad** (iPadOS 16+, SwiftUI + UIKit capture view) | Captures Pencil/finger input, sends packets. TCP **listener** on port 2345. |
| `mrdirectorman317/VetraProcesses` | **VetraProcesses** (macOS 13+, menu-bar-only SwiftUI app) | TCP **client**. Decodes packets → injects real input via CGEvent. Owns per-app profiles. |

```
[VetraPad · iPad]  --touch/pencil--> packets --> TCP :2345 (NWListener on device)
        ^                                              |
        | usbmux tunnel over USB-C (iproxy / usbmuxd)  |
        v                                              v
[VetraProcesses · Mac] <-- connects localhost:2345 -- decodes --> CGEvent --> macOS
```

The USB part is transparent: the Mac app launches `iproxy 2345 2345`
(from `brew install libimobiledevice`), which forwards Mac-localhost:2345 over
the cable to the iPad's listener. Neither app knows USB exists below the socket.

## Branch / git state (important)

- **All real code lives on branch `claude/ipad-mac-tablet-usb-c-fk3ceo`** in both
  repos (that branch scaffolded the whole system). `main` only has the initial
  README commit.
- The polish pass was developed on **`claude/design-review-polish-qch5tr`**
  (both repos), branched from the content branch. That is the most current code.
- Neither branch is merged to `main` yet.

## How it works, end to end

1. **Transport** — iPad `PadServer` (NWListener, TCP_NODELAY) waits on :2345.
   Mac `USBTunnel` keeps an `iproxy` child process alive (auto-relaunch on
   unplug/replug); Mac `MacClient` connects to localhost:2345 with a fixed
   0.75 s retry loop. Mac pings once a second; iPad echoes pongs (see protocol).
2. **Wire protocol** — binary frames: `[type u8][payloadLen u16LE][payload]`.
   Little-endian throughout. Defined in `Shared/PacketProtocol.swift`, which is
   a **byte-identical file in both repos** (see "Rules" below). Types:
   `0x01 CURSOR_MOVE(x,y,pressure,tilt f32, normalized 0–1)`, `0x02/0x03
   BUTTON_DOWN/UP(u8)`, `0x04 SCROLL(dx,dy f32)`, `0x05 GESTURE(u8)`,
   `0x06 HEARTBEAT (legacy, unused)`, `0x07 SHORTCUT_TRIGGER(u16 buttonId)`,
   `0x08 APP_CHANGED(bundleId + mac screen w/h)`, `0x09 PROFILE_SYNC(JSON)`,
   `0x0A PING(seq u32)` / `0x0B PONG(seq u32)` (Mac→iPad / iPad→Mac latency +
   liveness probes). `FrameDecoder` handles partial frames and skips unknown
   types without desyncing.
3. **Input capture (iPad)** — `InputCaptureView` is a **full-screen** UIView;
   it decides per-touch whether the point is in the active region using
   `AppModel.layout` (full-screen coordinates — do NOT frame it smaller, see
   "What was fixed"). Pencil contact = draw with left button held; coalesced
   touches give up to ~240 Hz; hover moves the cursor with no click. Gestures:
   1-finger tap = left, 2-finger tap = right, 3-finger tap = middle, finger tap
   while drawing = right, 2-finger drag = scroll, Pencil double-tap / squeeze →
   GESTURE packets (Mac maps them: right-click / cmd+Z).
4. **Feel layer (iPad)** — `SignalFilters.swift`: 1€ filter on position
   (speed-adaptive smoothing; reset at every pen-down *and* session start),
   pressure floor/ceiling/gamma curve with light low-pass, palm rejection while
   the Pencil touches or hovers (wide or near-tip contacts dropped, including
   retroactively). All knobs in `InkTuning`. Predicted touches intentionally
   unused (they'd make a remote cursor overshoot).
5. **Layout (iPad)** — `LayoutEngine` letterboxes the Mac's aspect ratio into
   the iPad screen: active region full width, leftover top/bottom strips host
   the shortcut buttons. Pillarbox (no strips) if the Mac ratio is taller.
   Recomputed on rotation and on APP_CHANGED.
6. **Injection (Mac)** — `EventInjector` turns packets into CGEvents posted to
   `cghidEventTap`: moves/drags (drag type matches the held button), clicks,
   pixel-precise scrolls (with fractional-remainder accumulation), pressure
   fed into tablet event fields. Two pointer modes: **relative** (trackpad
   feel, sensitivity 1.35, re-anchors after a 0.12 s gap so pen lifts don't
   teleport the cursor) and **absolute** (region maps 1:1 to screen). Requires
   **Accessibility** permission (`Permissions.swift` prompts and polls).
7. **Profiles (Mac-owned)** — `ProfileStore` seeds
   `~/Library/Application Support/VetraProcesses/profiles.json` from bundled
   `DefaultProfiles.json` (ships Resolve/Photoshop/Lightroom strips + fallback).
   The Mac pushes the whole ProfileSet to the iPad on connect and on change
   (PROFILE_SYNC). `FrontmostAppWatcher` sends APP_CHANGED on app switch so the
   iPad swaps strips live. A strip tap sends SHORTCUT_TRIGGER; the Mac's
   `ActionDispatcher` resolves the id → synthesized keystroke (`KeyCodeMap`
   parses "cmd+shift+r") or a Keyboard Maestro macro via osascript.
8. **UI** — iPad: black full-screen surface, hairline around the active region,
   pulsing "Waiting for Your Mac" card ↔ quiet "Connected" pill, animated.
   Mac: menu-bar-only (LSUIElement), shows link state, real RTT latency,
   frontmost app name, pointer-mode picker, per-state next-step hints.

## File map

Both repos use **XcodeGen** (`project.yml` → `.xcodeproj`, nothing checked in).

```
vetrapad/VetraPad/                      VetraProcesses/VetraProcesses/
├── App/VetraPadApp.swift               ├── App/VetraProcessesApp.swift   (menu bar UI + startup)
├── App/AppModel.swift                  ├── App/AppModel.swift            (conductor, wiring)
├── App/ContentView.swift               ├── Transport/MacClient.swift     (TCP client, ping/RTT)
├── Input/InputCaptureView.swift        ├── Tunnel/USBTunnel.swift        (iproxy lifecycle)
├── Input/InputCaptureRepresentable.swift├── Injection/EventInjector.swift (CGEvent synthesis)
├── Input/SignalFilters.swift           ├── Injection/KeyCodeMap.swift    (shortcut string → keycode)
├── Layout/LayoutEngine.swift           ├── Injection/Permissions.swift   (Accessibility)
├── Transport/PadServer.swift           ├── Profiles/ProfileStore.swift
├── UI/ButtonStripView.swift            ├── Profiles/FrontmostAppWatcher.swift
├── UI/StatusView.swift                 ├── Profiles/ActionDispatcher.swift (keystroke / KM macro)
├── Shared/PacketProtocol.swift  ◄──────┼── Shared/PacketProtocol.swift   ★ BYTE-IDENTICAL PAIR
├── Shared/ProfileModel.swift    ◄──────┼── Shared/ProfileModel.swift     ★ BYTE-IDENTICAL PAIR
├── Assets.xcassets/ (LaunchBackground) ├── Resources/DefaultProfiles.json
└── Info.plist                          └── Info.plist, VetraProcesses.entitlements
```

## Non-negotiable rules

1. **`Shared/PacketProtocol.swift` and `Shared/ProfileModel.swift` must stay
   byte-identical across the two repos.** Edit in one, `cp` verbatim to the
   other, verify with `diff`. A mismatch fails silently (packets decode wrong).
2. **`InputCaptureView` must be laid out full-screen** (ContentView frames it to
   `geo.size`). Its zone test/normalization uses full-screen coordinates from
   `AppModel.layout`; framing it to the active region shifts every touch.
3. Mac subsystems must start from the **menu-bar label's** `onAppear`, not the
   menu content — with `.menuBarExtraStyle(.window)` the content isn't built
   until the user clicks the icon. `AppModel.start()` is idempotent.
4. Frame payloads must fit the u16 length prefix; `Packet.encoded()` returns
   empty `Data` for oversize payloads and senders skip empty (never bypass this).

## What the polish pass changed (commits `1cc0e7f` iPad / `8a1db21` Mac)

Correctness (each of these would have hurt the first real test):
- **iPad**: fixed the capture-layer coordinate bug above (touches were offset by
  the top bar height, with a dead band).
- **Mac**: app used to sit dead until the menu icon was first clicked (startup
  moved to the label; see rule 3). Added missing `.profileSync` case in
  `EventInjector`'s switch — the project would not even have compiled.
- **Both**: replaced blind heartbeats with PING/PONG(seq). The old latency
  number was random 0–1000 ms (it compared against the iPad's independent
  heartbeat timer). Pong staleness (>3.5 s) also forces a Mac reconnect; any
  inbound traffic (>3 s quiet) is the iPad's liveness signal.
- **Both**: oversize-frame guard (rule 4); Mac skips profile sync if the JSON
  can't fit a frame.
- **iPad**: smoother resets at session start (glides no longer ease out of the
  previous stroke); listener revives on return to foreground via scenePhase.
- **Mac**: fractional scroll deltas accumulate so slow scrolls don't stall.

Feel:
- iPad: black launch screen (no white flash), pulsing wait card with clear
  copy, Connected capsule pill, animated layout/connection transitions, spring
  press feedback on strip buttons via `ButtonStyle.isPressed` (replacing a
  DragGesture hack that could stick "pressed").
- Mac: frontmost app shown by real name, per-state next-step hint line, copy
  button for `brew install libimobiledevice` when iproxy is missing.
- README: fixed XcodeGen link (yonaskolb).

## Current status & what's next

- **Never compiled or run** — developed entirely on Linux without a Swift
  toolchain. The first Xcode build is the next milestone and may surface small
  compile fixes.
- First-run sequence to test:
  1. Both repos: `brew install xcodegen && xcodegen generate`, open the
     project, set the dev team, build (iPad app to the device; free personal
     team is fine).
  2. Mac: `brew install libimobiledevice`; launch app; grant Accessibility.
  3. Plug in USB-C, open VetraPad → status should flip to Connected on both
     ends, latency should read single-digit ms.
- Things to verify on hardware, in order: connection handshake → cursor motion
  (both pointer modes) → clicks/gestures → **two-finger scroll direction**
  (possibly inverted; one-line sign flip in `EventInjector.scroll`) → pressure
  in a brush app → button strips + APP_CHANGED swap → Pencil double-tap/squeeze
  → unplug/replug resilience.
- Known deliberate simplifications: iproxy is shelled out (Phase-6 idea: embed
  libusbmuxd); gesture→action mapping is hardcoded on the Mac
  (`AppModel.handleGesture`); no profile-editing UI (hand-edit profiles.json,
  it live-syncs); `cmd+tab` synthetic keystroke may not open the app switcher.
