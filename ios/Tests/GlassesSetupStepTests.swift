import Testing
@testable import GlassesKit

@Suite("Glasses setup")
struct GlassesSetupTests {
    private func step(_ change: (inout GlassesFacts) -> Void) -> GlassesSetupStep {
        var facts = GlassesFacts()
        change(&facts)
        return GlassesSetupStep(facts)
    }

    private func paired(_ change: (inout GlassesFacts) -> Void) -> GlassesSetupStep {
        step {
            $0.registration = .done
            $0.isLinked = true
            change(&$0)
        }
    }

    @Test func pairingProblemsComeFirst() {
        #expect(step { _ in } == .pair)
        #expect(step { $0.registration = .inProgress } == .waitForMetaAI)
        #expect(step { $0.registrationProblem = .metaAIMissing } == .installMetaAI)
        #expect(step { $0.registrationProblem = .notAuthorized } == .enableDeveloperMode)
    }

    @Test func missingCompanionIsToldApartFromAnOutdatedOne() {
        #expect(paired { $0.sessionProblem = .companionMissing } == .installCompanion)
        #expect(paired { $0.sessionProblem = .companionOutdated } == .updateCompanion)
    }

    @Test func blockersOnTheGlassesHideStaleSessionErrors() {
        #expect(paired { $0.isLinked = false; $0.sessionProblem = .companionMissing } == .connectGlasses)
        #expect(paired { $0.needsFirmwareUpdate = true; $0.sessionProblem = .companionMissing } == .updateFirmware)
    }

    @Test func finishesWithTheMicrophone() {
        #expect(paired { _ in } == .connecting)
        #expect(paired { $0.sessionStarted = true } == .allowMicrophone)
        #expect(paired { $0.sessionStarted = true; $0.microphoneAllowed = true } == .ready)
        #expect(GlassesSetupStep.ready.stage == GlassesSetupStep.stageCount)
    }
}
