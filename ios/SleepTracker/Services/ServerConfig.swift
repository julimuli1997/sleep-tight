import Foundation

/// The backend address, persisted only as a URL. Tokens never live in UserDefaults.
enum ServerConfig {
    private static let baseURLKey = "server.baseURL"
    static let defaultBaseURL = "http://127.0.0.1:3000"

    enum ValidationError: LocalizedError {
        case invalidURL
        case unsupportedScheme
        case insecureHost
        case unsupportedPath

        var errorDescription: String? {
            switch self {
            case .invalidURL:
                return "Enter a full server address, for example https://api.example.com."
            case .unsupportedScheme:
                return "The address must start with https://, or http:// for localhost."
            case .insecureHost:
                return "Plain http is only allowed for localhost, 127.0.0.1 or ::1. Use https."
            case .unsupportedPath:
                return "Use the server root. Only an optional /api path is accepted."
            }
        }
    }

    static var baseURL: URL {
        guard let stored = UserDefaults.standard.string(forKey: baseURLKey),
              let url = try? normalize(stored).get()
        else {
            return URL(string: defaultBaseURL) ?? URL(fileURLWithPath: "/")
        }
        return url
    }

    static var baseURLString: String { baseURL.absoluteString }

    /// Validates, normalises and only then stores. Throws a user-facing error.
    static func save(_ raw: String) throws {
        let url = try normalize(raw).get()
        UserDefaults.standard.set(url.absoluteString, forKey: baseURLKey)
    }

    static func validationMessage(for raw: String) -> String? {
        switch normalize(raw) {
        case .success:
            return nil
        case .failure(let error):
            return error.localizedDescription
        }
    }

    /// `/api/v1/<path>` on the configured root. Paths are the fixed constants in AuthAPI.
    static func authURL(_ path: String) -> URL {
        let base = baseURL
        guard var components = URLComponents(url: base, resolvingAgainstBaseURL: false) else {
            return base
        }
        let suffix = path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        components.path = "/api/v1" + (suffix.isEmpty ? "" : "/" + suffix)
        return components.url ?? base
    }

    static func normalize(_ raw: String) -> Result<URL, ValidationError> {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              let host = url.host,
              !host.isEmpty
        else {
            return .failure(.invalidURL)
        }

        switch scheme {
        case "https":
            break
        case "http":
            let loopback = host == "localhost" || host == "127.0.0.1" || host == "::1"
            guard loopback else { return .failure(.insecureHost) }
        default:
            return .failure(.unsupportedScheme)
        }

        guard url.user == nil, url.password == nil,
              url.query == nil, url.fragment == nil
        else {
            return .failure(.invalidURL)
        }

        let path = url.path
        guard path.isEmpty || path == "/" || path == "/api" || path == "/api/" else {
            return .failure(.unsupportedPath)
        }

        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return .failure(.invalidURL)
        }
        components.path = ""
        components.query = nil
        components.fragment = nil
        guard let normalized = components.url else { return .failure(.invalidURL) }
        return .success(normalized)
    }
}
