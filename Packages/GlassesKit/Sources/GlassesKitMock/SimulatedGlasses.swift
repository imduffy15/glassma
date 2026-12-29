import GlassesKit
import MWDATMockDevice
import Observation

/// Pretend glasses, for development without hardware.
@Observable
@MainActor
public final class SimulatedGlasses {
    public static let shared = SimulatedGlasses()

    public private(set) var isPresent = false
    public private(set) var problem: String?
    @ObservationIgnored private var device: (any MockGlasses)?

    public var isWorn = false {
        didSet { isWorn ? device?.don() : device?.doff() }
    }
    /// Behaves like glasses whose companion app has to be updated before a session can start.
    public var needsCompanionUpdate = false {
        didSet { device?.services.setDATAppUpdateRequirementEnabled(needsCompanionUpdate) }
    }
    /// Takes effect when the glasses are next added.
    public var needsFirmwareUpdate = false

    public func add() {
        guard device == nil else { return }
        MockDeviceKit.shared.enable()
        do {
            let glasses = try MockDeviceKit.shared.pairGlasses(model: .rayBanMeta)
            glasses.services.setDATAppUpdateRequirementEnabled(needsCompanionUpdate)
            glasses.services.setFirmwareUpdateRequirementEnabled(needsFirmwareUpdate)
            device = glasses
            glasses.powerOn()
            glasses.unfold()
            isWorn = true
            isPresent = true
            problem = nil
        } catch {
            problem = error.localizedDescription
        }
    }

    public func remove() async {
        device?.powerOff()
        device = nil
        isPresent = false
        await MockDeviceKit.shared.disable()
    }

    public func perform(_ event: GlassesEvent) {
        guard let input = device?.services.input else { return }
        switch event {
        case .tap: input.select()
        case .swipe(.forward): input.navRight()
        case .swipe(.back): input.navLeft()
        case .swipe(.up): input.navUp()
        case .swipe(.down): input.navDown()
        case .back: input.back()
        case .capturePress: input.capture(pressType: .shortPress)
        case .captureDoublePress: input.capture(pressType: .doublePress)
        case .launchedByVoice: _ = device?.services.voiceInvocation.simulateLaunchAppAction()
        case .transcript(let text, let isFinal):
            device?.services.speech.simulateTranscription(text: text, isFinal: isFinal, confidence: 0.96)
        case .slide: break
        }
    }
}
