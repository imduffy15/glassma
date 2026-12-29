import Foundation
import MWDATCore
import MWDATInputs
import MWDATMockDevice
import MWDATSpeech
import Observation
import OSLog

struct GlassesDeviceInfo: Identifiable, Equatable, Sendable {
    let identifier: DeviceIdentifier
    var name: String
    var modelLabel: String
    var linkState: LinkState
    var compatibility: Compatibility

    var id: DeviceIdentifier { identifier }
    var isConnected: Bool { linkState == .connected }
}

enum GlassesAction: Sendable {
    case togglePlayPause
    case nextTrack
    case previousTrack
    case volumeStep(Int)
    case stopOrCancel
    case triggerVoiceListening
    case voiceTranscript(text: String, isFinal: Bool, confidence: Float)
    case voiceInvocationLaunched
}

/// Manages the full Meta Wearables Device Access Toolkit (DAT) 1.2.0 lifecycle on iOS
/// for Meta Ray-Ban Gen 2 glasses:
/// - `Wearables.configure()` & Meta AI registration/URL callbacks
/// - Live device discovery & link/compatibility monitoring
/// - `DeviceSession` lifecycle with `MWDATInputs` (temple gestures & capture button)
/// - `MWDATSpeech` on-glasses speech recognition for Music Assistant voice commands
/// - `VoiceInvocationsStream` ("Hey Meta, start GlassMA")
/// - Debug `MockDeviceKit` simulator for hardware-free testing
@Observable
@MainActor
final class WearablesManager {
    private static let logger = Logger(subsystem: "ie.ianduffy.glassma", category: "Wearables")

    var registrationState: RegistrationState = .unavailable
    var devices: [GlassesDeviceInfo] = []
    var selectedDeviceId: DeviceIdentifier?
    var sessionState: DeviceSessionState = .idle
    var inputsAvailable: Bool = false
    var isListeningForSpeech: Bool = false
    var partialTranscript: String = ""
    var lastFinalTranscript: String = ""
    var microphonePermissionGranted: Bool = false
    var voiceInvocationsActive: Bool = false
    var lastInputLabel: String?
    var lastError: String?
    var requiresFirmwareUpdate: Bool = false
    var requiresDATAppUpdate: Bool = false

    #if DEBUG
    var mockEnabled: Bool = false
    var mockDonned: Bool = false
    var mockFolded: Bool = false
    var mockStatusMessage: String?
    @ObservationIgnored private var mockGlasses: (any MockGlasses)?
    #endif

    var onAction: ((GlassesAction) -> Void)?

    var primaryDevice: GlassesDeviceInfo? {
        if let selectedDeviceId, let found = devices.first(where: { $0.identifier == selectedDeviceId }) {
            return found
        }
        return devices.first(where: \.isConnected) ?? devices.first
    }

    @ObservationIgnored private let wearables: WearablesInterface
    @ObservationIgnored private var registrationTask: Task<Void, Never>?
    @ObservationIgnored private var devicesTask: Task<Void, Never>?
    @ObservationIgnored private var linkListenerTokens: [DeviceIdentifier: AnyListenerToken] = [:]
    @ObservationIgnored private var compatListenerTokens: [DeviceIdentifier: AnyListenerToken] = [:]

    @ObservationIgnored private var deviceSession: DeviceSession?
    @ObservationIgnored private var sessionStateTask: Task<Void, Never>?
    @ObservationIgnored private var sessionErrorTask: Task<Void, Never>?

    @ObservationIgnored private var inputsCapability: Inputs?
    @ObservationIgnored private var inputEventsTask: Task<Void, Never>?
    @ObservationIgnored private var inputTokens = ListenerTokenBag()

    @ObservationIgnored private var speechCapability: Speech?
    @ObservationIgnored private var speechTokens = ListenerTokenBag()

    @ObservationIgnored private var voiceInvocationsStream: VoiceInvocationsStream?
    @ObservationIgnored private var voiceInvocationToken: AnyListenerToken?
    @ObservationIgnored private var voiceInvocationErrorToken: AnyListenerToken?

    @ObservationIgnored private var dragAccumulator: Float = 0

    init(wearables: WearablesInterface = Wearables.shared) {
        self.wearables = wearables
        self.registrationState = wearables.registrationState
        startObserving()
    }

    private func startObserving() {
        registrationTask = Task { [weak self] in
            guard let wearables = self?.wearables else { return }
            for await state in wearables.registrationStateStream() {
                guard let self, !Task.isCancelled else { return }
                self.registrationState = state
                if state == .registered {
                    await self.refreshMicrophonePermission()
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
            guard let dev = wearables.deviceForIdentifier(id) else { continue }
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
        requiresFirmwareUpdate = nextList.contains(where: { $0.compatibility == .deviceUpdateRequired })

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
        requiresFirmwareUpdate = devices.contains(where: { $0.compatibility == .deviceUpdateRequired })
    }

    // MARK: - Registration & URL Callbacks

    func registerWithMetaAI() async {
        guard registrationState != .registering else { return }
        lastError = nil
        do {
            try await wearables.startRegistration()
        } catch {
            lastError = error.localizedDescription
        }
    }

    func unregisterFromMetaAI() async {
        stopSession()
        do {
            try await wearables.startUnregistration()
        } catch {
            lastError = error.localizedDescription
        }
    }

    func handleIncomingURL(_ url: URL) {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              components.queryItems?.contains(where: { $0.name == "metaWearablesAction" }) == true
        else { return }
        Task {
            do {
                _ = try await wearables.handleUrl(url)
            } catch {
                self.lastError = "Meta AI callback failed: \(error.localizedDescription)"
            }
        }
    }

    func openFirmwareUpdate() {
        Task {
            do {
                try await wearables.openFirmwareUpdate()
            } catch {
                lastError = error.localizedDescription
            }
        }
    }

    func openDATGlassesAppUpdate() {
        Task {
            do {
                try await wearables.openDATGlassesAppUpdate()
            } catch {
                lastError = error.localizedDescription
            }
        }
    }

    // MARK: - Microphone Permission

    func refreshMicrophonePermission() async {
        do {
            let status = try await wearables.checkPermissionStatus(.microphone)
            microphonePermissionGranted = (status == .granted)
        } catch {
            Self.logger.debug("Mic permission check failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    func requestMicrophonePermission() async -> Bool {
        do {
            let status = try await wearables.requestPermission(.microphone)
            microphonePermissionGranted = (status == .granted)
            return microphonePermissionGranted
        } catch {
            lastError = "Glasses mic permission failed: \(error.localizedDescription)"
            return false
        }
    }

    // MARK: - DeviceSession Lifecycle

    func startSession() {
        if deviceSession != nil && sessionState != .stopped { return }
        lastError = nil
        requiresDATAppUpdate = false

        let selector: DeviceSelector
        if let selectedDeviceId {
            selector = SpecificDeviceSelector(device: selectedDeviceId)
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
                for await err in errors {
                    guard let self, !Task.isCancelled else { return }
                    if err == .datAppOnTheGlassesUpdateRequired {
                        self.requiresDATAppUpdate = true
                    }
                    self.lastError = err.localizedDescription
                }
            }

            sessionStateTask?.cancel()
            sessionStateTask = Task { [weak self] in
                for await state in states {
                    guard let self, !Task.isCancelled else { return }
                    self.sessionState = state
                    switch state {
                    case .started:
                        self.attachInputsIfNeeded(on: session)
                        await self.refreshMicrophonePermission()
                    case .stopped:
                        self.cleanupStoppedSession(session)
                    default:
                        break
                    }
                }
            }

            try session.start()
        } catch DeviceSessionError.datAppOnTheGlassesUpdateRequired {
            requiresDATAppUpdate = true
            lastError = DeviceSessionError.datAppOnTheGlassesUpdateRequired.localizedDescription
        } catch {
            lastError = "Session start failed: \(error.localizedDescription)"
        }
    }

    func stopSession() {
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
                    self?.lastError = "Temple Inputs: \(err.localizedDescription) (Bluetooth AVRCP still active)"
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
            lastInputLabel = "Temple Tap -> Play/Pause"
            onAction?(.togglePlayPause)
        case .nav(let direction, _, _):
            switch direction {
            case .right:
                lastInputLabel = "Swipe Forward -> Next Track"
                onAction?(.nextTrack)
            case .left:
                lastInputLabel = "Swipe Back -> Previous Track"
                onAction?(.previousTrack)
            case .up:
                lastInputLabel = "Nav Up -> Volume +5%"
                onAction?(.volumeStep(5))
            case .down:
                lastInputLabel = "Nav Down -> Volume -5%"
                onAction?(.volumeStep(-5))
            @unknown default:
                break
            }
        case .capture(let pressType, _, _):
            switch pressType {
            case .shortPress, .hold:
                lastInputLabel = "Capture Press -> Voice Command"
                onAction?(.triggerVoiceListening)
            case .doublePress:
                lastInputLabel = "Capture Double Press -> Next Track"
                onAction?(.nextTrack)
            @unknown default:
                break
            }
        case .button:
            lastInputLabel = "Action Button -> Voice Command"
            onAction?(.triggerVoiceListening)
        case .back:
            lastInputLabel = "Back -> Cancel / Stop"
            if isListeningForSpeech {
                stopVoiceListening()
            } else {
                onAction?(.stopOrCancel)
            }
        case .drag(let action, _, _, let dx, _, _, _):
            switch action {
            case .down:
                dragAccumulator = 0
            case .move:
                dragAccumulator += dx
                if dragAccumulator >= 0.15 {
                    dragAccumulator = 0
                    lastInputLabel = "Temple Drag -> Volume +3%"
                    onAction?(.volumeStep(3))
                } else if dragAccumulator <= -0.15 {
                    dragAccumulator = 0
                    lastInputLabel = "Temple Drag -> Volume -3%"
                    onAction?(.volumeStep(-3))
                }
            case .up, .cancel:
                dragAccumulator = 0
            @unknown default:
                dragAccumulator = 0
            }
        @unknown default:
            break
        }
    }

    // MARK: - MWDATSpeech (On-Glasses Voice Commands)

    func startVoiceListening() {
        guard let session = deviceSession, sessionState == .started else {
            lastError = "Connect a Ray-Ban session before using glasses voice control"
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
                    self?.lastError = "Glasses Speech: \(error.localizedDescription)"
                }
            }.store(in: speechTokens)

            speech.transcriptionPublisher.listen { [weak self] result in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    if result.isFinal {
                        self.partialTranscript = ""
                        self.lastFinalTranscript = result.text
                        self.onAction?(.voiceTranscript(text: result.text, isFinal: true, confidence: result.confidence))
                        speech.stop()
                    } else {
                        self.partialTranscript = result.text
                        self.onAction?(.voiceTranscript(text: result.text, isFinal: false, confidence: result.confidence))
                    }
                }
            }.store(in: speechTokens)

            speech.start()
        } catch {
            lastError = "Glasses Speech unavailable: \(error.localizedDescription)"
        }
    }

    func stopVoiceListening() {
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
        do {
            let stream = try VoiceInvocationsStream(wearables: wearables)
            voiceInvocationsStream = stream
            voiceInvocationToken = stream.invocationsPublisher.listen { [weak self] invocation in
                guard let launch = invocation as? LaunchApp else { return }
                Task { @MainActor [weak self] in
                    self?.onAction?(.voiceInvocationLaunched)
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

    // MARK: - Debug MockDeviceKit Simulator

    #if DEBUG
    func pairMockRayBanMeta() {
        let kit = MockDeviceKit.shared
        kit.enable()
        do {
            let device = try kit.pairGlasses(model: .rayBanMeta)
            device.powerOn()
            device.unfold()
            device.don()
            mockGlasses = device
            mockEnabled = true
            mockDonned = true
            mockFolded = false
            mockStatusMessage = "Mock Ray-Ban Meta paired, powered on & worn"
        } catch {
            mockStatusMessage = "Mock pair failed: \(error.localizedDescription)"
        }
    }

    func disableMockDevice() {
        mockGlasses?.doff()
        mockGlasses?.fold()
        mockGlasses?.powerOff()
        mockGlasses = nil
        MockDeviceKit.shared.disable()
        mockEnabled = false
        mockDonned = false
        mockFolded = false
        mockStatusMessage = "MockDeviceKit disabled"
    }

    func toggleMockDon() {
        guard let mockGlasses else { return }
        if mockDonned {
            mockGlasses.doff()
            mockDonned = false
            mockStatusMessage = "Simulated: Glasses taken off (doff)"
        } else {
            mockGlasses.don()
            mockDonned = true
            mockStatusMessage = "Simulated: Glasses put on (don)"
        }
    }

    func toggleMockFold() {
        guard let mockGlasses else { return }
        if mockFolded {
            mockGlasses.unfold()
            mockFolded = false
            mockStatusMessage = "Simulated: Temples unfolded"
        } else {
            mockGlasses.fold()
            mockFolded = true
            mockStatusMessage = "Simulated: Temples folded"
        }
    }

    func mockSelectTap() {
        mockGlasses?.services.input.select()
        mockStatusMessage = "Injected InputEvent.select"
    }

    func mockSwipeNext() {
        mockGlasses?.services.input.navRight()
        mockStatusMessage = "Injected InputEvent.nav(.right)"
    }

    func mockSwipePrevious() {
        mockGlasses?.services.input.navLeft()
        mockStatusMessage = "Injected InputEvent.nav(.left)"
    }

    func mockVolumeUp() {
        mockGlasses?.services.input.navUp()
        mockStatusMessage = "Injected InputEvent.nav(.up)"
    }

    func mockVolumeDown() {
        mockGlasses?.services.input.navDown()
        mockStatusMessage = "Injected InputEvent.nav(.down)"
    }

    func mockSpeechTranscript(_ text: String) {
        mockGlasses?.services.speech.simulateTranscription(text: text, isFinal: true, confidence: 0.96)
        mockStatusMessage = "Injected Speech: \"\(text)\""
    }

    func mockHeyMetaLaunch() {
        mockGlasses?.services.voiceInvocation.simulateLaunchAppAction()
        mockStatusMessage = "Injected Hey Meta LaunchApp"
    }
    #endif
}
