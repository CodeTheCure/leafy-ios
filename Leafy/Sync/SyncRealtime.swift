import Foundation
import OSLog
import Supabase

/// Listens for Realtime `postgres_changes` on `public.records` (RLS limits it to the person's own
/// rows) and asks for a pull. The payload is ciphertext and is ignored: the pull does the work.
@MainActor
final class SyncRealtime {
    private var channel: RealtimeChannelV2?
    private var listenTask: Task<Void, Never>?
    private var client: SupabaseClient?
    private let log = Logger(subsystem: "org.codethecure.leafy", category: "sync")

    var isListening: Bool { listenTask != nil }

    func start(client: SupabaseClient, userId: String, onChange: @escaping @MainActor () -> Void) {
        guard listenTask == nil else { return }
        self.client = client
        let channel = client.channel("leafy-records-\(userId)")
        let changes = channel.postgresChange(AnyAction.self, schema: "public", table: "records",
                                             filter: .eq("user_id", value: userId))
        self.channel = channel
        let log = self.log
        listenTask = Task { @MainActor [weak self] in
            do {
                try await channel.subscribeWithError()
            } catch {
                log.error("Realtime didn't connect: \(error.localizedDescription, privacy: .public)")
                // Let a later `start` try again.
                await self?.stop()
                return
            }
            for await _ in changes {
                guard !Task.isCancelled else { break }
                onChange()
            }
        }
    }

    func stop() async {
        listenTask?.cancel()
        listenTask = nil
        if let channel, let client {
            await client.removeChannel(channel)
        }
        channel = nil
        client = nil
    }
}
