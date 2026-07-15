//  PacketProtocol.swift
//
//  ┌───────────────────────────────────────────────────────────────────┐
//  │  SHARED FILE. Keep this byte-identical between:                     │
//  │    • vetrapad        (iPad app)  → VetraPad/Shared/PacketProtocol.swift
//  │    • VetraProcesses  (Mac app)   → VetraProcesses/Shared/PacketProtocol.swift
//  │  If you edit it in one repo, copy it verbatim to the other, or the  │
//  │  two ends will silently disagree about the wire format.             │
//  └───────────────────────────────────────────────────────────────────┘
//
//  Wire format (one frame):
//
//      ┌────────────┬──────────────────┬──────────────────────┐
//      │ type u8    │ payloadLen u16LE │ payload (len bytes)   │
//      └────────────┴──────────────────┴──────────────────────┘
//
//  The 2-byte length prefix (added on top of the spec's raw
//  "[type][payload]" sketch) is what makes framing on a TCP *stream*
//  unambiguous: without it the receiver can't know where one packet ends
//  and the next begins once several are coalesced into a single read.
//  Two extra bytes per packet is negligible even at 120 Hz.
//
//  All multi-byte integers and Float32s are little-endian (both ends are
//  Apple Silicon, so this is also the native byte order — no swaps hit in
//  practice, but we make it explicit so the format is host-independent).

import Foundation

public enum MessageType: UInt8 {
    case cursorMove      = 0x01
    case buttonDown      = 0x02
    case buttonUp        = 0x03
    case scroll          = 0x04
    case gesture         = 0x05
    case heartbeat       = 0x06
    case shortcutTrigger = 0x07
    case appChanged      = 0x08
    /// Extension beyond the original spec (0x01–0x08): carries the full
    /// ProfileSet as JSON so the Mac stays the single source of truth and
    /// the iPad renders whatever the Mac last sent. Sent Mac→iPad on connect
    /// and whenever profiles are edited. Payload must fit the UInt16 frame
    /// length (64 KB) — ample for button profiles.
    case profileSync     = 0x09
    /// Latency probes. The Mac sends PING(seq) once a second; the iPad echoes
    /// PONG(seq) immediately. Matching seq → true round-trip time for the
    /// menu-bar latency readout (a bare HEARTBEAT can't measure RTT because
    /// both ends used to emit them on independent timers). Inbound PINGs also
    /// double as the iPad's "the Mac is still there" liveness signal.
    case ping            = 0x0A
    case pong            = 0x0B
}

public enum MouseButton: UInt8 {
    case left   = 0
    case right  = 1
    case middle = 2
}

/// A decoded message. `x`/`y` in `cursorMove` are normalized to `[0, 1]`
/// within the iPad's active region; the Mac decides how to map them
/// (absolute → screen coords, relative → scaled deltas).
public enum Packet {
    case cursorMove(x: Float, y: Float, pressure: Float, tilt: Float)
    case buttonDown(MouseButton)
    case buttonUp(MouseButton)
    case scroll(dx: Float, dy: Float)
    case gesture(id: UInt8)
    case heartbeat
    case shortcutTrigger(buttonId: UInt16)
    case appChanged(bundleId: String, macScreenWidth: Float, macScreenHeight: Float)
    case profileSync(json: Data)
    case ping(seq: UInt32)
    case pong(seq: UInt32)
}

// MARK: - Encoding

public extension Packet {
    var type: MessageType {
        switch self {
        case .cursorMove:      return .cursorMove
        case .buttonDown:      return .buttonDown
        case .buttonUp:        return .buttonUp
        case .scroll:          return .scroll
        case .gesture:         return .gesture
        case .heartbeat:       return .heartbeat
        case .shortcutTrigger: return .shortcutTrigger
        case .appChanged:      return .appChanged
        case .profileSync:     return .profileSync
        case .ping:            return .ping
        case .pong:            return .pong
        }
    }

    /// Serialize into a single length-prefixed frame ready to write to the socket.
    func encoded() -> Data {
        var payload = Data()
        switch self {
        case let .cursorMove(x, y, pressure, tilt):
            payload.appendFloatLE(x)
            payload.appendFloatLE(y)
            payload.appendFloatLE(pressure)
            payload.appendFloatLE(tilt)
        case let .buttonDown(button):
            payload.append(button.rawValue)
        case let .buttonUp(button):
            payload.append(button.rawValue)
        case let .scroll(dx, dy):
            payload.appendFloatLE(dx)
            payload.appendFloatLE(dy)
        case let .gesture(id):
            payload.append(id)
        case .heartbeat:
            break
        case let .shortcutTrigger(buttonId):
            payload.appendUInt16LE(buttonId)
        case let .appChanged(bundleId, w, h):
            let utf8 = Array(bundleId.utf8)
            payload.appendUInt16LE(UInt16(min(utf8.count, Int(UInt16.max))))
            payload.append(contentsOf: utf8.prefix(Int(UInt16.max)))
            payload.appendFloatLE(w)
            payload.appendFloatLE(h)
        case let .profileSync(json):
            payload.append(json)
        case let .ping(seq):
            payload.appendUInt32LE(seq)
        case let .pong(seq):
            payload.appendUInt32LE(seq)
        }

        // A payload longer than the UInt16 length prefix can describe would
        // desync the stream (the frame would claim fewer bytes than follow).
        // Refuse to encode instead; senders treat empty Data as "don't send".
        guard payload.count <= Int(UInt16.max) else {
            assertionFailure("Packet payload exceeds 64 KB frame limit (\(payload.count) bytes)")
            return Data()
        }

        var frame = Data()
        frame.append(type.rawValue)
        frame.appendUInt16LE(UInt16(payload.count))
        frame.append(payload)
        return frame
    }
}

// MARK: - Streaming decode

/// Feed raw bytes as they arrive off the socket; get back whole packets.
/// Holds a rolling buffer so partial frames split across reads are handled.
public final class FrameDecoder {
    private var buffer: [UInt8] = []

    public init() {}

    public func push(_ data: Data) -> [Packet] {
        buffer.append(contentsOf: data)
        var packets: [Packet] = []
        var cursor = 0

        while buffer.count - cursor >= 3 {
            let type = buffer[cursor]
            let length = Int(buffer[cursor + 1]) | (Int(buffer[cursor + 2]) << 8)
            let frameEnd = cursor + 3 + length
            guard buffer.count >= frameEnd else { break }   // wait for the rest

            let payload = Array(buffer[(cursor + 3)..<frameEnd])
            if let mt = MessageType(rawValue: type),
               let packet = Packet.decode(type: mt, payload: payload) {
                packets.append(packet)
            }
            // Unknown/garbled types are skipped but framing still advances,
            // so one bad byte-run can't wedge the stream forever.
            cursor = frameEnd
        }

        if cursor > 0 { buffer.removeFirst(cursor) }
        return packets
    }

    public func reset() { buffer.removeAll(keepingCapacity: true) }
}

extension Packet {
    static func decode(type: MessageType, payload: [UInt8]) -> Packet? {
        var reader = ByteReader(payload)
        switch type {
        case .cursorMove:
            guard let x = reader.float(), let y = reader.float(),
                  let pressure = reader.float(), let tilt = reader.float() else { return nil }
            return .cursorMove(x: x, y: y, pressure: pressure, tilt: tilt)
        case .buttonDown:
            guard let raw = reader.uint8(), let button = MouseButton(rawValue: raw) else { return nil }
            return .buttonDown(button)
        case .buttonUp:
            guard let raw = reader.uint8(), let button = MouseButton(rawValue: raw) else { return nil }
            return .buttonUp(button)
        case .scroll:
            guard let dx = reader.float(), let dy = reader.float() else { return nil }
            return .scroll(dx: dx, dy: dy)
        case .gesture:
            guard let id = reader.uint8() else { return nil }
            return .gesture(id: id)
        case .heartbeat:
            return .heartbeat
        case .shortcutTrigger:
            guard let id = reader.uint16() else { return nil }
            return .shortcutTrigger(buttonId: id)
        case .appChanged:
            guard let nameLen = reader.uint16(),
                  let bundleId = reader.string(Int(nameLen)),
                  let w = reader.float(), let h = reader.float() else { return nil }
            return .appChanged(bundleId: bundleId, macScreenWidth: w, macScreenHeight: h)
        case .profileSync:
            return .profileSync(json: Data(payload))
        case .ping:
            guard let seq = reader.uint32() else { return nil }
            return .ping(seq: seq)
        case .pong:
            guard let seq = reader.uint32() else { return nil }
            return .pong(seq: seq)
        }
    }
}

// MARK: - Byte helpers

private extension Data {
    mutating func appendUInt16LE(_ value: UInt16) {
        var v = value.littleEndian
        withUnsafeBytes(of: &v) { append(contentsOf: $0) }
    }
    mutating func appendUInt32LE(_ value: UInt32) {
        var v = value.littleEndian
        withUnsafeBytes(of: &v) { append(contentsOf: $0) }
    }
    mutating func appendFloatLE(_ value: Float) {
        var v = value.bitPattern.littleEndian
        withUnsafeBytes(of: &v) { append(contentsOf: $0) }
    }
}

private struct ByteReader {
    private let bytes: [UInt8]
    private var offset = 0
    init(_ bytes: [UInt8]) { self.bytes = bytes }

    mutating func uint8() -> UInt8? {
        guard offset + 1 <= bytes.count else { return nil }
        defer { offset += 1 }
        return bytes[offset]
    }
    mutating func uint16() -> UInt16? {
        guard offset + 2 <= bytes.count else { return nil }
        defer { offset += 2 }
        return UInt16(bytes[offset]) | (UInt16(bytes[offset + 1]) << 8)
    }
    mutating func uint32() -> UInt32? {
        guard offset + 4 <= bytes.count else { return nil }
        defer { offset += 4 }
        return UInt32(bytes[offset])
            | (UInt32(bytes[offset + 1]) << 8)
            | (UInt32(bytes[offset + 2]) << 16)
            | (UInt32(bytes[offset + 3]) << 24)
    }
    mutating func float() -> Float? {
        guard offset + 4 <= bytes.count else { return nil }
        defer { offset += 4 }
        let bits = UInt32(bytes[offset])
            | (UInt32(bytes[offset + 1]) << 8)
            | (UInt32(bytes[offset + 2]) << 16)
            | (UInt32(bytes[offset + 3]) << 24)
        return Float(bitPattern: bits)
    }
    mutating func string(_ count: Int) -> String? {
        guard count >= 0, offset + count <= bytes.count else { return nil }
        defer { offset += count }
        return String(bytes: bytes[offset..<(offset + count)], encoding: .utf8)
    }
}
