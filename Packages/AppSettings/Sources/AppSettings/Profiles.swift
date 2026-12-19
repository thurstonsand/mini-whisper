import Foundation
import ModelLibrary
import TranscriptCleanup

// MARK: - ProfileID

/// The lineup, in the order it is shown. Factory profiles are compiled in; Custom is the one the
/// user fills.
public enum ProfileID: String, CaseIterable, Codable, CodingKeyRepresentable, Hashable, Sendable {
  case everyday
  case offline
  case accurate
  case cerebras
  case custom
}

// MARK: - SpeechEngine

public enum SpeechEngine: String, CaseIterable, Codable, Hashable, Sendable {
  case parakeet
  case cohere
  /// ElevenLabs Scribe v2, the one engine that hears audio somewhere other than this Mac.
  case scribe

  // MARK: Public

  public var name: String {
    switch self {
    case .parakeet:
      "Parakeet TDT v2"
    case .cohere:
      "Cohere Transcribe 2"
    case .scribe:
      "ElevenLabs Scribe v2"
    }
  }

  /// Whether recognition accepts dictionary biasing (CTC sidecar for Parakeet, keyterms for
  /// Scribe).
  public var supportsBoost: Bool {
    switch self {
    case .parakeet,
         .scribe:
      true
    case .cohere:
      false
    }
  }

  public var isHosted: Bool {
    self == .scribe
  }

  /// What the engine reads from the library. Every engine runs the gate first.
  public var assets: [ModelAsset] {
    switch self {
    case .parakeet:
      [.gate, .parakeet]
    case .cohere:
      [.gate, .cohere]
    case .scribe:
      [.gate]
    }
  }
}

// MARK: - ScreenContextMode

/// What a profile's cleanup pass is shown of the screen around the target. Text is read from the
/// target itself — its tmux pane, else its window's Accessibility tree, else Vision's reading of
/// a screenshot — and Screenshot sends the window's image instead, which only a model that reads
/// images can use.
public enum ScreenContextMode: String, CaseIterable, Codable, Sendable {
  case off
  case text
  case screenshot

  // MARK: Public

  /// Every profile's, until the user picks another.
  public static let profileDefault = ScreenContextMode.text

  public var title: String {
    switch self {
    case .off:
      "Off"
    case .text:
      "Text"
    case .screenshot:
      "Screenshot"
    }
  }
}

// MARK: - CredentialProvider

/// A known hosted service whose host maps to one app-wide Keychain account.
public enum CredentialProvider: String, CaseIterable, Equatable, Hashable, Sendable {
  case elevenlabs
  case google
  case cerebras
  case anthropic

  // MARK: Lifecycle

  public init?(host: String) {
    switch host.lowercased() {
    case "api.elevenlabs.io":
      self = .elevenlabs
    case "generativelanguage.googleapis.com":
      self = .google
    case "api.cerebras.ai":
      self = .cerebras
    case "api.anthropic.com":
      self = .anthropic
    default:
      return nil
    }
  }

  // MARK: Public

  public var displayName: String {
    switch self {
    case .elevenlabs:
      "ElevenLabs"
    case .google:
      "Google"
    case .cerebras:
      "Cerebras"
    case .anthropic:
      "Anthropic"
    }
  }

  /// The key as a sentence names it: "Needs an Anthropic key".
  public var keyPhrase: String {
    switch self {
    case .elevenlabs:
      "an ElevenLabs key"
    case .google:
      "a Google key"
    case .cerebras:
      "a Cerebras key"
    case .anthropic:
      "an Anthropic key"
    }
  }

  public var keyPrompt: String {
    switch self {
    case .elevenlabs:
      "sk_…"
    case .google:
      "AIza…"
    case .cerebras:
      "csk-…"
    case .anthropic:
      "sk-ant-…"
    }
  }

  public var keysURL: URL {
    switch self {
    case .elevenlabs:
      URL(string: "https://elevenlabs.io/app/settings/api-keys")!
    case .google:
      URL(string: "https://aistudio.google.com/apikey")!
    case .cerebras:
      URL(string: "https://cloud.cerebras.ai")!
    case .anthropic:
      URL(string: "https://console.anthropic.com/settings/keys")!
    }
  }
}

// MARK: - CredentialService

/// Which service a key belongs to: one of the known providers or an arbitrary endpoint host.
public enum CredentialService: Hashable, Sendable {
  case provider(CredentialProvider)
  case host(String)
}

// MARK: - Credential

/// One app-wide Keychain item, resolved from an endpoint's host so every profile reaching the same
/// service shares one key.
public struct Credential: Hashable, Sendable {
  // MARK: Lifecycle

  public init(service: CredentialService) {
    switch service {
    case .provider:
      self.service = service
    case let .host(host):
      let normalized = host.lowercased()
      self.service = CredentialProvider(host: normalized).map(CredentialService.provider)
        ?? .host(normalized)
    }
  }

  public init(_ provider: CredentialProvider) {
    service = .provider(provider)
  }

  public init(endpoint: URL) {
    let rawHost = endpoint.host()?.lowercased() ?? ""
    if let provider = CredentialProvider(host: rawHost) {
      service = .provider(provider)
    } else if !rawHost.isEmpty {
      service = .host(rawHost)
    } else {
      service = .host(endpoint.absoluteString.lowercased())
    }
  }

  // MARK: Public

  public let service: CredentialService

  public var provider: CredentialProvider? {
    if case let .provider(provider) = service {
      return provider
    }
    return nil
  }

  public var host: String? {
    if case let .host(host) = service {
      return host
    }
    return nil
  }

  public var account: String {
    switch service {
    case let .provider(provider):
      "credential.\(provider.rawValue)"
    case let .host(host):
      "credential.\(host)"
    }
  }

  public var displayName: String {
    switch service {
    case let .provider(provider):
      provider.displayName
    case let .host(host):
      host
    }
  }

  public var keyPhrase: String {
    provider?.keyPhrase ?? "an API key"
  }

  public var keyPrompt: String {
    provider?.keyPrompt ?? "Paste your key"
  }

  public var keysURL: URL? {
    provider?.keysURL
  }

  /// Only known public services require a key; a self-hosted or local gateway may accept none.
  public var isKeyOptional: Bool {
    provider == nil
  }
}

// MARK: - EndpointLeg

/// A cleanup pass over an OpenAI-compatible endpoint. Endpoint and model are optional because an
/// unfinished Custom profile is a real state; a factory profile always has both.
public struct EndpointLeg: Equatable, Sendable {
  // MARK: Public

  public let endpoint: URL?
  public let model: String?
  public let credential: Credential?

  public var reasoningLevels: [ReasoningEffort] {
    // Google translates `none` to MINIMAL, which Hydrogen rejects. Proxies may map it differently.
    if credential == Credential(.google), model == ProfileSettings.hydrogen {
      return [.modelDecides, .low, .medium, .high]
    }
    return ReasoningEffort.levels(for: endpoint)
  }

  public var reasoningEffort: ReasoningEffort {
    requestedEffort == .off && !reasoningLevels.contains(.off) ? .low : requestedEffort
  }

  // MARK: Internal

  let requestedEffort: ReasoningEffort
}

// MARK: - CleanupLeg

public enum CleanupLeg: Equatable, Sendable {
  case none
  case endpoint(EndpointLeg)
  /// S1-mini on this Mac. It takes no instructions, so nothing about it is configurable.
  case local
}

// MARK: - FactoryEndpoint

/// What a factory profile's endpoint leg is before the user touches it.
public struct FactoryEndpoint: Equatable, Sendable {
  public let endpoint: URL
  public let model: String
  public let reasoningEffort: ReasoningEffort
  public let provider: CredentialProvider
}

// MARK: - Profile

/// A whole dictation stack, resolved: the factory definition with the user's overrides applied,
/// or Custom as the user filled it.
public struct Profile: Equatable, Identifiable, Sendable {
  public let id: ProfileID
  public let name: String
  /// The tradeoff, in one line and without numbers: measurements rot faster than the copy.
  public let tagline: String
  public let symbol: String
  public let engine: SpeechEngine
  /// The key a hosted engine sends audio with. Nil for an engine that runs on this Mac.
  public let engineCredential: Credential?
  /// Whether recognition itself is biased toward the dictionary. Off wherever an LLM reads the
  /// DICTIONARY block, because there the sidecar only adds traps.
  public let boostsVocabulary: Bool
  public let cleanup: CleanupLeg
  /// The endpoint the pane edits. Custom keeps its own while its cleanup is off, so turning it
  /// back on is one toggle rather than a form to fill again. Nil where cleanup runs on this Mac.
  public let endpointLeg: EndpointLeg?
  /// The endpoint a factory profile ships with. Nil for Custom, which has no defaults to return
  /// to, and for Offline, which has no endpoint at all.
  public let factory: FactoryEndpoint?
  /// Which of a factory profile's fields the user changed. Each one resets on its own.
  public let isEndpointOverridden: Bool
  public let isModelOverridden: Bool

  public var isCustom: Bool {
    id == .custom
  }

  /// Every key the profile needs, engine first, deduplicated when both legs share a host.
  public var credentials: [Credential] {
    var result: [Credential] = []
    if let engineCredential {
      result.append(engineCredential)
    }
    if case let .endpoint(leg) = cleanup, let credential = leg.credential,
       !result.contains(credential)
    {
      result.append(credential)
    }
    return result
  }

  /// Every model the profile needs on disk.
  public var assets: [ModelAsset] {
    cleanup == .local ? engine.assets + [.s1Mini] : engine.assets
  }

  /// Whether the profile's dictations read the dictionary anywhere at all. S1-mini has no prompt
  /// surface, so a local leg reads nothing.
  public var usesVocabulary: Bool {
    if boostsVocabulary {
      return true
    }
    if case .endpoint = cleanup {
      return true
    }
    return false
  }
}

// MARK: - EndpointOverride

/// A factory profile's edits, stored as a delta so a later factory change reaches every field the
/// user never touched.
public struct EndpointOverride: Codable, Equatable, Sendable {
  // MARK: Lifecycle

  public init(endpoint: URL?, model: String?) {
    self.endpoint = endpoint
    self.model = model
  }

  // MARK: Public

  public var endpoint: URL?
  public var model: String?
}

// MARK: - CustomProfileSettings

public struct CustomProfileSettings: Codable, Equatable, Sendable {
  // MARK: Lifecycle

  public init(
    engine: SpeechEngine = .parakeet, speech: EndpointOverride? = nil,
    cleanupEnabled: Bool, endpoint: URL?, model: String?, boostsVocabulary: Bool,
  ) {
    self.engine = engine
    self.speech = speech
    self.cleanupEnabled = cleanupEnabled
    self.endpoint = endpoint
    self.model = model
    self.boostsVocabulary = boostsVocabulary
  }

  public init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    engine = try container.decodeIfPresent(SpeechEngine.self, forKey: .engine) ?? .parakeet
    speech = try container.decodeIfPresent(EndpointOverride.self, forKey: .speech)
    cleanupEnabled = try container.decodeIfPresent(Bool.self, forKey: .cleanupEnabled) ?? false
    endpoint = try container.decodeIfPresent(URL.self, forKey: .endpoint)
    model = try container.decodeIfPresent(String.self, forKey: .model)
    boostsVocabulary = try container.decodeIfPresent(Bool.self, forKey: .boostsVocabulary) ?? true
  }

  // MARK: Public

  /// With cleanup off, nothing reads the DICTIONARY block, so the sidecar is the whole vocabulary
  /// story and starts on.
  public static let defaults = CustomProfileSettings(
    engine: .parakeet, speech: nil, cleanupEnabled: false, endpoint: nil, model: nil,
    boostsVocabulary: true,
  )

  public var engine: SpeechEngine
  public var speech: EndpointOverride?
  public var cleanupEnabled: Bool
  public var endpoint: URL?
  public var model: String?
  public var boostsVocabulary: Bool

  // MARK: Private

  private enum CodingKeys: String, CodingKey {
    case engine
    case speech
    case cleanupEnabled
    case endpoint
    case model
    case boostsVocabulary
  }
}

// MARK: - ProfileSettings

/// Which profile is active and what the user changed. Factory definitions never reach the file.
public struct ProfileSettings: Codable, Equatable, Sendable {
  // MARK: Lifecycle

  public init(
    active: ProfileID, overrides: [ProfileID: EndpointOverride], custom: CustomProfileSettings,
  ) {
    self.active = active
    self.overrides = overrides
    self.custom = custom
  }

  // MARK: Public

  public static let defaults = ProfileSettings(active: .everyday, overrides: [:], custom: .defaults)

  public private(set) var overrides: [ProfileID: EndpointOverride]
  public var custom: CustomProfileSettings
  /// Each profile's reasoning effort, where the user chose one other than the profile's own:
  /// the factory's for a factory profile, letting the model decide for Custom.
  public private(set) var reasoning: [ProfileID: ReasoningEffort] = [:]
  /// Each profile's Expanded context, where the user chose one other than the default.
  public private(set) var screenContext: [ProfileID: ScreenContextMode] = [:]
  /// Set until the user answers a profile upgrade question.
  public private(set) var retirement: ProfileRetirement?
  /// A legacy `scribeOverride` decoded from an older settings file, held in memory until startup
  /// Keychain migration carries it into `ScribeRetirement` (if active on Most accurate).
  public private(set) var legacyScribeOverride: EndpointOverride?

  public var active: ProfileID {
    didSet {
      if active != oldValue {
        retirement = nil
      }
    }
  }

  public var haikuRetirement: HaikuRetirement? {
    if case let .haiku(retired) = retirement {
      return retired
    }
    return nil
  }

  public var scribeRetirement: ScribeRetirement? {
    if case let .scribe(retired) = retirement {
      return retired
    }
    return nil
  }

  public var lineup: [Profile] {
    ProfileID.allCases.map(profile)
  }

  public var activeProfile: Profile {
    profile(active)
  }

  public var hasCustomSetup: Bool {
    custom != .defaults || reasoning[.custom] != nil || screenContext[.custom] != nil
  }

  public func profile(_ id: ProfileID) -> Profile {
    let definition = Self.definition(id)
    if definition.cleansLocally {
      return Profile(
        id: id, name: definition.name, tagline: definition.tagline, symbol: definition.symbol,
        engine: definition.engine, engineCredential: nil, boostsVocabulary: true,
        cleanup: .local, endpointLeg: nil, factory: nil, isEndpointOverridden: false,
        isModelOverridden: false,
      )
    }
    guard let factory = definition.factory else {
      let leg = EndpointLeg(
        endpoint: custom.endpoint, model: custom.model,
        credential: custom.endpoint.map(Credential.init(endpoint:)),
        requestedEffort: reasoning[id] ?? ownReasoningEffort(id),
      )
      let engineCredential: Credential? =
        if custom.engine.isHosted {
          custom.speech?.endpoint.map(Credential.init(endpoint:)) ?? Credential(.elevenlabs)
        } else {
          nil
        }
      return Profile(
        id: id, name: definition.name, tagline: definition.tagline, symbol: definition.symbol,
        engine: custom.engine, engineCredential: engineCredential,
        boostsVocabulary: custom.engine.supportsBoost && custom.boostsVocabulary,
        cleanup: custom.cleanupEnabled ? .endpoint(leg) : .none, endpointLeg: leg,
        factory: nil, isEndpointOverridden: false, isModelOverridden: false,
      )
    }
    let override = overrides[id]
    let resolvedEndpoint = override?.endpoint ?? factory.endpoint
    let leg = EndpointLeg(
      endpoint: resolvedEndpoint, model: override?.model ?? factory.model,
      credential: Credential(endpoint: resolvedEndpoint),
      requestedEffort: reasoning[id] ?? ownReasoningEffort(id),
    )
    let engineCredential: Credential? =
      if let provider = definition.engineProvider {
        Credential(provider)
      } else {
        nil
      }
    return Profile(
      id: id, name: definition.name, tagline: definition.tagline, symbol: definition.symbol,
      engine: definition.engine,
      engineCredential: engineCredential,
      boostsVocabulary: false, cleanup: .endpoint(leg), endpointLeg: leg,
      factory: factory, isEndpointOverridden: override?.endpoint != nil,
      isModelOverridden: override?.model != nil,
    )
  }

  /// A factory profile keeps only the fields that differ from its definition, so writing the
  /// defaults back is the same as never having changed them.
  public mutating func setEndpoint(_ endpoint: URL, for id: ProfileID) {
    guard let factory = Self.definition(id).factory else {
      precondition(id == .custom, "\(id) has no endpoint to set")
      custom.endpoint = endpoint
      return
    }
    updateOverride(id) { $0.endpoint = endpoint == factory.endpoint ? nil : endpoint }
  }

  public mutating func setModel(_ model: String, for id: ProfileID) {
    guard let factory = Self.definition(id).factory else {
      precondition(id == .custom, "\(id) has no model to set")
      custom.model = model
      return
    }
    updateOverride(id) { $0.model = model == factory.model ? nil : model }
  }

  /// Like an override, kept only while it differs from what the profile would use without it.
  public mutating func setReasoningEffort(_ effort: ReasoningEffort, for id: ProfileID) {
    reasoning[id] = effort == ownReasoningEffort(id) ? nil : effort
  }

  public func screenContextMode(for id: ProfileID) -> ScreenContextMode {
    screenContext[id] ?? .profileDefault
  }

  public mutating func setScreenContextMode(_ mode: ScreenContextMode, for id: ProfileID) {
    screenContext[id] = mode == .profileDefault ? nil : mode
  }

  /// Recorded once when Keychain migration finds legacy `profile.accurate.elevenlabs` while Most
  /// accurate is active.
  public mutating func noteLegacyAccurateScribe() {
    guard active == .accurate, retirement == nil || retirement == .hydrogen else {
      legacyScribeOverride = nil
      return
    }
    retirement = .scribe(ScribeRetirement(speech: legacyScribeOverride))
    legacyScribeOverride = nil
  }

  /// Copy the active stack and restore only the parts the upgrade replaced. The caller selects
  /// Custom through the normal profile picker path so the engine and model listing follow it.
  public mutating func keepRetiredInCustom() {
    let source = activeProfile
    guard let retirement, let leg = source.endpointLeg else {
      preconditionFailure("No retired profile is waiting to be kept")
    }
    var setup = CustomProfileSettings(
      engine: source.engine, cleanupEnabled: true, endpoint: leg.endpoint,
      model: leg.model, boostsVocabulary: source.boostsVocabulary,
    )
    var effort = leg.reasoningEffort
    var context = screenContextMode(for: active)
    switch retirement {
    case .hydrogen:
      setup.model = Self.hydrogen
      if effort == .off { effort = .low }
    case let .haiku(previous):
      setup.endpoint = previous.endpoint
      setup.model = previous.model
      effort = previous.reasoningEffort
      context = .screenshot
    case let .scribe(previous):
      setup.engine = .scribe
      setup.speech = previous.speech
      setup.boostsVocabulary = true
    }
    custom = setup
    setReasoningEffort(effort, for: .custom)
    setScreenContextMode(context, for: .custom)
    finishRetirement()
  }

  public mutating func finishRetirement() {
    precondition(retirement != nil, "No profile upgrade pending")
    retirement = nil
  }

  // MARK: Fileprivate

  fileprivate static let hydrogen = "gemini-4-hydrogen"

  // MARK: Private

  private struct Definition {
    let name: String
    let tagline: String
    let symbol: String
    var engine = SpeechEngine.parakeet
    var engineProvider: CredentialProvider?
    var cleansLocally = false
    var factory: FactoryEndpoint?
  }

  private static let gemini = FactoryEndpoint(
    endpoint: URL(string: "https://generativelanguage.googleapis.com/v1beta/openai")!,
    model: "gemini-helium", reasoningEffort: .off, provider: .google,
  )

  private static func definition(_ id: ProfileID) -> Definition {
    switch id {
    case .everyday:
      Definition(
        name: "Everyday",
        tagline: "Speech stays on this Mac; transcripts go to Google for cleanup.",
        symbol: "sparkles",
        factory: gemini,
      )
    case .offline:
      Definition(
        name: "Offline",
        tagline: "Nothing leaves this Mac. Lighter cleanup, recognition tuned to your words.",
        symbol: "lock.laptopcomputer", cleansLocally: true,
      )
    case .accurate:
      Definition(
        name: "Most accurate",
        tagline: "The fewest mistakes. Speech stays on this Mac; transcripts go to Google.",
        symbol: "scope", engine: .cohere,
        factory: gemini,
      )
    case .cerebras:
      Definition(
        name: "Fastest cleanup",
        tagline: "The quickest cleanup measured, at some cost to accuracy.",
        symbol: "bolt",
        factory: FactoryEndpoint(
          endpoint: URL(string: "https://api.cerebras.ai/v1")!, model: "qwen-3.8-27b",
          reasoningEffort: .low, provider: .cerebras,
        ),
      )
    case .custom:
      Definition(
        name: "Custom", tagline: "Any OpenAI-compatible endpoint, or no cleanup at all.",
        symbol: "slider.horizontal.3",
      )
    }
  }

  /// The factory's level was measured on the factory's model; a model the user picked may not
  /// reason at all, so it starts from letting the model decide.
  private func ownReasoningEffort(_ id: ProfileID) -> ReasoningEffort {
    guard let factory = Self.definition(id).factory, overrides[id]?.model == nil else {
      return .modelDecides
    }
    return factory.reasoningEffort
  }

  private mutating func updateOverride(_ id: ProfileID, _ edit: (inout EndpointOverride) -> Void) {
    var override = overrides[id] ?? EndpointOverride(endpoint: nil, model: nil)
    edit(&override)
    overrides[id] = override.endpoint == nil && override.model == nil ? nil : override
  }
}

// MARK: Codable

extension ProfileSettings {
  private static let heliumRevision = 1
  private static let factoryRevision = heliumRevision

  private enum CodingKeys: String, CodingKey {
    case active
    case factoryRevision
    case overrides
    case custom
    case scribeOverride
    case reasoning
    case screenContext
    case retirement
    case haikuRetirement
  }

  public init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    var overrides = try container.decodeIfPresent(
      [String: EndpointOverride].self, forKey: .overrides,
    ) ?? [:]
    var reasoning = try container.decodeIfPresent(
      [String: ReasoningEffort].self, forKey: .reasoning,
    ) ?? [:]
    let haikuOverride = overrides.removeValue(forKey: HaikuRetirement.profileID)
    let haikuReasoning = reasoning.removeValue(forKey: HaikuRetirement.profileID)
    self.overrides = try Self.keyedByProfile(overrides, forKey: .overrides, in: container)
    self.reasoning = try Self.keyedByProfile(reasoning, forKey: .reasoning, in: container)
    screenContext = try container.decodeIfPresent(
      [ProfileID: ScreenContextMode].self, forKey: .screenContext,
    ) ?? [:]
    custom = try container.decodeIfPresent(CustomProfileSettings.self, forKey: .custom)
      ?? .defaults
    legacyScribeOverride = try container.decodeIfPresent(
      EndpointOverride.self, forKey: .scribeOverride,
    )
    if let decoded = try container.decodeIfPresent(ProfileRetirement.self, forKey: .retirement) {
      retirement = decoded
    } else if let haiku = try container.decodeIfPresent(
      HaikuRetirement.self, forKey: .haikuRetirement,
    ) {
      retirement = .haiku(haiku)
    } else {
      retirement = nil
    }
    let active = try container.decodeIfPresent(String.self, forKey: .active)
    if active == HaikuRetirement.profileID {
      self.active = .everyday
      retirement = .haiku(HaikuRetirement(
        endpoint: haikuOverride?.endpoint ?? HaikuRetirement.endpoint,
        model: haikuOverride?.model ?? HaikuRetirement.model,
        reasoningEffort: haikuReasoning ?? .modelDecides,
      ))
    } else if let active {
      guard let id = ProfileID(rawValue: active) else {
        throw DecodingError.dataCorruptedError(
          forKey: .active, in: container, debugDescription: "No profile \(active)",
        )
      }
      self.active = id
    } else {
      self.active = .everyday
    }
    let revision = try container.decodeIfPresent(Int.self, forKey: .factoryRevision) ?? 0
    if revision < Self.heliumRevision, retirement == nil,
       self.active == .everyday || self.active == .accurate, self.overrides[self.active] == nil
    {
      retirement = .hydrogen
    }
  }

  public func encode(to encoder: Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)
    try container.encode(active, forKey: .active)
    try container.encode(overrides, forKey: .overrides)
    try container.encode(custom, forKey: .custom)
    if !reasoning.isEmpty {
      try container.encode(reasoning, forKey: .reasoning)
    }
    if !screenContext.isEmpty {
      try container.encode(screenContext, forKey: .screenContext)
    }
    try container.encode(Self.factoryRevision, forKey: .factoryRevision)
    try container.encodeIfPresent(retirement, forKey: .retirement)
  }

  private static func keyedByProfile<Value>(
    _ values: [String: Value], forKey key: CodingKeys,
    in container: KeyedDecodingContainer<CodingKeys>,
  ) throws -> [ProfileID: Value] {
    try Dictionary(uniqueKeysWithValues: values.map { raw, value in
      guard let id = ProfileID(rawValue: raw) else {
        throw DecodingError.dataCorruptedError(
          forKey: key, in: container, debugDescription: "No profile \(raw)",
        )
      }
      return (id, value)
    })
  }
}

// MARK: - ProfileRetirement

/// One-time migration prompts persisted in settings until answered.
public enum ProfileRetirement: Codable, Equatable, Sendable {
  case hydrogen
  case haiku(HaikuRetirement)
  case scribe(ScribeRetirement)
}

// MARK: - ScribeRetirement

/// Most accurate ran on ElevenLabs Scribe v2 until Cohere Transcribe 2 replaced it. Raised when
/// Keychain migration finds `profile.accurate.elevenlabs` while Most accurate is active.
public struct ScribeRetirement: Codable, Equatable, Sendable {
  // MARK: Lifecycle

  public init(speech: EndpointOverride? = nil) {
    self.speech = speech
  }

  // MARK: Public

  public let speech: EndpointOverride?
}

// MARK: - HaikuRetirement

/// Everyday cleaned with Claude Haiku until Gemini 4 Hydrogen replaced it. A settings file from
/// before then that still names the Haiku profile active is read as Everyday plus this: what the
/// user had Haiku set to, held until they choose Gemini or keep Haiku in Custom.
public struct HaikuRetirement: Codable, Equatable, Sendable {
  public static let profileID = "haiku"
  public static let endpoint = URL(string: "https://api.anthropic.com/v1")!
  public static let model = "claude-haiku-5-5"
  /// The Keychain account the Haiku profile's key was stored under.
  public static let keyAccount = "profile.haiku.anthropic"

  public let endpoint: URL
  public let model: String
  public let reasoningEffort: ReasoningEffort
}

// MARK: - CleanupTarget

/// What one dictation's cleanup pass runs against: the configuration, and where its key lives.
public struct CleanupTarget: Equatable, Sendable {
  // MARK: Lifecycle

  public init(configuration: CleanupConfiguration, credential: Credential?) {
    self.configuration = configuration
    self.credential = credential
  }

  // MARK: Public

  public let configuration: CleanupConfiguration
  /// Nil when the pass runs on this Mac and needs no key.
  public let credential: Credential?

  /// S1-mini, as History records it: the endpoint names the pinned artifact that ran rather
  /// than anywhere a request was sent, because nothing was.
  public static func local(timeout: TimeInterval) -> CleanupTarget {
    let repository = PinnedRepository.s1Mini
    return CleanupTarget(
      configuration: CleanupConfiguration(
        endpoint: URL(
          string: "https://huggingface.co/\(repository.repository)/blob/\(repository.revision)/s1-mini-q4_k_m.gguf",
        )!,
        model: "s1-mini", reasoningEffort: .modelDecides, timeout: timeout,
        additionalInstructions: "",
      ),
      credential: nil,
    )
  }
}
