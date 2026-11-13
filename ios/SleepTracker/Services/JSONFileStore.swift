import Foundation

/// Atomic JSON on disk, in one place.
///
/// `AnalysisStore` and `InsightsStore` each carried the same four methods: build the
/// directory, decode, encode + atomic write, delete. Atomic because a crash mid-write
/// leaves truncated JSON, and a truncated file is indistinguishable from "the user has
/// nothing" on the next launch.
enum JSONFileStore {
    static func load<T: Decodable>(_ type: T.Type, from url: URL) -> T? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    @discardableResult
    static func save<T: Encodable>(_ value: T, to url: URL) -> Bool {
        guard let data = try? JSONEncoder().encode(value) else { return false }
        do {
            try data.write(to: url, options: .atomic)
            return true
        } catch {
            return false
        }
    }

    static func delete(at url: URL?) {
        guard let url else { return }
        try? FileManager.default.removeItem(at: url)
    }
}
