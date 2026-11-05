import Foundation

/// Stand-in for the real KeychainHelper, which is not part of this harness.
/// The Keychain is a device detail; what this harness proves is the HTTP layer.
enum KeychainHelper {
    nonisolated(unsafe) static var token: String?
    nonisolated(unsafe) static var apiURL: String?

    static func saveToken(_ token: String) { Self.token = token }
    static func loadToken() -> String? { token }
    static func deleteToken() { token = nil }
    static func saveAPIURL(_ url: String) { apiURL = url }
    static func loadAPIURL() -> String? { apiURL }
}
