import XCTest
import GlassesKit
import GlassesKitMock

/// Runs the real manager and Meta SDK against simulated glasses.
@MainActor
final class GlassesSetupFlowTests: XCTestCase {
    private let simulated = SimulatedGlasses.shared
    private var manager: GlassesManager!

    override func setUp() async throws {
        UserDefaults.standard.removeObject(forKey: "glasses_auto_connect")
        simulated.needsCompanionUpdate = false
        simulated.needsFirmwareUpdate = false
        manager = GlassesManager()
    }

    override func tearDown() async throws {
        manager.disconnectGlasses()
        manager = nil // XCTest keeps the test case alive; a leftover manager would grab the next session.
        await simulated.remove()
    }

    private func waitFor(_ what: String, _ condition: () -> Bool) async throws {
        for _ in 0..<150 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTFail("Timed out waiting for \(what); step is \(manager.setupStep), problem \(String(describing: manager.sessionProblem))")
    }

    func testOutdatedCompanionIsDetectedThenRecoversWithoutATap() async throws {
        simulated.needsCompanionUpdate = true
        simulated.add()
        let setup = Task { await manager.keepTryingToConnect() }
        defer { setup.cancel() }
        try await waitFor("the companion step") { manager.setupStep == .updateCompanion }

        simulated.needsCompanionUpdate = false
        try await waitFor("the session") { manager.isActive }
    }

    func testConnectsByItselfWhenTheGlassesAppear() async throws {
        simulated.add()
        try await waitFor("the session") { manager.isActive }
    }

    func testDeadSessionDoesNotBlockTheNextAttempt() async throws {
        simulated.needsCompanionUpdate = true
        simulated.add()
        try await waitFor("the companion step") { manager.setupStep == .updateCompanion }
        simulated.needsCompanionUpdate = false
        manager.startSession()
        try await waitFor("the session") { manager.isActive }
    }

    func testOutdatedFirmwareIsDetected() async throws {
        simulated.needsFirmwareUpdate = true
        simulated.add()
        try await waitFor("the firmware step") { manager.setupStep == .updateFirmware }
    }
}
