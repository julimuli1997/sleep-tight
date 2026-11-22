#if os(iOS)
import ActivityKit
import Foundation

struct SleepRecordingActivity: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        let startedAt: Date?
        let deadline: Date
    }

    let sessionID: UUID
}
#endif