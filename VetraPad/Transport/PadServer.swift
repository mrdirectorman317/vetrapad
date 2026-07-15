//  PadServer.swift  (iPad)
//
//  Phase 1 transport. The iPad is the *listener*: it opens a TCP socket on
//  port 2345 and waits. The Mac reaches it through the USB-C cable via
//  usbmuxd/iproxy, which forwards Mac-localhost:2345 to this listener.
//
//  Nothing here knows about USB — from Network.framework's point of view
//  it's a plain loopback-ish TCP connection. That's the whole trick: the
//  cable transport is transparent below the socket.

import Foundation
import Network

public final class PadServer {
    public enum State: Equatable {
        case idle
        case listening
        case connected
        case failed(String)
    }

    /// Delivered on the main queue.
    public var onPacket: ((Packet) -> Void)?
    public var onStateChange: ((State) -> Void)?

    private let port: NWEndpoint.Port
    private var listener: NWListener?
    private var connection: NWConnection?
    private let decoder = FrameDecoder()
    private var linkTimer: Timer?
    private var lastInbound = Date()

    public private(set) var state: State = .idle {
        didSet { if state != oldValue { onStateChange?(state) } }
    }

    public init(port: UInt16 = 2345) {
        self.port = NWEndpoint.Port(rawValue: port)!
    }

    // MARK: Lifecycle

    public func start() {
        stop()
        let params = Self.makeTCPParameters()
        do {
            let listener = try NWListener(using: params, on: port)
            listener.newConnectionHandler = { [weak self] conn in self?.accept(conn) }
            listener.stateUpdateHandler = { [weak self] st in
                guard let self else { return }
                switch st {
                case .ready:
                    if case .connected = self.state { } else { self.state = .listening }
                case .failed(let err):
                    self.state = .failed(err.localizedDescription)
                default:
                    break
                }
            }
            self.listener = listener
            listener.start(queue: .main)
        } catch {
            state = .failed(error.localizedDescription)
        }
    }

    public func stop() {
        linkTimer?.invalidate()
        linkTimer = nil
        connection?.cancel()
        connection = nil
        listener?.cancel()
        listener = nil
        decoder.reset()
        state = .idle
    }

    // MARK: Send

    public func send(_ packet: Packet) {
        guard let connection, case .connected = state else { return }
        let data = packet.encoded()
        guard !data.isEmpty else { return }   // encoded() refused (oversize payload)
        connection.send(content: data, completion: .contentProcessed { _ in })
    }

    // MARK: Connection handling

    private func accept(_ conn: NWConnection) {
        // Only one Mac at a time. A new connection supersedes the old.
        connection?.cancel()
        connection = conn
        decoder.reset()

        conn.stateUpdateHandler = { [weak self] st in
            guard let self else { return }
            switch st {
            case .ready:
                self.state = .connected
                self.lastInbound = Date()
                self.startLinkMonitor()
                self.receiveLoop()
            case .failed(let err):
                self.handleDisconnect(reason: err.localizedDescription)
            case .cancelled:
                self.handleDisconnect(reason: "cancelled")
            default:
                break
            }
        }
        conn.start(queue: .main)
    }

    private func receiveLoop() {
        connection?.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) {
            [weak self] data, _, isComplete, error in
            guard let self else { return }
            if let data, !data.isEmpty {
                self.lastInbound = Date()      // any traffic proves the Mac is alive
                for packet in self.decoder.push(data) {
                    if case let .ping(seq) = packet {
                        self.send(.pong(seq: seq))   // echo for the Mac's RTT readout
                    }
                    self.onPacket?(packet)
                }
            }
            if let error {
                self.handleDisconnect(reason: error.localizedDescription)
                return
            }
            if isComplete {
                self.handleDisconnect(reason: "closed by peer")
                return
            }
            self.receiveLoop()
        }
    }

    private func handleDisconnect(reason: String) {
        linkTimer?.invalidate()
        linkTimer = nil
        connection?.cancel()
        connection = nil
        // Drop back to listening — the Mac (or a reconnect) can come back.
        if listener != nil { state = .listening } else { state = .idle }
    }

    /// The Mac pings once a second; if the link goes quiet for >3s the cable
    /// was pulled or the Mac app died, so drop back to listening.
    private func startLinkMonitor() {
        linkTimer?.invalidate()
        linkTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            guard let self else { return }
            if Date().timeIntervalSince(self.lastInbound) > 3.0 {
                self.handleDisconnect(reason: "link timeout")
            }
        }
    }

    // MARK: Params

    private static func makeTCPParameters() -> NWParameters {
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true                 // TCP_NODELAY — kill Nagle for low-latency strokes
        tcp.enableKeepalive = true
        tcp.keepaliveIdle = 2
        let params = NWParameters(tls: nil, tcp: tcp)
        params.allowLocalEndpointReuse = true
        params.includePeerToPeer = false
        return params
    }
}
