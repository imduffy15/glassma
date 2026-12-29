import Foundation

/// What is known about the glasses right now, free of Meta SDK types so it can be tested anywhere.
public struct GlassesFacts: Equatable, Sendable {
    public enum Registration: Equatable, Sendable { case none, inProgress, done }

    public enum RegistrationProblem: Equatable, Sendable {
        case metaAIMissing, notAuthorized, offline
        case other(String)
    }

    public enum SessionProblem: Equatable, Sendable {
        /// The companion app isn't on the glasses, or didn't launch.
        case companionMissing
        case companionOutdated
        case notWorn, tooHot, lowBattery, appOutdated
        case other(String)
    }

    public var registration: Registration = .none
    public var registrationProblem: RegistrationProblem?
    public var isLinked = false
    public var needsFirmwareUpdate = false
    public var needsAppUpdate = false
    public var sessionStarted = false
    public var sessionProblem: SessionProblem?
    public var microphoneAllowed = false

    public init() {}
}

/// The one thing standing between the user and working glasses.
public enum GlassesSetupStep: Equatable, Sendable {
    case installMetaAI
    case pair
    case waitForMetaAI
    case enableDeveloperMode
    case goOnline
    case connectGlasses
    case updateFirmware
    case updateApp
    case installCompanion
    case updateCompanion
    case wearGlasses
    case coolDown
    case charge
    case connecting
    case allowMicrophone
    case ready
    case failed(String)

    public init(_ facts: GlassesFacts) {
        self = Self.current(facts)
    }

    private static func current(_ facts: GlassesFacts) -> GlassesSetupStep {
        guard facts.registration == .done else {
            switch facts.registrationProblem {
            case .metaAIMissing: return .installMetaAI
            case .notAuthorized: return .enableDeveloperMode
            case .offline: return .goOnline
            case .other(let message): return .failed(message)
            case nil: return facts.registration == .inProgress ? .waitForMetaAI : .pair
            }
        }
        if facts.sessionStarted { return facts.microphoneAllowed ? .ready : .allowMicrophone }
        if facts.needsAppUpdate { return .updateApp }
        if facts.needsFirmwareUpdate { return .updateFirmware }
        guard facts.isLinked else { return .connectGlasses }
        switch facts.sessionProblem {
        case .companionMissing: return .installCompanion
        case .companionOutdated: return .updateCompanion
        case .notWorn: return .wearGlasses
        case .tooHot: return .coolDown
        case .lowBattery: return .charge
        case .appOutdated: return .updateApp
        case .other(let message): return .failed(message)
        case nil: return .connecting
        }
    }

    /// The stages shown as a checklist: pair, connect, companion app, voice.
    public static let stageCount = 4

    /// Index of the stage this step belongs to; `stageCount` once everything is done.
    public var stage: Int {
        switch self {
        case .installMetaAI, .pair, .waitForMetaAI, .enableDeveloperMode, .goOnline: 0
        case .connectGlasses, .updateFirmware, .updateApp, .wearGlasses, .coolDown, .charge: 1
        case .installCompanion, .updateCompanion, .connecting, .failed: 2
        case .allowMicrophone: 3
        case .ready: Self.stageCount
        }
    }
}
