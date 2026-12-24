import CryptoKit
import Foundation

/// Wire format shared with android/src/dev/hop/link/Link.java. Change both together.
///
/// Every frame is a 4-byte big-endian length followed by the payload.
///
/// Session: phone -> [1,'S'] pub(65) nonce(32)      Mac -> pub(65) nonce(32)
/// Pairing: phone -> [1,'P'] sha256(pub|nonce)      Mac -> pub(65) nonce(32)      phone -> pub(65) nonce(32)
///
/// After that every payload is AES-256-GCM. Each direction has its own key and a
/// frame counter as the nonce, so a replayed, reordered or altered frame fails to open.
enum Wire {
    static let version: UInt8 = 1
    static let session = UInt8(ascii: "S")
    static let pair = UInt8(ascii: "P")
    static let pubLen = 65
    static let nonceLen = 32
    static let maxHandshake = 256
    static let maxFrame = 1 << 20
}

func randomBytes(_ count: Int) -> Data {
    SymmetricKey(size: .init(bitCount: count * 8)).withUnsafeBytes { Data($0) }
}

func derive(_ secret: Data, salt: Data, info: String, count: Int = 32) -> SymmetricKey {
    HKDF<SHA256>.deriveKey(
        inputKeyMaterial: SymmetricKey(data: secret), salt: salt,
        info: Data(info.utf8), outputByteCount: count)
}

struct Cipher {
    private let sendKey: SymmetricKey
    private let recvKey: SymmetricKey
    private var sent: UInt64 = 0
    private var received: UInt64 = 0

    init(secret: Data, transcript: Data) {
        recvKey = derive(secret, salt: transcript, info: "hop/1 c2s")
        sendKey = derive(secret, salt: transcript, info: "hop/1 s2c")
    }

    private static func nonce(_ counter: UInt64) throws -> AES.GCM.Nonce {
        try AES.GCM.Nonce(data: Data(count: 4) + withUnsafeBytes(of: counter.bigEndian) { Data($0) })
    }

    mutating func seal(_ plain: Data) throws -> Data {
        let box = try AES.GCM.seal(plain, using: sendKey, nonce: Self.nonce(sent))
        sent += 1
        return box.ciphertext + box.tag
    }

    mutating func open(_ data: Data) throws -> Data {
        guard data.count >= 16 else { throw CryptoKitError.incorrectParameterSize }
        let box = try AES.GCM.SealedBox(
            nonce: Self.nonce(received), ciphertext: data.dropLast(16), tag: data.suffix(16))
        let plain = try AES.GCM.open(box, using: recvKey)
        received += 1
        return plain
    }
}

/// The six digits both screens show while pairing.
func pairingCode(_ secret: Data, transcript: Data) -> String {
    let n = derive(secret, salt: transcript, info: "hop/1 code", count: 8).withUnsafeBytes {
        $0.reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
    }
    return String(format: "%06d", Int(n % 1_000_000))
}
