import CryptoKit
import Foundation
import Security

/// Raw nonce and its SHA-256 hex. The raw value goes to our server, the hash goes
/// to Apple as `ASAuthorizationAppleIDRequest.nonce`; the server requires the
/// identity token's `nonce` claim to equal `sha256(raw)`.
enum AppleNonce {
    static func make(byteCount: Int = 32) -> String {
        var bytes = [UInt8](repeating: 0, count: byteCount)
        if SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess {
            return bytes.map { String(format: "%02x", $0) }.joined()
        }
        return UUID().uuidString.replacingOccurrences(of: "-", with: "")
    }

    static func hashed(_ raw: String) -> String {
        SHA256.hash(data: Data(raw.utf8))
            .map { String(format: "%02x", $0) }
            .joined()
    }
}
