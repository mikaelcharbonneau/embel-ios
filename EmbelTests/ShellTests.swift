import Foundation
import SwiftUI
import Testing
@testable import Embel

/// Moving to another workspace: what belonged to the last one goes.
@Suite("The shell and its workspace")
@MainActor
struct ShellWorkspaceTests {
    private let first = Workspace(id: "0f7c1a52-0000-4000-8000-00000000000a", name: "Harbor", role: "owner")
    private let second = Workspace(id: "0f7c1a52-0000-4000-8000-00000000000b", name: "Night Owl", role: "member")

    private func page(_ ids: String...) -> BrandPage {
        BrandPage(brands: ids.map(brand), next: nil)
    }

    private func brand(_ id: String) -> Brand {
        Brand(id: id, name: id, idea: nil, createdAt: nil, cursor: BrandCursor(createdAt: "", id: id))
    }

    @Test("The Library and Styles start over when the brands are read in another workspace, and only then")
    func switchedElsewhere() {
        let shell = ShellModel()
        // Opening the app: the first workspace it hears of is where it already was.
        shell.brands.show(page("a1"), in: first)
        #expect(shell.workspaceChanges == 0)
        // The database and the web app write ids in different cases.
        shell.brands.show(page("a1"), in: Workspace(id: first.id.uppercased(), name: "Harbor", role: "owner"))
        #expect(shell.workspaceChanges == 0)

        shell.open(brand("a1"))
        shell.brands.show(page("b1"), in: second)
        #expect(shell.workspaceChanges == 1)
        #expect(shell.brands.workspace == second)
        #expect(shell.brands.brands.map(\.id) == ["b1"])
        // The switch was made elsewhere: what the person has open here stays.
        #expect(shell.projectsPath.map(\.id) == ["a1"])
    }

    @Test("A move in Settings leaves nothing of the last workspace, and starts the Library and Styles over once")
    func moved() {
        let shell = ShellModel()
        shell.brands.show(page("a1", "a2"), in: first)
        shell.open(brand("a1"))
        shell.tab = .settings
        let requests = shell.newBrandRequests

        shell.moved(from: first.id.uppercased(), to: second)
        #expect(shell.workspaceChanges == 1)
        // The new name shows at once; the brands are being read.
        #expect(shell.brands.workspace == second)
        #expect(shell.brands.brands.isEmpty)
        #expect(shell.brands.status == .loading)
        #expect(shell.credits == nil)
        // The brand open in Projects and the one started from Home close; the person stays in Settings.
        #expect(shell.projectsPath.isEmpty)
        #expect(shell.newBrandRequests == requests + 1)
        #expect(shell.tab == .settings)

        shell.brands.show(page("b1"), in: second)
        #expect(shell.workspaceChanges == 1)
    }

    @Test("After leaving a workspace the server chooses the next one, which is no second change")
    func left() {
        let shell = ShellModel()
        shell.brands.show(page("a1"), in: first)
        shell.moved(from: first.id, to: nil)
        #expect(shell.brands.workspace == nil)
        #expect(shell.workspaceChanges == 1)
        shell.brands.show(page("b1"), in: second)
        #expect(shell.workspaceChanges == 1)
        #expect(shell.brands.workspace == second)
    }

    @Test("A move counts even before the app knew where it was")
    func movedBeforeReading() {
        let shell = ShellModel()
        shell.moved(from: first.id, to: second)
        #expect(shell.workspaceChanges == 1)
        shell.brands.show(page("b1"), in: second)
        #expect(shell.workspaceChanges == 1)
    }

    @Test("A move counts too when the app showed a workspace that was left on the website")
    func movedFromElsewhere() {
        let shell = ShellModel()
        shell.brands.show(page("c1"), in: Workspace(id: "0f7c1a52-0000-4000-8000-00000000000c", name: "Old Mill", role: "owner"))
        shell.open(brand("c1"))
        // Settings, which reads the workspaces itself, already knew better.
        shell.moved(from: first.id, to: second)
        #expect(shell.workspaceChanges == 1)
        #expect(shell.brands.workspace == second)
        #expect(shell.projectsPath.isEmpty)
    }

    @Test("A slow answer about a workspace the app has left by itself closes nothing that was opened since")
    func lateAnswer() {
        let shell = ShellModel()
        shell.brands.show(page("a1"), in: first)
        // The server moved the person at once, and a visit found out before the answer came.
        shell.brands.show(page("b1"), in: second)
        shell.open(brand("b1"))
        let requests = shell.newBrandRequests

        for new in [second, nil] {
            shell.moved(from: first.id, to: new)
            #expect(shell.projectsPath.map(\.id) == ["b1"])
            #expect(shell.brands.brands.map(\.id) == ["b1"])
            #expect(shell.newBrandRequests == requests)
            #expect(shell.workspaceChanges == 1)
        }
    }
}

@Suite("Styles list")
@MainActor
struct StylesModelTests {
    private func styles(_ names: String...) -> String {
        let rows = names.map {
            #"{"id": "\#($0)", "name": "\#($0)", "description": null, "status": "draft", "palette": [], "coverUrl": null, "updatedAt": "2026-12-01T10:00:00+00:00"}"#
        }
        return #"{"styles": [\#(rows.joined(separator: ","))]}"#
    }

    @Test("Styles on screen stay when they can't be read again, and the page says so until they can")
    func keepsStylesOnFailure() async {
        let server = StubServer(
            .noConnection, .json(styles("Quiet")), .noConnection, .cancelled, .json(styles("Loud", "Quiet"))
        )
        let api = server.api()
        let model = StylesModel()
        await model.reload(using: api)
        #expect(model.status == .failed)
        #expect(!model.refreshFailed)

        await model.reload(using: api)
        #expect(model.status == .loaded)
        await model.reload(using: api)
        #expect(model.styles.map(\.name) == ["Quiet"])
        #expect(model.status == .loaded)
        #expect(model.refreshFailed)

        // Leaving the page while it is read changes nothing: it is as old as it was.
        await model.reload(using: api)
        #expect(model.styles.map(\.name) == ["Quiet"])
        #expect(model.refreshFailed)
        await model.reload(using: api)
        #expect(model.styles.map(\.name) == ["Loud", "Quiet"])
        #expect(!model.refreshFailed)
    }

    @Test("The newest reading counts, so a style deleted meanwhile doesn't come back")
    func newestReading() async {
        let server = HeldServer()
        let api = server.api()
        let model = StylesModel()
        async let older: Void = model.reload(using: api)
        await server.arrived(1)
        async let newer: Void = model.reload(using: api)
        await server.answer(1, styles("Quiet"))
        await newer
        await server.answer(0, styles("Deleted", "Quiet"))
        await older
        #expect(model.styles.map(\.name) == ["Quiet"])
    }
}

#if os(iOS)
/// The iPad keeps the sections already opened alive behind the one on screen.
@Suite("Visits to a section", .serialized)
@MainActor
struct SectionVisitTests {
    @MainActor
    @Observable
    final class Visits {
        var shown = true
        var phase = ScenePhase.active
        var started = 0
        var stopped = 0
    }

    private struct Section: View {
        let visits: Visits

        var body: some View {
            Text("Library")
                .visitTask {
                    visits.started += 1
                    do { try await Task.sleep(for: .seconds(600)) } catch { visits.stopped += 1 }
                }
                .keptAlive(shown: visits.shown)
                .environment(\.scenePhase, visits.phase)
        }
    }

    private func settled(_ condition: () -> Bool) async -> Bool {
        for _ in 0..<500 {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return false
    }

    @Test("It is read on every visit and on return to the app, and the reading stops when it is left")
    func visits() async throws {
        let scene = try #require(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let visits = Visits()
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: Section(visits: visits))
        window.isHidden = false
        defer { window.isHidden = true }
        #expect(await settled { visits.started == 1 })

        visits.shown = false
        #expect(await settled { visits.stopped == 1 })
        visits.shown = true
        #expect(await settled { visits.started == 2 })

        // Behind a notification or Control Center the app is still there.
        visits.phase = .inactive
        try await Task.sleep(for: .milliseconds(300))
        #expect(visits.started == 2 && visits.stopped == 1)
        visits.phase = .background
        #expect(await settled { visits.stopped == 2 })
        visits.phase = .inactive
        #expect(await settled { visits.started == 3 })
        visits.phase = .active
        try await Task.sleep(for: .milliseconds(300))
        #expect(visits.started == 3)
    }
}
#endif
