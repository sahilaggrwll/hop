import CryptoKit
import Foundation
import Network

public typealias Message = [String: Any]

/// Listens for the phone. All work happens on the main queue.
public final class Server {
    public static let serviceType = "_hop._tcp"
    public static let defaultPort: UInt16 = 48620

    /// The key agreed at pairing. Without one, no session is accepted.
    public var key: Data?
    /// Pairing requests are refused unless the user has just asked to pair.
    public var allowPairing = false {
        didSet { if !allowPairing { pairingPeer?.close() } }
    }

    public var onConnect: (Message) -> Void = { _ in }
    public var onDisconnect: () -> Void = {}
    public var onMessage: (Message) -> Void = { _ in }
    /// Shows the code. Call the closure once the user says it matches.
    public var onPairingCode: (String, @escaping () -> Void) -> Void = { _, _ in }
    public var onPaired: (Data, String) -> Void = { _, _ in }
    public var onPairingEnded: () -> Void = {}
    public var onListening: (UInt16) -> Void = { _ in }
    public var onListenError: (String) -> Void = { _ in }

    public var isConnected: Bool { active != nil }

    let name: String
    private var listener: NWListener?
    private var active: Peer?
    private var pairingPeer: Peer?
    private var waiting: [ObjectIdentifier: Peer] = [:]
    private var pingTimer: Timer?

    public init(name: String) { self.name = name }

    public func start(port: UInt16 = Server.defaultPort) {
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        let params = NWParameters(tls: nil, tcp: tcp)
        params.allowLocalEndpointReuse = true
        let wanted = NWEndpoint.Port(rawValue: port) ?? .any
        guard let listener = try? NWListener(using: params, on: wanted) else {
            onListenError("Could not open port \(port)")
            return
        }
        listener.service = NWListener.Service(name: name, type: Self.serviceType)
        listener.newConnectionHandler = { [weak self] in self?.accept($0) }
        listener.stateUpdateHandler = { [weak self, weak listener] state in
            guard let self, let listener else { return }
            switch state {
            case .ready:
                self.onListening(listener.port?.rawValue ?? port)
            case .failed(let error):
                listener.cancel()
                self.onListenError(error.localizedDescription)
                // The usual port is taken, so use any free one. The phone finds it by Bonjour.
                let next = error == .posix(.EADDRINUSE) ? 0 : port
                DispatchQueue.main.asyncAfter(deadline: .now() + 3) { self.start(port: next) }
            default: break
            }
        }
        listener.start(queue: .main)
        self.listener = listener

        pingTimer?.invalidate()
        pingTimer = Timer.scheduledTimer(withTimeInterval: 90, repeats: true) { [weak self] _ in
            guard let self, let peer = self.active else { return }
            if Date().timeIntervalSince(peer.lastHeard) > 200 { peer.close() } else { self.send(["t": "ping"]) }
        }
    }

    public func send(_ message: Message) { active?.send(message) }

    public func disconnect() { active?.close() }

    // MARK: - Connections

    private func accept(_ conn: NWConnection) {
        guard waiting.count < 8 else { return conn.cancel() }
        let peer = Peer(conn, server: self)
        waiting[ObjectIdentifier(peer)] = peer
        peer.start()
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) { [weak self, weak peer] in
            guard let self, let peer, self.waiting[ObjectIdentifier(peer)] != nil else { return }
            peer.close()
        }
    }

    /// The phone has proved it holds the key, so it replaces any older connection.
    fileprivate func promote(_ peer: Peer, hello: Message) {
        waiting[ObjectIdentifier(peer)] = nil
        let old = active
        active = peer
        old?.close()
        peer.send(["t": "hello", "name": name])
        onConnect(hello)
    }

    fileprivate func beginPairing(_ peer: Peer) -> Bool {
        guard allowPairing, pairingPeer == nil else { return false }
        waiting[ObjectIdentifier(peer)] = nil
        pairingPeer = peer
        return true
    }

    fileprivate func finishPairing(_ newKey: Data, phone: String) {
        pairingPeer = nil
        allowPairing = false
        key = newKey
        active?.close()
        onPaired(newKey, phone)
    }

    fileprivate func closed(_ peer: Peer) {
        waiting[ObjectIdentifier(peer)] = nil
        if active === peer {
            active = nil
            onDisconnect()
        }
        if pairingPeer === peer {
            pairingPeer = nil
            onPairingEnded()
        }
    }
}

/// One TCP connection from a phone.
private final class Peer {
    private enum Phase {
        case hello
        case reveal(commit: Data, secret: P256.KeyAgreement.PrivateKey, nonce: Data)
        case pairing(newKey: Data)
        case unproven
        case open
    }

    private(set) var lastHeard = Date()
    private let conn: NWConnection
    private unowned let server: Server
    private var phase = Phase.hello
    private var cipher: Cipher?
    private var isClosed = false
    private var userConfirmed = false
    private var phoneConfirmed: String?

    init(_ conn: NWConnection, server: Server) {
        self.conn = conn
        self.server = server
    }

    func start() {
        conn.stateUpdateHandler = { [weak self] state in
            switch state {
            case .failed, .cancelled: self?.close()
            default: break
            }
        }
        conn.start(queue: .main)
        readFrame()
    }

    func close() {
        guard !isClosed else { return }
        isClosed = true
        conn.cancel()
        server.closed(self)
    }

    func send(_ message: Message) {
        guard !isClosed, cipher != nil,
              let json = try? JSONSerialization.data(withJSONObject: message),
              json.count + 16 <= Wire.maxFrame,
              let sealed = try? cipher?.seal(json) else { return }
        write(sealed)
    }

    private func write(_ payload: Data) {
        let header = withUnsafeBytes(of: UInt32(payload.count).bigEndian) { Data($0) }
        conn.send(content: header + payload, completion: .contentProcessed { [weak self] in
            if $0 != nil { self?.close() }
        })
    }

    private func readFrame() {
        conn.receive(minimumIncompleteLength: 4, maximumLength: 4) { [weak self] data, _, _, _ in
            guard let self, !self.isClosed else { return }
            guard let data, data.count == 4 else { return self.close() }
            let length = data.reduce(0) { $0 << 8 | Int($1) }
            // A stranger never gets to make us buffer more than a handshake.
            var limit = Wire.maxHandshake
            if case .open = self.phase { limit = Wire.maxFrame }
            guard length > 0, length <= limit else { return self.close() }
            self.conn.receive(minimumIncompleteLength: length, maximumLength: length) { [weak self] body, _, _, _ in
                guard let self, !self.isClosed else { return }
                guard let body, body.count == length else { return self.close() }
                do { try self.handle(Data(body)) } catch { return self.close() }
                if !self.isClosed { self.readFrame() }
            }
        }
    }

    private struct Refused: Error {}

    private func handle(_ frame: Data) throws {
        lastHeard = Date()
        switch phase {
        case .hello:
            guard frame.count > 2, frame[0] == Wire.version else { throw Refused() }
            let body = Data(frame.dropFirst(2))
            let mine = P256.KeyAgreement.PrivateKey()
            let nonce = randomBytes(Wire.nonceLen)
            let reply = mine.publicKey.x963Representation + nonce

            if frame[1] == Wire.session {
                guard let key = server.key, body.count == Wire.pubLen + Wire.nonceLen else { throw Refused() }
                let shared = try agree(mine, body.prefix(Wire.pubLen))
                cipher = Cipher(secret: shared + key, transcript: Data(SHA256.hash(data: frame + reply)))
                phase = .unproven
            } else if frame[1] == Wire.pair {
                guard body.count == 32, server.beginPairing(self) else { throw Refused() }
                phase = .reveal(commit: body, secret: mine, nonce: nonce)
            } else {
                throw Refused()
            }
            write(reply)

        case .reveal(let commit, let mine, let nonce):
            guard frame.count == Wire.pubLen + Wire.nonceLen,
                  Data(SHA256.hash(data: frame)) == commit else { throw Refused() }
            let shared = try agree(mine, frame.prefix(Wire.pubLen))
            let transcript = Data(SHA256.hash(data: commit + mine.publicKey.x963Representation + nonce + frame))
            cipher = Cipher(secret: shared, transcript: transcript)
            let newKey = derive(shared, salt: transcript, info: "hop/1 key").withUnsafeBytes { Data($0) }
            phase = .pairing(newKey: newKey)
            server.onPairingCode(pairingCode(shared, transcript: transcript)) { [weak self] in
                guard let self, !self.isClosed, !self.userConfirmed else { return }
                self.userConfirmed = true
                self.send(["t": "pair_ok", "name": self.server.name])
                self.completePairing(newKey)
            }

        case .pairing(let newKey):
            let message = try decode(frame)
            guard message["t"] as? String == "pair_ok" else { throw Refused() }
            phoneConfirmed = message["name"] as? String ?? "Phone"
            completePairing(newKey)

        case .unproven:
            let message = try decode(frame)
            guard message["t"] as? String == "hello" else { throw Refused() }
            phase = .open
            server.promote(self, hello: message)

        case .open:
            let message = try decode(frame)
            if message["t"] as? String != "pong" { server.onMessage(message) }
        }
    }

    /// Both people-facing confirmations are needed before the key is kept.
    private func completePairing(_ newKey: Data) {
        guard userConfirmed, let phone = phoneConfirmed else { return }
        server.finishPairing(newKey, phone: phone)
        // Let the last message leave before the socket goes.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.close() }
    }

    private func decode(_ frame: Data) throws -> Message {
        guard let plain = try cipher?.open(frame),
              let message = try JSONSerialization.jsonObject(with: plain) as? Message else { throw Refused() }
        return message
    }

    private func agree(_ mine: P256.KeyAgreement.PrivateKey, _ theirs: Data) throws -> Data {
        let pub = try P256.KeyAgreement.PublicKey(x963Representation: theirs)
        return try mine.sharedSecretFromKeyAgreement(with: pub).withUnsafeBytes { Data($0) }
    }
}
