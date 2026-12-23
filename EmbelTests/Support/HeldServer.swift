import Foundation
import Testing
@testable import Embel

/// Stands in for the web app when answers cross on their way: each request waits until the test
/// answers it, in whatever order the test chooses. Requests are counted from 0, as they arrive. One that
/// is never answered fails the test after a while, instead of holding up the run.
actor HeldServer {
    private var waiting: [CheckedContinuation<Data, any Error>?] = []

    private func respond(to request: URLRequest) async throws -> (Data, URLResponse) {
        let index = waiting.count
        let deadline = Task {
            try await Task.sleep(for: .seconds(10))
            giveUp(on: index)
        }
        defer { deadline.cancel() }
        let body = try await withCheckedThrowingContinuation { waiting.append($0) }
        let response = HTTPURLResponse(
            url: request.url ?? URL(fileURLWithPath: "/"), statusCode: 200, httpVersion: "HTTP/1.1", headerFields: nil
        )
        return (body, try #require(response))
    }

    private func giveUp(on index: Int) {
        guard let request = waiting[index] else { return }
        waiting[index] = nil
        Issue.record("Request \(index) was never answered")
        request.resume(throwing: URLError(.timedOut))
    }

    /// Returns once this many requests have arrived.
    func arrived(_ count: Int) async {
        for _ in 0..<1000 where waiting.count < count { try? await Task.sleep(for: .milliseconds(5)) }
        if waiting.count < count { Issue.record("Only \(waiting.count) of \(count) requests arrived") }
    }

    func answer(_ index: Int, _ text: String) async {
        await arrived(index + 1)
        guard waiting.indices.contains(index) else { return }
        waiting[index]?.resume(returning: Data(text.utf8))
        waiting[index] = nil
    }

    nonisolated func api() -> EmbelWebAPI {
        EmbelWebAPI(
            baseURL: URL(string: "https://embel.test")!,
            attestor: AppAttestor(
                defaults: UserDefaults(suiteName: "EmbelTests.\(UUID().uuidString)") ?? .standard, enabled: false
            ),
            transport: { request, _ in try await self.respond(to: request) },
            credentials: { ("token-1", "user-1") }
        )
    }
}
