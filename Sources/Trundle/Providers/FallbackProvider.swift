import Foundation

/// Tries the primary source and falls back to the secondary on any failure,
/// labelling the result so the UI shows which source is in use and why.
struct FallbackProvider: UsageProvider {
    let primaryName: String
    let primary: UsageProvider
    let fallback: UsageProvider

    func fetch() async throws -> UsageSnapshot {
        do {
            return try await primary.fetch()
        } catch {
            var snapshot = try await fallback.fetch()
            let reason = (error as? UsageError)?.shortReason ?? "unavailable"
            snapshot.source += " (\(primaryName): \(reason))"
            snapshot.fallbackReason = error as? UsageError
            return snapshot
        }
    }
}
