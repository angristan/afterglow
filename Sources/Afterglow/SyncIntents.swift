import AppIntents

struct StartSyncIntent: AppIntent {
    static let title: LocalizedStringResource = "Start Afterglow Sync"

    func perform() async throws -> some IntentResult {
        try await Session.shared.command(.start)
        return .result()
    }
}

struct StopSyncIntent: AppIntent {
    static let title: LocalizedStringResource = "Stop Afterglow Sync"

    func perform() async throws -> some IntentResult {
        try await Session.shared.command(.stop)
        return .result()
    }
}

struct ToggleSyncIntent: AppIntent {
    static let title: LocalizedStringResource = "Toggle Afterglow Sync"

    func perform() async throws -> some IntentResult {
        try await Session.shared.command(.toggle)
        return .result()
    }
}
