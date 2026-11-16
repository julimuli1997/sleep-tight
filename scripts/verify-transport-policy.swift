import Foundation

/// Where a credential may go, and where a night may go.
///
/// The end-to-end transport harness (`scripts/verify-credential-transport.py`) proves what
/// actually leaves the phone. This one proves the classification underneath it, including
/// the case a live stub cannot reach: IPv6 literals arrive from `URL.host` in brackets
/// (`[::1]`), and an exception that misses them silently turns a LAN address into
/// "local".
///
///     swiftc -parse-as-library -O -o /tmp/verify-transport \
///       scripts/verify-transport-policy.swift \
///       ios/SleepTracker/Services/TransportPolicy.swift && /tmp/verify-transport
@main
struct VerifyTransportPolicy {
    static var failures = 0

    static func check(_ label: String, _ condition: Bool, _ detail: String = "") {
        if condition {
            print("PASS \(label)")
        } else {
            failures += 1
            print("FAIL \(label) \(detail)")
        }
    }

    static func url(_ string: String) -> URL {
        guard let url = URL(string: string) else {
            print("FAIL could not parse \(string)")
            failures += 1
            return URL(string: "https://invalid.example")!
        }
        return url
    }

    static func main() {
        // Loopback, all three spellings. `[::1]` is the one the network harness cannot
        // produce, and the one that matters if it ever leaks through.
        for (label, address) in [
            ("localhost", "http://localhost:11434/v1"),
            ("127.0.0.1", "http://127.0.0.1:11434/v1"),
            ("[::1]", "http://[::1]:11434/v1"),
            ("LOCALHOST upper", "http://LOCALHOST:11434/v1")
        ] {
            let target = url(address)
            check("loopback \(label) is loopback", TransportPolicy.isLoopback(target.host), "\(target.host ?? "nil")")
            check("loopback \(label) keeps the key", TransportPolicy.mayAttachCredentials(to: target))
            check("loopback \(label) may carry the night", TransportPolicy.mayTransmitSessionData(to: target))
        }

        // Everything that is not loopback and not TLS.
        for (label, address) in [
            ("LAN IPv4", "http://192.0.2.12:8804/v1"),
            ("plain hostname", "http://ollama.box:11434/v1"),
            ("mDNS .local", "http://studio.local:11434/v1"),
            ("10/8", "http://192.0.2.14:8000/v1"),
            ("public", "http://api.example.com/v1")
        ] {
            let target = url(address)
            check("cleartext \(label) is not loopback", !TransportPolicy.isLoopback(target.host))
            check("cleartext \(label) gets no key", !TransportPolicy.mayAttachCredentials(to: target))
            check("cleartext \(label) carries no night", !TransportPolicy.mayTransmitSessionData(to: target))
        }

        // TLS is protected wherever it points, and keeps the key.
        for (label, address) in [
            ("LAN https", "https://192.0.2.12:8805/v1"),
            ("public https", "https://api.openai.com/v1"),
            ("localhost https", "https://localhost:8443/v1")
        ] {
            let target = url(address)
            check("TLS \(label) keeps the key", TransportPolicy.mayAttachCredentials(to: target))
            check("TLS \(label) may carry the night", TransportPolicy.mayTransmitSessionData(to: target))
        }

        // A scheme-less base URL never becomes a URL at all — `ProviderClient` fails at
        // `badURL` before any header is chosen, which is failing closed. Asserted here so
        // nobody "helpfully" starts prepending a scheme later without noticing that the
        // prepended scheme decides whether the key rides along.
        check("scheme-less base URL cannot be built", URL(string: "192.0.2.12:8804/v1") == nil)

        // Whatever cannot be parsed cannot be vouched for either.
        for (label, address) in [
            ("ftp", "ftp://192.0.2.12/v1"),
            ("file", "file:///tmp/evil")
        ] {
            let target = url(address)
            check("\(label) gets no key", !TransportPolicy.mayAttachCredentials(to: target), address)
            check("\(label) carries no night", !TransportPolicy.mayTransmitSessionData(to: target), address)
        }

        // The host in a message is the host, never the path: a path can carry a key in
        // some setups, and these strings end up on screen and in a log.
        let withPath = url("http://192.0.2.12:8804/v1/secret-token-1234")
        check("message names the host only",
              TransportPolicy.hostDescription(withPath) == "192.0.2.12",
              TransportPolicy.hostDescription(withPath))
        check("message never carries the path",
              !TransportPolicy.hostDescription(withPath).contains("secret"),
              TransportPolicy.hostDescription(withPath))

        if failures == 0 {
            print("ALL PASS")
        } else {
            print("\(failures) FAILURE(S)")
            exit(1)
        }
    }
}
