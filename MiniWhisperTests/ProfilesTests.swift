import AppSettings
import ASREngine
import ComposableArchitecture
import Foundation
@testable import MiniWhisper
import ModelLibrary
import Testing
import TranscriptCleanup

// MARK: - ProfilesTests

/// Editing a profile: nothing is written until the endpoint has answered for it, and a refusal is
/// one sentence under the field it blames.
@MainActor struct ProfilesTests {
  // MARK: Internal

  enum Retired: CaseIterable {
    case haiku
    case everydayHydrogen
    case accurateHydrogen
    case scribe

    // MARK: Internal

    var settings: MiniWhisperSettings {
      get throws {
        switch self {
        case .haiku:
          return try decode(#"{"active": "haiku", "reasoning": {"haiku": "none"}}"#)
        case .everydayHydrogen,
             .accurateHydrogen:
          let id = self == .everydayHydrogen ? ProfileID.everyday : .accurate
          var settings = try decode(#"{"active": "\#(id.rawValue)"}"#)
          settings.profiles.setScreenContextMode(.screenshot, for: id)
          return settings
        case .scribe:
          var settings = MiniWhisperSettings.active(.accurate)
          settings.profiles.setScreenContextMode(.screenshot, for: .accurate)
          settings.profiles.noteLegacyAccurateScribe()
          return settings
        }
      }
    }

    var keeps: (engine: SpeechEngine, model: String, effort: ReasoningEffort) {
      switch self {
      case .haiku:
        (.parakeet, "claude-haiku-5-5", .off)
      case .everydayHydrogen:
        (.parakeet, "gemini-4-hydrogen", .low)
      case .accurateHydrogen:
        (.cohere, "gemini-4-hydrogen", .low)
      case .scribe:
        (.scribe, "gemini-helium", .off)
      }
    }

    var asksFor: ProfilesFeature.Action? {
      switch self {
      case .haiku:
        .keyTapped(Credential(.google))
      case .scribe:
        .downloadTapped(.cohere)
      case .everydayHydrogen,
           .accurateHydrogen:
        nil
      }
    }

    // MARK: Private

    private func decode(_ profiles: String) throws -> MiniWhisperSettings {
      try SettingsCoding.decode(Data(#"{"profiles": \#(profiles)}"#.utf8))
    }
  }

  // MARK: Addresses

  @Test(arguments: [
    ("https://gateway.example/v1", "https://gateway.example/v1"),
    ("  https://gateway.example/v1///  ", "https://gateway.example/v1"),
    ("gateway.example/v1/", "https://gateway.example/v1"),
    ("http://localhost:11434/v1", "http://localhost:11434/v1"),
    ("", nil), ("   ", nil), ("/v1", nil), ("ftp://gateway.example/v1", nil),
  ] as [(String, String?)]) func `a typed address is tidied, or refused`(
    typed: String, expected: String?,
  ) {
    #expect(EndpointAddress.conform(typed)?.absoluteString == expected)
  }

  // MARK: Saving

  @Test func `Save writes only what the endpoint has answered for`() async {
    let (answer, answers) = AsyncStream.makeStream(of: Void.self)
    let asked = Locked<[(CleanupConfiguration, String?)]>([])
    let pane = await pane(keys: [gatewayCredential: "sk-typed"]) {
      $0.cleanup.verify = { configuration, key in
        asked.withValue { $0.append((configuration, key)) }
        for await _ in answer {}
        return .verified
      }
    }
    pane.edit(endpoint: "gateway.example/v1/", model: "gpt-oss-120b")
    pane.send(.saveTapped)
    await pane.until("the endpoint is asked") { _ in asked.value.count == 1 }
    #expect(pane.state.editor?.isChecking == true)
    #expect(pane.custom.endpoint == nil)
    answers.finish()
    await pane.until("the editor closes") { $0.editor == nil }
    #expect(pane.custom.endpoint == gateway)
    #expect(pane.custom.model == "gpt-oss-120b")
    let (configuration, key) = asked.value[0]
    #expect(configuration.endpoint == gateway)
    #expect(configuration.model == "gpt-oss-120b")
    #expect(key == "sk-typed")
    // The check answers a person waiting on a button, so it runs on its own short budget.
    #expect(configuration.timeout == CleanupConfiguration.verificationTimeout)
  }

  @Test(arguments: [
    (CleanupFailure.unreachable("refused"), ProfilesFeature.Field.endpoint,
     "Couldn’t reach gateway.example."),
    (.timedOut(10), .endpoint, "Couldn’t reach gateway.example."),
    (.httpStatus(code: 401, message: nil), .endpoint, "Invalid key. Replace it in Models."),
    (.httpStatus(code: 400, message: "Please pass a valid API key"), .endpoint,
     "Invalid key. Replace it in Models."),
    (.httpStatus(code: 400, message: "temperature out of range"), .endpoint,
     "temperature out of range"),
    (.httpStatus(code: 404, message: "model 'qwen3:32b' not found"), .model,
     "gateway.example has no model ‘qwen3:32b’."),
    (.httpStatus(code: 404, message: "Not Found"), .endpoint,
     "gateway.example has no chat completions endpoint."),
    (.httpStatus(code: 500, message: "upstream exploded"), .endpoint, "upstream exploded"),
    (.malformedResponse("html"), .endpoint,
     "That endpoint didn’t answer like an OpenAI-compatible one."),
  ]) func `a refusal is one sentence under the field it blames, and saves nothing`(
    failure: CleanupFailure, field: ProfilesFeature.Field, message: String,
  ) async {
    let pane = await pane(configured, keys: [gatewayCredential: "sk-live"]) {
      $0.cleanup.verify = { _, _ in .failed(failure) }
    }
    pane.edit(model: "qwen3:32b")
    await pane.run(.saveTapped)
    #expect(pane.state.editor?.failure == .init(field: field, message: message))
    #expect(pane.state.editor?.focus == field)
    #expect(pane.state.editor?.isChecking == false)
    #expect(pane.state.settings == configured)
  }

  @Test func `a draft that cannot be an endpoint is never sent`() async {
    let pane = await pane {
      $0.cleanup.verify = { _, _ in
        Issue.record("It was sent")
        return .verified
      }
    }
    pane.edit(endpoint: "ftp://gateway.example")
    pane.send(.saveTapped)
    #expect(pane.state.editor?.failure == .init(
      field: .endpoint, message: "Enter an address like https://gateway.example/v1.",
    ))
    pane.send(.endpointEdited("gateway.example/v1"), .saveTapped)
    #expect(pane.state.editor?.failure == .init(
      field: .model, message: "Choose a model, or enter one.",
    ))
    #expect(pane.state.cursorRow == .customModel)
  }

  /// Ollama and its kin take no key, and a gateway that wants one is saved so Models can add it.
  @Test(arguments: [VerificationOutcome.verified, .failed(.httpStatus(code: 401, message: nil))])
  func `Custom's first Save needs no key and turns its cleanup on`(
    answer: VerificationOutcome,
  ) async {
    let pane = await pane {
      $0.cleanup.verify = { _, key in
        #expect(key == nil)
        return answer
      }
    }
    #expect(pane.status(.custom) == .note("No cleanup"))
    #expect(!pane.state.rows.contains(.enabled))
    pane.edit(endpoint: "http://localhost:11434/v1", model: "gpt-oss:20b")
    await pane.run(.saveTapped)
    #expect(pane.custom.cleanupEnabled)
    #expect(pane.custom.model == "gpt-oss:20b")
    #expect(pane.status(.custom) == .ready)
    #expect(pane.state.rows.contains(.enabled))

    // Turning cleanup off is its own decision, which a later Save does not overrule.
    pane.state.$settings.withLock { $0.profiles.custom.cleanupEnabled = false }
    pane.edit(model: "gpt-oss:120b")
    await pane.run(.saveTapped)
    #expect(pane.custom.model == "gpt-oss:120b")
    #expect(!pane.custom.cleanupEnabled)
  }

  @Test func `a bare host is tried at the usual base first, and the one that answers is kept`(
  ) async {
    let asked = Locked<[String]>([])
    let isAnswering = Locked(true)
    let pane = await pane {
      $0.cleanup.verify = { configuration, _ in
        let address = configuration.endpoint.absoluteString
        asked.withValue { $0.append(address) }
        return isAnswering.value && address == "https://rootly.example"
          ? .verified : .failed(.httpStatus(code: 404, message: nil))
      }
    }
    pane.edit(endpoint: "rootly.example", model: "rooted")
    await pane.run(.saveTapped)
    #expect(asked.value == ["https://rootly.example/v1", "https://rootly.example"])
    #expect(pane.custom.endpoint == URL(string: "https://rootly.example"))

    isAnswering.setValue(false)
    pane.edit(endpoint: "nowhere.example")
    await pane.run(.saveTapped)
    #expect(pane.state.editor?.failure == .init(
      field: .endpoint, message: "Couldn’t find an OpenAI-compatible API at that address.",
    ))
    // An address with a path is taken at its word.
    asked.setValue([])
    pane.send(.endpointEdited("nowhere.example/api/v9"))
    await pane.run(.saveTapped)
    #expect(asked.value == ["https://nowhere.example/api/v9"])
  }

  // MARK: Abandoning

  @Test func `Cancel stops the check first and drops the draft second`() async {
    let pane = await pane(configured) { $0.cleanup.verify = { _, _ in await .forever() } }
    pane.edit(model: "gpt-oss-20b")
    pane.send(.saveTapped, .cancelTapped)
    #expect(pane.state.editor?.isChecking == false)
    #expect(pane.state.editor?.customModel == "gpt-oss-20b")
    pane.send(.cancelTapped)
    #expect(pane.state.editor == nil)
    #expect(pane.state.settings == configured)
  }

  /// However the pane is left, an answer that arrives afterwards writes nothing.
  @Test(arguments: [
    ProfilesFeature.Action.profileSelected(.offline), .customEngineSelected(.cohere),
    .paneDisappeared,
  ])
  func `leaving mid-check abandons the draft`(leaving: ProfilesFeature.Action) async {
    let waiting = Locked(false)
    let abandoned = Locked(false)
    let pane = await pane(configured) {
      $0.cleanup.verify = { _, _ in
        waiting.setValue(true)
        try? await Task.sleep(for: .seconds(60))
        abandoned.setValue(true)
        return .verified
      }
    }
    pane.edit(model: "gpt-oss-20b")
    let check = pane.store.send(.saveTapped)
    await pane.until("the endpoint is asked") { _ in waiting.value }
    pane.send(leaving)
    #expect(pane.state.editor == nil)
    await check.finish()
    #expect(abandoned.value)
    #expect(pane.custom.model == "gpt-oss-120b")
    #expect(pane.state.settings.profiles.overrides.isEmpty)
    #expect(pane.state.settings.profiles.active
      == (leaving == .profileSelected(.offline) ? .offline : .custom))
  }

  // MARK: Keys and overrides

  @Test func `the pane learns which keys exist from the Keychain`() async {
    let pane = await pane(configured, keys: [gatewayCredential: "sk-live-0123", google: "AIzaSy-9"])
    #expect(pane.state.storedKeys == [gatewayCredential: "sk-liv", google: "AIzaSy"])
  }

  @Test func `a key the endpoint accepts is no longer rejected`() async {
    let pane = await pane(
      .defaults, keys: [google: "AIza"],
      health: .healthy { $0.rejectedKeys = [Credential(.google)] },
    ) { $0.cleanup.verify = { _, _ in .verified } }
    #expect(pane.status(.everyday) == .problem("Cleanup key rejected"))
    pane.send(.editTapped(.model))
    await pane.run(.saveTapped)
    #expect(pane.status(.everyday) == .ready)
  }

  /// A reset is an edit back to the factory's value, so it is proven like any other.
  @Test func `a reset proves the factory's value and keeps the other override`() async throws {
    var settings = MiniWhisperSettings.defaults
    let override = try #require(URL(string: "https://aig.thurstons.house/v1"))
    settings.profiles.setEndpoint(override, for: .everyday)
    settings.profiles.setModel("claude-sonnet-5-5", for: .everyday)
    let asked = Locked<CleanupConfiguration?>(nil)
    let pane = await pane(settings, keys: [google: "AIza"]) {
      $0.cleanup.verify = { configuration, _ in
        asked.setValue(configuration)
        return .verified
      }
    }
    pane.send(.advancedRevealed, .cursorHovered(.model))
    #expect(pane.state.targets == [.edit(.model), .reset(.model)])
    await pane.run(.resetTapped(.model))
    #expect(asked.value?.model == "gemini-helium")
    #expect(asked.value?.endpoint == override)
    #expect(!pane.state.profile.isModelOverridden)
    #expect(pane.state.profile.isEndpointOverridden)
    #expect(pane.state.targets == [.edit(.model)])
  }

  @Test func `a refused override opens Advanced on its error`() async {
    let pane = await pane(.defaults, keys: [google: "AIza"]) {
      $0.cleanup.verify = { _, _ in .failed(.unreachable("refused")) }
    }
    #expect(!pane.state.rows.contains(.endpoint))
    pane.send(.editTapped(.model))
    await pane.run(.saveTapped)
    #expect(pane.state.cursorRow == .endpoint)
  }

  @Test func `speech overrides are proven and reset apart from cleanup`() async throws {
    var settings = configured
    settings.profiles.custom.engine = .scribe
    let proven = Locked<HostedASREngine.Configuration?>(nil)
    let pane = await pane(
      settings, keys: [Credential(.elevenlabs): "sk-speech", gatewayCredential: "sk-live"],
    ) {
      $0.cleanup.verify = { _, _ in .verified }
      $0.asrEngine.verifyHosted = { configuration, key in
        #expect(key == (configuration.endpoint.host == "gateway.example" ? "sk-live" : "sk-speech"))
        guard configuration.model != "unknown" else {
          throw ASREngineError.hostedFailure(400, "invalid_model_id")
        }
        proven.setValue(configuration)
      }
    }
    let cleanup = pane.state.profile.endpointLeg
    let speech = try HostedASREngine.Configuration(
      endpoint: #require(URL(string: "https://gateway.example/el/v1/speech-to-text")),
      model: "scribe_v1",
    )
    pane.send(
      .editTapped(.engineEndpoint),
      .engineEndpointEdited("gateway.example/el/v1/speech-to-text/"),
      .engineModelEdited("unknown"),
    )
    await pane.run(.saveTapped)
    #expect(pane.state.editor?.failure == .init(
      field: .engineModel, message: "The speech endpoint has no model ‘unknown’.",
    ))
    #expect(pane.custom.speech == nil)

    pane.send(.engineModelEdited(" scribe_v1 "))
    await pane.run(.saveTapped)
    #expect(proven.value == speech)
    #expect(pane.state.settings.profiles.scribeConfiguration == speech)
    await pane.run(.resetTapped(.engineModel))
    #expect(pane.state.settings.profiles.scribeConfiguration
      == .init(endpoint: speech.endpoint, model: "scribe_v2"))
    await pane.run(.resetTapped(.engineEndpoint))
    #expect(pane.custom.speech == nil)
    #expect(pane.state.profile.endpointLeg == cleanup)
  }

  // MARK: Models offered

  @Test func `a listing fills the menu but saves nothing`() async {
    let found = "https://aig.thurstons.house/v1"
    let pane = await pane {
      $0.cleanup.listModels = { configuration, _ in
        configuration.endpoint.absoluteString == found
          ? .models(["gpt-oss-20b", "gpt-oss-120b"])
          : .unavailable(.httpStatus(code: 404, message: nil))
      }
    }
    pane.edit(endpoint: "aig.thurstons.house", model: "gpt-oss-120b")
    await pane.run(.loadModelsTapped)
    #expect(pane.state.editor?.endpointText == found)
    #expect(pane.state.editor?.listing == .loaded(["gpt-oss-120b", "gpt-oss-20b"]))
    #expect(pane.state.editor?.modelChoice == .listed("gpt-oss-120b"))
    #expect(pane.custom.endpoint == nil)

    pane.send(.endpointEdited("gateway.example/v1"))
    await pane.run(.loadModelsTapped)
    #expect(pane.state.editor?.listing == .unavailable("This endpoint doesn’t list its models."))
    #expect(pane.state.editor?.modelChoice == .custom)
  }

  @Test func `the editor opens on the chosen model when the list is already known`() {
    let state = ProfilesFeature.State(
      settings: Shared(value: configured), health: Shared(value: AppHealth()),
    )
    state.$modelListings.withLock { $0[gateway.absoluteString] = ["gpt-oss-120b", "gpt-oss-20b"] }
    #expect(state.makeEditor().modelChoice == .listed("gpt-oss-120b"))
  }

  // MARK: Rows

  @Test func `each profile shows only the rows that apply to it`() {
    let factory: [ProfilesFeature.Row] = [
      .profile, .apiKey, .advanced, .reasoning, .expandedContext, .timeout, .instructions,
    ]
    let endpoint: [ProfilesFeature.Row] = [.enabled, .endpoint, .apiKey, .model]
    let prompted: [ProfilesFeature.Row] = [.reasoning, .expandedContext, .timeout, .instructions]
    func rows(_ settings: MiniWhisperSettings) -> [ProfilesFeature.Row] {
      ProfilesFeature.State(settings: Shared(value: settings), health: Shared(value: AppHealth()))
        .rows
    }
    #expect(rows(.defaults) == factory)
    #expect(rows(.active(.accurate)) == factory)
    // S1-mini reads no prompt, so only the limit applies.
    #expect(rows(.active(.offline)) == [.profile, .timeout])
    #expect(rows(.active(.custom)) == [.profile, .engine, .boostsVocabulary, .actions])
    var custom = configured
    custom.profiles.custom.cleanupEnabled = false
    #expect(rows(custom) == [.profile, .engine, .boostsVocabulary] + endpoint)
    custom.profiles.custom.cleanupEnabled = true
    custom.profiles.custom.engine = .cohere
    #expect(rows(custom) == [.profile, .engine] + endpoint + prompted)
    custom.profiles.custom.engine = .scribe
    #expect(rows(custom)
      == [.profile, .engine, .engineKey, .speechAdvanced, .boostsVocabulary] + endpoint + prompted)
  }

  @Test func `the cursor walks the editor and meets Cancel before Save`() async {
    let pane = await pane(configured)
    pane.send(.editTapped(.endpoint))
    var walked = [pane.state.cursorRow]
    for _ in 0 ..< 3 {
      pane.send(.rowMoved(.next))
      walked.append(pane.state.cursorRow)
    }
    #expect(walked == [.endpoint, .model, .customModel, .actions])
    #expect(pane.state.targets == [.cancel, .save])
    pane.send(.rightPressed)
    #expect(pane.state.cursorTarget == .save)
  }

  @Test func `the picker says what each profile still needs, models before keys`() async {
    let pane = await pane(.defaults, keys: [google: "AIza"])
    #expect(pane.status(.everyday) == .ready)
    #expect(pane.status(.cerebras) == .problem("Needs a Cerebras key"))
    #expect(pane.status(.custom) == .note("No cleanup"))
    var state = pane.state
    func status(_ id: ProfileID) -> ProfilesFeature.Status {
      state.status(of: state.settings.profiles.profile(id))
    }
    state.assets = [
      .gate: .installed(bytes: 1), .parakeet: .downloading(0.42), .cohere: .missing,
      .s1Mini: .missing,
    ]
    #expect(status(.everyday) == .problem("Downloading Parakeet TDT v2"))
    #expect(status(.accurate) == .problem("Needs Cohere Transcribe 2"))
    state.assets[.parakeet] = .installed(bytes: 1)
    #expect(status(.offline) == .problem("Needs S1-mini"))
    state.assets[.s1Mini] = .downloading(0.42)
    #expect(status(.offline) == .problem("Downloading S1-mini"))
    state.assets[.s1Mini] = .installed(bytes: 1)
    #expect(status(.offline) == .ready)
    // Unread keys are not missing ones.
    state.storedKeys = nil
    #expect(status(.cerebras) == .ready)
  }

  // MARK: Choices

  /// Picking a mode never asks for Screen Recording; the row's own button does, and until the
  /// grant lands the row reads Off and cannot be changed.
  @Test func `Expanded context waits for Screen Recording, then keeps a mode per profile`() async {
    let asked = Locked(0)
    let granted = Locked(false)
    let pane = await pane(.active(.cerebras)) {
      $0.screenContext.requestScreenRecording = { asked.withValue { $0 += 1 } }
      $0.screenContext.hasScreenRecording = { granted.value }
    }
    pane.send(.cursorHovered(.expandedContext), .screenContextSelected(.screenshot))
    #expect(pane.state.targets == [.screenContextInfo, .grantScreenRecording, .expandedContext])
    #expect(pane.state.screenContextMode == .off)
    #expect(asked.value == 0)
    await pane.run(.grantScreenRecordingTapped)
    #expect(asked.value == 1)
    granted.setValue(true)
    await pane.run(.screenRecordingRefreshed)
    #expect(pane.state.targets == [.screenContextInfo, .expandedContext])
    #expect(pane.state.screenContextMode == .text)
    pane.send(.screenContextSelected(.screenshot), .reasoningSelected(.high))
    let settings = pane.state.settings
    #expect(settings.profiles.screenContextMode(for: .cerebras) == .screenshot)
    #expect(settings.profiles.screenContextMode(for: .everyday) == .text)
    #expect(settings.cleanupTarget?.configuration.reasoningEffort == .high)
  }

  // MARK: Retirements

  /// Keeping a retired model or engine rebuilds the profile as Custom, active and otherwise the
  /// same; accepting the replacement leaves Custom alone and asks for whatever is missing.
  @Test(arguments: Retired.allCases)
  func `a retirement is kept in Custom or accepted in place`(_ retired: Retired) async throws {
    let asked = Locked(0)
    let settings = try retired.settings
    let id = settings.profiles.active
    func answer(_ answer: ProfilesFeature.RetirementAnswer) async -> Bench<ProfilesFeature> {
      let pane = await pane(settings) {
        $0.screenContext.requestScreenRecording = { asked.withValue { $0 += 1 } }
      }
      await pane.run(.retirementAnswered(answer))
      return pane
    }

    let kept = await answer(.keepInCustom).state.settings
    let restored = try SettingsCoding.decode(SettingsCoding.encode(kept))
    #expect(restored.profiles.active == .custom)
    #expect(restored.profiles.retirement == nil)
    #expect(restored.profiles.custom.cleanupEnabled)
    #expect(restored.activeProfile.engine == retired.keeps.engine)
    #expect(restored.cleanupTarget?.configuration.model == retired.keeps.model)
    #expect(restored.cleanupTarget?.configuration.reasoningEffort == retired.keeps.effort)
    #expect(restored.screenContextMode == .screenshot)
    #expect(restored.profiles.profile(id).endpointLeg?.model == "gemini-helium")
    #expect(asked.value == (retired == .haiku ? 1 : 0))

    let accepted = await answer(.useDefault)
    #expect(accepted.state.settings.profiles.active == id)
    #expect(accepted.state.settings.profiles.retirement == nil)
    #expect(accepted.state.settings.profiles.custom == .defaults)
    if let next = retired.asksFor {
      #expect(accepted.sent.contains(next))
    }
  }

  // MARK: Private

  private let gateway = URL(string: "https://gateway.example/v1")!
  private let gatewayCredential = Credential(service: .host("gateway.example"))
  private let google = Credential(.google)

  /// Custom set up against a gateway, with its cleanup on.
  private var configured: MiniWhisperSettings {
    var settings = MiniWhisperSettings.active(.custom)
    settings.profiles.custom = CustomProfileSettings(
      cleanupEnabled: true, endpoint: gateway, model: "gpt-oss-120b", boostsVocabulary: false,
    )
    return settings
  }

  /// The pane opened on these settings, by default on a Custom nobody has set up.
  private func pane(
    _ settings: MiniWhisperSettings = .active(.custom), keys: [Credential: String] = [:],
    health: AppHealth = AppHealth(),
    _ dependencies: @escaping (inout DependencyValues) -> Void = { _ in },
  ) async -> Bench<ProfilesFeature> {
    let pane = Bench(
      ProfilesFeature(), .init(settings: Shared(value: settings), health: Shared(value: health)),
    ) {
      $0.keychain.read = { keys[$0] }
      $0.keychain.store = { _, _ in Issue.record("The pane stores no key") }
      $0.cleanup.listModels = { _, _ in .cancelled }
      dependencies(&$0)
    }
    await pane.run(.task)
    return pane
  }
}

// MARK: - Shorthand

private extension Bench<ProfilesFeature> {
  var custom: CustomProfileSettings {
    state.settings.profiles.custom
  }

  func status(_ id: ProfileID) -> ProfilesFeature.Status {
    state.status(of: state.settings.profiles.profile(id))
  }

  /// Opens the editor and types into it.
  func edit(endpoint: String? = nil, model: String? = nil) {
    send(.editTapped(endpoint == nil ? .model : .endpoint))
    if let endpoint {
      send(.endpointEdited(endpoint))
    }
    if let model {
      send(.customModelEdited(model))
    }
  }
}

private extension VerificationOutcome {
  static func forever() async -> Self {
    try? await Task.sleep(for: .seconds(60))
    return .cancelled
  }
}

extension MiniWhisperSettings {
  static func active(_ id: ProfileID) -> MiniWhisperSettings {
    var settings = defaults
    settings.profiles.active = id
    return settings
  }
}
