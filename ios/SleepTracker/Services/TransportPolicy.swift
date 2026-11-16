import Foundation

/// Where a credential may go, and where a night's data may go.
///
/// One rule, two consequences, and the difference between them is deliberate:
///
/// - a **provider key** must not travel in the clear. `https` is encrypted end to end;
///   loopback never leaves the device. Everything else gets the request *without* the
///   key, which is what keeps a keyless Ollama box on the desk working while the key
///   stays home.
/// - a night's **transcript** must not travel in the clear at all. The key is one secret
///   the user can rotate; the evidence is the reason this app exists. So the analysis
///   request is refused before it is assembled, while the settings screen's connection
///   test — which carries no session data — may still run over `http://` and prove the
///   box answers.
///
/// `*.local` is **not** loopback: mDNS resolves inside the LAN, so treating it as local
/// would turn the exception into the rule.
enum TransportPolicy {
    /// `localhost`, `127.0.0.1`, `::1`. Nothing else.
    ///
    /// `URL.host` hands IPv6 literals back in brackets (`[::1]`), so they are normalised
    /// here rather than at each call site.
    static func isLoopback(_ host: String?) -> Bool {
        guard var name = host?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              !name.isEmpty else { return false }
        if name.hasPrefix("["), name.hasSuffix("]") {
            name = String(name.dropFirst().dropLast())
        }
        return name == "localhost" || name == "127.0.0.1" || name == "::1"
    }

    /// True when the transport protects what is on it: TLS, or going nowhere.
    static func isProtected(_ url: URL) -> Bool {
        url.scheme?.lowercased() == "https" || isLoopback(url.host)
    }

    /// May the `Authorization` / `x-api-key` header be attached to this URL?
    static func mayAttachCredentials(to url: URL) -> Bool {
        isProtected(url)
    }

    /// May a body containing a night's data leave for this URL at all?
    static func mayTransmitSessionData(to url: URL) -> Bool {
        isProtected(url)
    }

    /// What to call the endpoint in a message. Never the full URL — a path can carry a
    /// key in some setups, and an error is text that ends up on screen and in a log.
    static func hostDescription(_ url: URL) -> String {
        url.host ?? url.absoluteString
    }
}
