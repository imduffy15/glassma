import Foundation
import MWDATCore
import MWDATInputs
import MWDATSpeech
import Observation
import OSLog

public struct GlassesDeviceInfo: Identifiable, Equatable, Sendable {
    public let identifier: DeviceIdentifier
    public var name: String
    public var modelLabel: String
    public var linkState: LinkState
    public var compatibility: Compatibility

    public var id: DeviceIdentifier { identifier }
    public var isConnected: Bool { linkState == .connected }
}

/// Something the wearer did.
public enum GlassesEvent: Equatable, Sendable {
    public enum Direction: Sendable { case forward, back, up, down }

    case tap
    case swipe(Direction)
    /// A finger sliding along the temple, reported in small steps.
    case slide(Direction)
    case capturePress
    case captureDoublePress
    case back
    case transcript(String, isFinal: Bool)
    /// "Hey Meta, start <app>".
    case launchedByVoice
}

/// Pairs with Meta AI glasses, keeps a session open, and reports gestures and speech.
@Observable
@MainActor
public final class GlassesManager {
    private static let logger = Logger(subsystem: "GlassesKit", category: "Glasses")

    public private(set) var registrationState: RegistrationState = .unavailable
    public private(set) var devices: [GlassesDeviceInfo] = []
    public var selectedDeviceId: DeviceIdentifier?
    public private(set) var sessionState: DeviceSessionState = .idle
    public private(set) var inputsAvailable: Bool = false
    public private(set) var isListeningForSpeech: Bool = false
    public private(set) var partialTranscript: String = ""
    public private(set) var lastFinalTranscript: String = ""
    public private(set) var microphonePermissionGranted: Bool = false
    public private(set) var voiceInvocationsActive: Bool = false
    public private(set) var lastError: String?
    public private(set) var registrationProblem: GlassesFacts.RegistrationProblem?
    public private(set) var sessionProblem: GlassesFacts.SessionProblem?

    /// What the user should do next, or `.ready`.
    public var setupStep: GlassesSetupStep {
        var facts = GlassesFacts()
        switch registrationState {
        case .registered: facts.registration = .done
        case .registering: facts.registration = .inProgress
        default: facts.registration = .none
        }
        facts.registrationProblem = registrationProblem
        facts.isLinked = primaryDevice?.isConnected == true
        facts.needsFirmwareUpdate = primaryDevice?.compatibility == .deviceUpdateRequired
        facts.needsAppUpdate = primaryDevice?.compatibility == .sdkUpdateRequired
        facts.sessionStarted = sessionState == .started || sessionState == .paused
        facts.sessionProblem = sessionProblem
        facts.microphoneAllowed = microphonePermissionGranted
        return GlassesSetupStep(facts)
    }

    /// Builds without Meta credentials only pair when Developer Mode is on in Meta AI.
    public static var needsDeveloperMode: Bool {
        let config = Bundle.main.object(forInfoDictionaryKey: "MWDAT") as? [String: Any]
        let appId = config?["MetaAppID"] as? String ?? ""
        return appId.isEmpty || appId == "0"
    }

    /// Off after the user disconnects by hand, so the glasses aren't grabbed back.
    private var connectsAutomatically: Bool {
        get { UserDefaults.standard.object(forKey: "glasses_auto_connect") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "glasses_auto_connect") }
    }


    public var onEvent: ((GlassesEvent) -> Void)?

    public var isActive: Bool { sessionState == .started || sessionState == .paused }
    public var isPaired: Bool { registrationState == .registered }

    public var primaryDevice: GlassesDeviceInfo? {
        if let selectedDeviceId, let found = devices.first(where: { $0.identifier == selectedDeviceId }) {
            return found
        }
        return devices.first(where: \.isConnected) ?? devices.first
    }

    @ObservationIgnored private let wearables: WearablesInterface?
    @ObservationIgnored private var registrationTask: Task<Void, Never>?
    @ObservationIgnored private var devicesTask: Task<Void, Never>?
    @ObservationIgnored private var linkListenerTokens: [DeviceIdentifier: AnyListenerToken] = [:]
    @ObservationIgnored private var compatListenerTokens: [DeviceIdentifier: AnyListenerToken] = [:]

    @ObservationIgnored private var deviceSession: DeviceSession?
    @ObservationIgnored private var sessionStateTask: Task<Void, Never>?
    @ObservationIgnored private var sessionErrorTask: Task<Void, Never>?
    @ObservationIgnored private var quickRetries = 0
    @ObservationIgnored private var sessionTimeoutTask: Task<Void, Never>?

    @ObservationIgnored private var inputsCapability: Inputs?
    @ObservationIgnored private var inputEventsTask: Task<Void, Never>?
    @ObservationIgnored private var inputTokens = ListenerTokenBag()

    @ObservationIgnored private var speechCapability: Speech?
    @ObservationIgnored private var speechTokens = ListenerTokenBag()

    @ObservationIgnored private var voiceInvocationsStream: VoiceInvocationsStream?
    @ObservationIgnored private var voiceInvocationToken: AnyListenerToken?
    @ObservationIgnored private var voiceInvocationErrorToken: AnyListenerToken?

    @ObservationIgnored private var dragAccumulator: Float = 0

    /// Configures the Meta SDK. If that fails the app keeps working, just without glasses:
    /// touching `Wearables.shared` after a failed `configure()` would crash.
    public init() {
        do {
            try Wearables.configure()
            wearables = Wearables.shared
        } catch .alreadyConfigured {
            wearables = Wearables.shared
        } catch {
            Self.logger.error("Meta SDK: \(error.localizedDescription, privacy: .public)")
            wearables = nil
            registrationProblem = .other("Glasses support couldn't start. Reopen the app to try again.")
        }
        registrationState = wearables?.registrationState ?? .unavailable
        startObserving()
    }

    private func startObserving() {
        guard wearables != nil else { return }
        registrationTask = Task { [weak self] in
            guard let wearables = self?.wearables else { return }
            for await state in wearables.registrationStateStream() {
                guard let self, !Task.isCancelled else { return }
                self.registrationState = state
                if state == .registered {
                    self.registrationProblem = nil
                    await self.refreshMicrophonePermission()
                    self.connectIfPossible()
                }
            }
        }

        devicesTask = Task { [weak self] in
            guard let wearables = self?.wearables else { return }
            for await deviceIds in wearables.devicesStream() {
                guard let self, !Task.isCancelled else { return }
                self.syncDevices(deviceIds)
            }
        }
    }

    private func syncDevices(_ deviceIds: [DeviceIdentifier]) {
        let activeSet = Set(deviceIds)
        for removed in linkListenerTokens.keys where !activeSet.contains(removed) {
            if let token = linkListenerTokens.removeValue(forKey: removed) {
                Task { await token.cancel() }
            }
            if let token = compatListenerTokens.removeValue(forKey: removed) {
                Task { await token.cancel() }
            }
        }

        var nextList: [GlassesDeviceInfo] = []
        for id in deviceIds {
            guard let dev = wearables?.deviceForIdentifier(id) else { continue }
            nextList.append(
                GlassesDeviceInfo(
                    identifier: id,
                    name: dev.nameOrId(),
                    modelLabel: dev.deviceType().rawValue,
                    linkState: dev.linkState,
                    compatibility: dev.compatibility()
                )
            )
            if linkListenerTokens[id] == nil {
                linkListenerTokens[id] = dev.addLinkStateListener { [weak self] _ in
                    Task { @MainActor [weak self] in
                        self?.updateDevice(id: id, from: dev)
                    }
                }
            }
            if compatListenerTokens[id] == nil {
                compatListenerTokens[id] = dev.addCompatibilityListener { [weak self] _ in
                    Task { @MainActor [weak self] in
                        self?.updateDevice(id: id, from: dev)
                    }
                }
            }
        }

        devices = nextList
        if selectedDeviceId == nil || !nextList.contains(where: { $0.identifier == selectedDeviceId }) {
            selectedDeviceId = nextList.first(where: \.isConnected)?.identifier ?? nextList.first?.identifier
        }
        connectIfPossible()

        if let firstConnected = nextList.first(where: \.isConnected)?.identifier, !voiceInvocationsActive {
            startVoiceInvocations(deviceIdentifier: firstConnected)
        }
    }

    private func updateDevice(id: DeviceIdentifier, from dev: Device) {
        if let idx = devices.firstIndex(where: { $0.identifier == id }) {
            devices[idx].linkState = dev.linkState
            devices[idx].compatibility = dev.compatibility()
            devices[idx].name = dev.nameOrId()
        }
        connectIfPossible()
    }

    // MARK: - Registration & URL Callbacks

    public func registerWithMetaAI() async {
        guard let wearables else { return }
        registrationProblem = nil
        connectsAutomatically = true
        do {
            try await wearables.startRegistration()
        } catch .alreadyRegistered {
            registrationState = .registered
            connectIfPossible()
        } catch {
            registrationProblem = switch error {
            case .metaAINotInstalled: .metaAIMissing
            case .networkUnavailable: .offline
            case .unauthorized, .configurationInvalid: .notAuthorized
            default: .other(error.localizedDescription)
            }
        }
    }

    public func unregisterFromMetaAI() async {
        guard let wearables else { return }
        disconnectGlasses()
        do {
            try await wearables.startUnregistration()
        } catch {
            lastError = error.localizedDescription
        }
    }

    public func handleIncomingURL(_ url: URL) {
        guard let wearables else { return }
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              components.queryItems?.contains(where: { $0.name == "metaWearablesAction" }) == true
        else { return }
        Task {
            do {
                _ = try await wearables.handleUrl(url)
            } catch {
                Self.logger.error("Meta AI callback failed: \(error.localizedDescription, privacy: .public)")
                self.registrationProblem = Self.needsDeveloperMode
                    ? .notAuthorized : .other("Meta AI didn't approve this app. Please try again.")
            }
        }
    }

    public func openFirmwareUpdate() {
        guard let wearables else { return }
        Task {
            do {
                try await wearables.openFirmwareUpdate()
            } catch {
                lastError = error.localizedDescription
            }
        }
    }

    public func openDATGlassesAppUpdate() {
        guard let wearables else { return }
        Task {
            do {
                try await wearables.openDATGlassesAppUpdate()
            } catch {
                lastError = error.localizedDescription
            }
        }
    }

    // MARK: - Microphone Permission

    public func refreshMicrophonePermission() async {
        guard let wearables else { return }
        do {
            let status = try await wearables.checkPermissionStatus(.microphone)
            microphonePermissionGranted = (status == .granted)
        } catch {
            Self.logger.debug("Mic permission check failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    public func requestMicrophonePermission() async -> Bool {
        guard let wearables else { return false }
        do {
            let status = try await wearables.requestPermission(.microphone)
            microphonePermissionGranted = (status == .granted)
            return microphonePermissionGranted
        } catch {
            lastError = "Couldn't ask for the microphone. \(error.localizedDescription)"
            return false
        }
    }

    // MARK: - DeviceSession Lifecycle

    /// Connects without being asked, whenever the glasses are around and nothing is in the way.
    /// Starting a session is also the only way to find out whether the companion app is installed.
    public func connectIfPossible() {
        guard connectsAutomatically, deviceSession == nil, registrationState == .registered,
              let device = primaryDevice, device.isConnected,
              device.compatibility != .deviceUpdateRequired, device.compatibility != .sdkUpdateRequired
        else { return }
        startSession()
    }

    /// Re-checks whatever blocks setup until cancelled, so finishing a step elsewhere (installing
    /// the companion app, putting the glasses on) moves setup along without another tap.
    public func keepTryingToConnect() async {
        connectsAutomatically = true
        while !Task.isCancelled {
            connectIfPossible()
            if sessionState == .started, !microphonePermissionGranted { await refreshMicrophonePermission() }
            try? await Task.sleep(for: .seconds(3))
        }
    }

    public func startSession() {
        guard let wearables else { return }
        guard deviceSession == nil else { return }
        lastError = nil
        connectsAutomatically = true

        let selector: DeviceSelector
        if let id = primaryDevice?.identifier {
            selector = SpecificDeviceSelector(device: id)
        } else {
            selector = AutoDeviceSelector(wearables: wearables)
        }

        do {
            let session = try wearables.createSession(deviceSelector: selector)
            deviceSession = session

            let states = session.stateStream()
            let errors = session.errorStream()

            sessionErrorTask?.cancel()
            sessionErrorTask = Task { [weak self] in
                for await error in errors {
                    guard let self, !Task.isCancelled else { return }
                    self.sessionFailed(error)
                }
            }

            sessionStateTask?.cancel()
            sessionStateTask = Task { [weak self] in
                for await state in states {
                    guard let self, !Task.isCancelled else { return }
                    self.sessionState = state
                    Self.logger.info("Glasses session state: \(state.description, privacy: .public)")
                    switch state {
                    case .started:
                        self.sessionTimeoutTask?.cancel()
                        self.sessionProblem = nil
                        self.quickRetries = 0
                        self.attachInputsIfNeeded(on: session)
                        await self.refreshMicrophonePermission()
                    case .stopped:
                        self.cleanupStoppedSession(session)
                    default:
                        break
                    }
                }
            }

            sessionTimeoutTask?.cancel()
            sessionTimeoutTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(20))
                guard let self, !Task.isCancelled, self.deviceSession === session else { return }
                self.closeSession()
                if self.sessionProblem == nil {
                    self.sessionProblem = .other("Your glasses didn't respond. Close and reopen them, then try again.")
                }
            }

            try session.start()
        } catch {
            // Let go of the dead session, or every later attempt would be ignored.
            closeSession()
            sessionFailed(error)
        }
    }

    private func sessionFailed(_ error: DeviceSessionError) {
        Self.logger.info("Glasses session: \(error.localizedDescription, privacy: .public)")
        switch error {
        case .dwaUnavailable: sessionProblem = .companionMissing
        case .datAppOnTheGlassesUpdateRequired: sessionProblem = .companionOutdated
        case .deviceNotWorn: sessionProblem = .notWorn
        case .thermalCritical, .thermalEmergency: sessionProblem = .tooHot
        case .batteryCritical, .peakPowerShutdown: sessionProblem = .lowBattery
        case .insufficientSDKVersion: sessionProblem = .appOutdated
        case .unexpectedError: sessionProblem = .other("Your glasses couldn't connect. Close and reopen them, then try again.")
        case .sessionAlreadyExists, .noEligibleDevice, .sessionAlreadyStopped: retrySoon()
        default: break // Warnings the user can't act on.
        }
    }

    /// For failures that clear by themselves, such as an earlier session still closing.
    private func retrySoon() {
        guard quickRetries < 5 else { return }
        quickRetries += 1
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            self?.connectIfPossible()
        }
    }

    /// Disconnects because the user asked to; stays that way until they connect again.
    public func disconnectGlasses() {
        connectsAutomatically = false
        closeSession()
    }

    private func closeSession() {
        sessionTimeoutTask?.cancel()
        guard let session = deviceSession else { return }
        detachSpeech(from: session)
        detachInputs(from: session)
        sessionStateTask?.cancel()
        sessionErrorTask?.cancel()
        sessionStateTask = nil
        sessionErrorTask = nil
        session.stop()
        deviceSession = nil
        sessionState = .stopped
        inputsAvailable = false
        isListeningForSpeech = false
    }

    private func cleanupStoppedSession(_ stopped: DeviceSession) {
        guard deviceSession === stopped else { return }
        sessionTimeoutTask?.cancel()
        inputEventsTask?.cancel()
        inputEventsTask = nil
        inputTokens.clear()
        speechTokens.clear()
        inputsCapability = nil
        speechCapability = nil
        deviceSession = nil
        inputsAvailable = false
        isListeningForSpeech = false
    }

    // MARK: - MWDATInputs (Temple Gestures & Capture Button)

    private func attachInputsIfNeeded(on session: DeviceSession) {
        guard inputsCapability == nil else { return }
        do {
            let config = InputsConfiguration(consumeBack: false)
            guard let inputs = try session.addInputs(configuration: config) else { return }
            inputsCapability = inputs
            inputsAvailable = true

            inputs.errorPublisher.listen { [weak self] err in
                Task { @MainActor [weak self] in
                    self?.inputsAvailable = false
                    self?.lastError = "Gestures stopped working: \(err.localizedDescription)"
                }
            }.store(in: inputTokens)

            let events = inputs.events
            inputEventsTask = Task { [weak self] in
                for await event in events {
                    guard let self, !Task.isCancelled else { return }
                    self.handleInputEvent(event)
                }
            }
        } catch {
            inputsAvailable = false
            Self.logger.info("MWDATInputs unavailable (\(error.localizedDescription, privacy: .public)); AVRCP remains active")
        }
    }

    private func detachInputs(from session: DeviceSession) {
        inputEventsTask?.cancel()
        inputEventsTask = nil
        inputTokens.clear()
        if inputsCapability != nil {
            try? session.removeInputs()
            inputsCapability = nil
        }
        inputsAvailable = false
    }

    private func handleInputEvent(_ event: InputEvent) {
        switch event {
        case .select:
            onEvent?(.tap)
        case .nav(let direction, _, _):
            switch direction {
            case .right:
                onEvent?(.swipe(.forward))
            case .left:
                onEvent?(.swipe(.back))
            case .up:
                onEvent?(.swipe(.up))
            case .down:
                onEvent?(.swipe(.down))
            }
        case .capture(let pressType, _, _):
            switch pressType {
            case .shortPress, .hold:
                onEvent?(.capturePress)
            case .doublePress:
                onEvent?(.captureDoublePress)
            }
        case .button:
            onEvent?(.capturePress)
        case .back:
            if isListeningForSpeech {
                stopVoiceListening()
            } else {
                onEvent?(.back)
            }
        case .drag(let action, _, _, let dx, _, _, _):
            switch action {
            case .down:
                dragAccumulator = 0
            case .move:
                dragAccumulator += dx
                if dragAccumulator >= 0.15 {
                    dragAccumulator = 0
                    onEvent?(.slide(.forward))
                } else if dragAccumulator <= -0.15 {
                    dragAccumulator = 0
                    onEvent?(.slide(.back))
                }
            case .up:
                dragAccumulator = 0
            }
        @unknown default:
            Self.logger.info("Ignoring unsupported input event")
        }
    }

    // MARK: - MWDATSpeech (On-Glasses Voice Commands)

    public func startVoiceListening() {
        guard let session = deviceSession, sessionState == .started else {
            lastError = "Connect your glasses to use voice control"
            return
        }

        if let existing = speechCapability {
            partialTranscript = ""
            lastError = nil
            existing.start()
            return
        }

        do {
            guard let speech = try session.addSpeech() else { return }
            speechCapability = speech
            partialTranscript = ""
            lastError = nil

            speech.statePublisher.listen { [weak self] state in
                Task { @MainActor [weak self] in
                    self?.isListeningForSpeech = (state == .starting || state == .started)
                }
            }.store(in: speechTokens)

            speech.errorPublisher.listen { [weak self] error in
                Task { @MainActor [weak self] in
                    self?.isListeningForSpeech = false
                    self?.lastError = "Voice stopped: \(error.localizedDescription)"
                }
            }.store(in: speechTokens)

            speech.transcriptionPublisher.listen { [weak self] result in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    if result.isFinal {
                        self.partialTranscript = ""
                        self.lastFinalTranscript = result.text
                        self.onEvent?(.transcript(result.text, isFinal: true))
                        speech.stop()
                    } else {
                        self.partialTranscript = result.text
                        self.onEvent?(.transcript(result.text, isFinal: false))
                    }
                }
            }.store(in: speechTokens)

            speech.start()
        } catch {
            lastError = "Voice isn't available: \(error.localizedDescription)"
        }
    }

    public func stopVoiceListening() {
        speechCapability?.stop()
        isListeningForSpeech = false
        partialTranscript = ""
    }

    private func detachSpeech(from session: DeviceSession) {
        speechCapability?.stop()
        speechTokens.clear()
        if speechCapability != nil {
            try? session.removeSpeech()
            speechCapability = nil
        }
        isListeningForSpeech = false
    }

    // MARK: - Voice Invocations ("Hey Meta, start GlassMA")

    private func startVoiceInvocations(deviceIdentifier: DeviceIdentifier) {
        guard let wearables else { return }
        do {
            let stream = try VoiceInvocationsStream(wearables: wearables)
            voiceInvocationsStream = stream
            voiceInvocationToken = stream.invocationsPublisher.listen { [weak self] invocation in
                guard let launch = invocation as? LaunchApp else { return }
                Task { @MainActor [weak self] in
                    self?.onEvent?(.launchedByVoice)
                    _ = await launch.responseHandle.sendSuccess(actionOutput: nil)
                }
            }
            voiceInvocationErrorToken = stream.errorPublisher.listen { [weak self] error in
                Task { @MainActor [weak self] in
                    Self.logger.debug("VoiceInvocation stream error: \(error.localizedDescription, privacy: .public)")
                    self?.voiceInvocationsActive = false
                }
            }
            try stream.start(deviceIdentifier: deviceIdentifier)
            voiceInvocationsActive = true
        } catch {
            voiceInvocationsActive = false
        }
    }

}
