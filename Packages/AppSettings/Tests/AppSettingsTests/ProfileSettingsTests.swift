import AppSettings
import Foundation
import Testing
import TranscriptCleanup

struct ProfileSettingsTests {
  @Test func `the default profile cleans through Google on Helium without reasoning`() throws {
    let target = try #require(MiniWhisperSettings.defaults.cleanupTarget)

    #expect(
      target.configuration.endpoint
        == URL(string: "https://generativelanguage.googleapis.com/v1beta/openai"),
    )
    #expect(target.configuration.model == "gemini-helium")
    #expect(target.configuration.reasoningEffort == .off)
    #expect(target.configuration.timeout == CleanupConfiguration.defaultTimeout)
    #expect(target.credential?.account == "credential.google")
    #expect(MiniWhisperSettings.defaults.activeProfile.engine == .parakeet)
    #expect(!MiniWhisperSettings.defaults.activeProfile.boostsVocabulary)
  }

  @Test(arguments: [ProfileID.everyday, .accurate])
  func `the Gemini choice survives relaunch and only keeping switches to Custom`(
    id: ProfileID,
  ) throws {
    let old = Data(#"{"profiles":{"active":"\#(id.rawValue)"}}"#.utf8)
    let pending = try SettingsCoding.decode(SettingsCoding.encode(SettingsCoding.decode(old)))
    #expect(pending.profiles.retirement == .hydrogen)
    #expect(pending.cleanupTarget?.configuration.model == "gemini-helium")
    for keep in [true, false] {
      var settings = pending
      if keep {
        settings.profiles.keepRetiredInCustom()
        settings.profiles.active = .custom
      } else {
        settings.profiles.finishRetirement()
      }
      var saved = try SettingsCoding.decode(SettingsCoding.encode(settings))
      #expect(saved.profiles.retirement == nil)
      #expect(saved.profiles.active == (keep ? .custom : id))
      let leg = try #require(saved.activeProfile.endpointLeg)
      #expect(leg.model == (keep ? "gemini-4-hydrogen" : "gemini-helium"))
      #expect(leg.reasoningEffort == (keep ? .low : .off))
      #expect(leg.reasoningLevels.contains(.off) == !keep)
      #expect(leg.credential == Credential(.google))

      saved.profiles.active = id == .everyday ? .accurate : .everyday
      let switched = try SettingsCoding.decode(SettingsCoding.encode(saved))
      #expect(switched.profiles.retirement == nil)
      #expect(switched.cleanupTarget?.configuration.model == "gemini-helium")
      #expect(switched.cleanupTarget?.configuration.reasoningEffort == .off)
    }
  }

  @Test func `an unanswered upgrade does not follow a profile switch`() throws {
    var settings = try SettingsCoding.decode(Data(#"{"profiles":{"active":"everyday"}}"#.utf8))
    #expect(settings.profiles.retirement == .hydrogen)
    settings.profiles.active = .accurate
    #expect(settings.profiles.retirement == nil)
    #expect(try SettingsCoding.decode(SettingsCoding.encode(.defaults)).profiles.retirement == nil)
  }

  @Test func `keeping Hydrogen preserves the other model and explicit reasoning`() throws {
    let old = Data(#"{"profiles":{"active":"accurate","overrides":{"everyday":{"model":"other"}},"reasoning":{"accurate":"high"}}}"#
      .utf8)
    var settings = try SettingsCoding.decode(old)
    #expect(settings.profiles.retirement == .hydrogen)
    settings.profiles.keepRetiredInCustom()
    settings.profiles.active = .custom
    #expect(settings.profiles.profile(.everyday).endpointLeg?.model == "other")
    #expect(settings.cleanupTarget?.configuration.reasoningEffort == .high)
  }

  @Test func `an endpoint override follows the factory model without a Google prompt`() throws {
    let proxy = Data(#"{"profiles":{"active":"everyday","overrides":{"everyday":{"endpoint":"https://proxy.example/v1"}}}}"#
      .utf8)
    var settings = try SettingsCoding.decode(proxy)
    #expect(settings.profiles.retirement == nil)
    #expect(settings.cleanupTarget?.configuration.model == "gemini-helium")
    settings.profiles.setModel("gemini-4-hydrogen", for: .everyday)
    settings.profiles.setReasoningEffort(.off, for: .everyday)
    #expect(settings.cleanupTarget?.configuration.reasoningEffort == .off)
    try settings.profiles.setEndpoint(
      #require(URL(string: "https://generativelanguage.googleapis.com/v1beta/openai")),
      for: .everyday,
    )
    #expect(settings.cleanupTarget?.configuration.reasoningEffort == .low)
  }

  @Test(arguments: [ProfileID.offline, .custom, .cerebras])
  func `other profiles skip the Gemini question even after switching`(id: ProfileID) throws {
    let old = Data(#"{"profiles":{"active":"\#(id.rawValue)"}}"#.utf8)
    var settings = try SettingsCoding.decode(old)
    #expect(settings.profiles.retirement == nil)
    settings.profiles.active = .everyday
    let saved = try SettingsCoding.decode(SettingsCoding.encode(settings))
    #expect(saved.profiles.retirement == nil)
    #expect(saved.cleanupTarget?.configuration.model == "gemini-helium")
  }

  /// A file from before Hydrogen replaced Haiku, where the user had pointed Haiku at a proxy and
  /// moved it to Sonnet, and turned its thinking off. The choice it waits on outlives a relaunch.
  @Test func `everyday on haiku waits for a choice, and keeping haiku moves it to custom`() throws {
    let file = Data(#"""
    {"active": "haiku", "overrides": {"haiku": {"endpoint": "https://aig.thurstons.house/v1",
     "model": "claude-sonnet-5-5"},
     "cerebras": {"model": "llama-4-scout"}}, "reasoning": {"haiku": "none"}}
    """#.utf8)

    var profiles = try JSONDecoder().decode(ProfileSettings.self, from: file)
    profiles = try JSONDecoder().decode(ProfileSettings.self, from: JSONEncoder().encode(profiles))

    #expect(profiles.active == .everyday)
    let retired = try #require(profiles.haikuRetirement)
    #expect(retired.endpoint == URL(string: "https://aig.thurstons.house/v1"))
    #expect(retired.model == "claude-sonnet-5-5")
    #expect(retired.reasoningEffort == .off)
    #expect(profiles.profile(.cerebras).endpointLeg?.model == "llama-4-scout")

    var gemini = profiles
    gemini.finishRetirement()
    #expect(gemini.haikuRetirement == nil)
    #expect(gemini.custom == .defaults)
    #expect(gemini.screenContext.isEmpty)

    profiles.keepRetiredInCustom()
    profiles.active = .custom
    let leg = try #require(profiles.activeProfile.endpointLeg)
    #expect(profiles.haikuRetirement == nil)
    #expect(profiles.activeProfile.cleanup == .endpoint(leg))
    #expect(leg.endpoint == URL(string: "https://aig.thurstons.house/v1"))
    #expect(leg.model == "claude-sonnet-5-5")
    #expect(leg.reasoningEffort == .off)
    #expect(!profiles.activeProfile.boostsVocabulary)
    #expect(profiles.screenContextMode(for: .custom) == .screenshot)
    #expect(profiles.screenContextMode(for: .everyday) == .text)
  }

  /// Haiku's settings only matter to someone still on it.
  @Test func `a haiku override on an inactive profile is dropped without asking`() throws {
    let file = Data(#"""
    {"active": "cerebras", "overrides": {"haiku": {"model": "claude-sonnet-5-5"}},
     "reasoning": {"haiku": "none"}}
    """#.utf8)

    let profiles = try JSONDecoder().decode(ProfileSettings.self, from: file)

    #expect(profiles.active == .cerebras)
    #expect(profiles.haikuRetirement == nil)
    #expect(profiles.overrides.isEmpty)
    #expect(profiles.reasoning.isEmpty)
  }

  /// One key for Google cleanup, and Cohere + the gate on disk: no factory profile sends audio
  /// off this Mac.
  @Test func `most accurate hears locally through Cohere and cleans through Google`() throws {
    var settings = MiniWhisperSettings.defaults
    settings.profiles.active = .accurate
    let profile = settings.activeProfile
    let target = try #require(settings.cleanupTarget)

    #expect(profile.engine == .cohere)
    #expect(profile.engineCredential == nil)
    #expect(profile.assets == [.gate, .cohere])
    #expect(profile.credentials.map(\.account) == ["credential.google"])
    #expect(target.configuration.model == "gemini-helium")
    #expect(
      target.configuration.endpoint.appending(path: "chat/completions").absoluteString
        == "https://generativelanguage.googleapis.com/v1beta/openai/chat/completions",
    )
  }

  @Test func `custom engine gates vocabulary boosting while keeping the stored preference`() {
    var profiles = ProfileSettings.defaults
    profiles.custom.boostsVocabulary = true
    profiles.custom.engine = .cohere

    #expect(!profiles.profile(.custom).boostsVocabulary)
    #expect(profiles.custom.boostsVocabulary)
    #expect(profiles.profile(.custom).assets == [.gate, .cohere])

    profiles.custom.engine = .scribe
    #expect(profiles.profile(.custom).boostsVocabulary)
    #expect(profiles.profile(.custom).engineCredential == Credential(.elevenlabs))
    #expect(profiles.profile(.custom).assets == [.gate])

    profiles.custom.engine = .parakeet
    #expect(profiles.profile(.custom).boostsVocabulary)
    #expect(profiles.profile(.custom).assets == [.gate, .parakeet])
  }

  @Test func `offline needs no key, boosts recognition, and cleans on this Mac`() throws {
    var settings = MiniWhisperSettings.defaults
    settings.profiles.active = .offline
    settings.additionalInstructions = "Keep British spellings."
    settings.profiles.setScreenContextMode(.screenshot, for: .offline)
    let profile = settings.activeProfile
    let target = try #require(settings.cleanupTarget)

    #expect(profile.credentials.isEmpty)
    #expect(profile.boostsVocabulary)
    #expect(profile.assets == [.gate, .parakeet, .s1Mini])
    #expect(target.credential == nil)
    #expect(target.configuration.model == "s1-mini")
    // S1-mini takes no instructions, so the global ones never reach it.
    #expect(target.configuration.additionalInstructions.isEmpty)
    // Nor the screen: whatever mode is stored for it, nothing reads it.
    #expect(settings.screenContextMode == .off)
    settings.profiles.active = .everyday
    #expect(settings.screenContextMode == .text)
  }

  @Test func `the global rows reach whichever profile is active`() throws {
    var settings = MiniWhisperSettings.defaults
    settings.profiles.active = .cerebras
    settings.setCleanupTimeout(30)
    settings.additionalInstructions = "Keep British spellings."

    let configuration = try #require(settings.cleanupTarget).configuration

    #expect(configuration.model == "qwen-3.8-27b")
    #expect(configuration.timeout == 30)
    #expect(configuration.additionalInstructions == "Keep British spellings.")
  }

  @Test func `an override stores only the field that differs from the factory`() throws {
    var profiles = ProfileSettings.defaults
    let factory = try #require(profiles.profile(.cerebras).factory)

    profiles.setEndpoint(factory.endpoint, for: .cerebras)
    profiles.setModel("llama-4-scout", for: .cerebras)

    let encoded = try JSONEncoder().encode(profiles)
    let object = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
    let overrides = try #require(object["overrides"] as? [String: [String: Any]])
    #expect(overrides.keys.sorted() == ["cerebras"])
    #expect(overrides["cerebras"]?.keys.sorted() == ["model"])
    #expect(profiles.profile(.cerebras).isModelOverridden)
    #expect(!profiles.profile(.cerebras).isEndpointOverridden)
    #expect(!profiles.profile(.everyday).isModelOverridden)
  }

  @Test func `saving the factory values back is the same as never overriding`() throws {
    var profiles = ProfileSettings.defaults
    let factory = try #require(profiles.profile(.everyday).factory)
    let proxy = try #require(URL(string: "https://aig.thurstons.house/v1"))
    profiles.setEndpoint(proxy, for: .everyday)
    profiles.setModel("claude-sonnet-5-5", for: .everyday)

    profiles.setEndpoint(factory.endpoint, for: .everyday)
    profiles.setModel(factory.model, for: .everyday)

    #expect(profiles == .defaults)
  }

  @Test func `a reasoning effort reaches cleanup and is stored only while it differs`() throws {
    var settings = MiniWhisperSettings.defaults
    settings.profiles.active = .cerebras
    let factory = try #require(settings.activeProfile.factory)

    settings.profiles.setReasoningEffort(.high, for: .cerebras)
    settings.profiles.setReasoningEffort(.off, for: .custom)

    #expect(try #require(settings.cleanupTarget).configuration.reasoningEffort == .high)
    #expect(settings.profiles.profile(.everyday).endpointLeg?.reasoningEffort == .off)
    let decoded = try JSONDecoder().decode(
      ProfileSettings.self, from: JSONEncoder().encode(settings.profiles),
    )
    #expect(decoded.profile(.cerebras).endpointLeg?.reasoningEffort == .high)
    #expect(decoded.profile(.custom).endpointLeg?.reasoningEffort == .off)

    settings.profiles.setReasoningEffort(factory.reasoningEffort, for: .cerebras)
    settings.profiles.setReasoningEffort(.modelDecides, for: .custom)
    #expect(settings.profiles.reasoning.isEmpty)
  }

  @Test func `a screen context mode belongs to its profile and is stored only while it differs`(
  ) throws {
    var settings = MiniWhisperSettings.defaults
    settings.profiles.active = .cerebras
    #expect(settings.screenContextMode == .text)

    settings.profiles.setScreenContextMode(.screenshot, for: .cerebras)
    settings.profiles.setScreenContextMode(.off, for: .accurate)

    #expect(settings.screenContextMode == .screenshot)
    #expect(settings.readsScreen)
    let decoded = try JSONDecoder().decode(
      ProfileSettings.self, from: JSONEncoder().encode(settings.profiles),
    )
    #expect(decoded.screenContextMode(for: .cerebras) == .screenshot)
    #expect(decoded.screenContextMode(for: .accurate) == .off)
    #expect(decoded.screenContextMode(for: .everyday) == .text)
    settings.profiles.active = .accurate
    #expect(!settings.readsScreen)

    settings.profiles.setScreenContextMode(.text, for: .cerebras)
    settings.profiles.setScreenContextMode(.text, for: .accurate)
    #expect(settings.profiles.screenContext.isEmpty)
  }

  @Test func `a model the user picked does not inherit the factory's reasoning level`() throws {
    var profiles = ProfileSettings.defaults
    let factory = try #require(profiles.profile(.cerebras).factory)
    #expect(factory.reasoningEffort != .modelDecides)

    profiles.setModel("llama-4-scout", for: .cerebras)

    #expect(profiles.profile(.cerebras).endpointLeg?.reasoningEffort == .modelDecides)
  }

  @Test func `custom writes the endpoint itself because it has no factory to differ from`() throws {
    var settings = MiniWhisperSettings.defaults
    settings.profiles.active = .custom
    settings.profiles.custom.cleanupEnabled = true
    let gateway = try #require(URL(string: "https://gateway.internal/v1"))

    settings.profiles.setEndpoint(gateway, for: .custom)
    settings.profiles.setModel("gpt-4o-mini", for: .custom)

    let target = try #require(settings.cleanupTarget)
    #expect(target.configuration.endpoint == gateway)
    #expect(target.credential?.account == "credential.gateway.internal")
    #expect(settings.profiles.custom.boostsVocabulary)
  }

  @Test func `custom with cleanup off has nothing to run and still uses the dictionary`() {
    var settings = MiniWhisperSettings.defaults
    settings.profiles.active = .custom
    settings.profiles.custom.endpoint = URL(string: "https://gateway.internal/v1")
    settings.profiles.custom.model = "gpt-4o-mini"

    #expect(settings.cleanupTarget == nil)
    #expect(settings.activeProfile.usesVocabulary)
  }

  @Test(arguments: [nil, ""])
  func `custom without a model has nothing to run`(model: String?) {
    var settings = MiniWhisperSettings.defaults
    settings.profiles.active = .custom
    settings.profiles.custom = CustomProfileSettings(
      cleanupEnabled: true, endpoint: URL(string: "https://gateway.internal/v1"), model: model,
      boostsVocabulary: true,
    )

    #expect(settings.cleanupTarget == nil)
  }

  @Test func `custom with neither cleanup nor the sidecar ignores the dictionary`() {
    var profiles = ProfileSettings.defaults
    profiles.custom.boostsVocabulary = false

    #expect(!profiles.profile(.custom).usesVocabulary)
  }

  @Test func `credentials resolve from endpoint hosts and share across profiles`() throws {
    let google =
      try Credential(
        endpoint: #require(
          URL(string: "https://generativelanguage.googleapis.com/v1beta/openai"),
        ),
      )
    let cerebras = try Credential(endpoint: #require(URL(string: "https://API.CEREBRAS.AI/v1")))
    let anthropic = try Credential(endpoint: #require(URL(string: "https://api.anthropic.com/v1")))
    let elevenlabs = try Credential(endpoint: #require(URL(string: "https://api.elevenlabs.io/v1")))
    let customHost =
      try Credential(endpoint: #require(URL(string: "https://Gateway.Internal:8443/v1")))

    #expect(google == Credential(.google))
    #expect(google.account == "credential.google")
    #expect(!google.isKeyOptional)
    #expect(cerebras == Credential(.cerebras))
    #expect(cerebras.account == "credential.cerebras")
    #expect(anthropic == Credential(.anthropic))
    #expect(anthropic.account == "credential.anthropic")
    #expect(elevenlabs == Credential(.elevenlabs))
    #expect(elevenlabs.account == "credential.elevenlabs")
    #expect(customHost.service == .host("gateway.internal"))
    #expect(customHost.account == "credential.gateway.internal")
    #expect(customHost.isKeyOptional)

    var profiles = ProfileSettings.defaults
    profiles.custom = CustomProfileSettings(
      cleanupEnabled: true,
      endpoint: URL(string: "https://generativelanguage.googleapis.com/v1beta/openai"),
      model: "gemini-4-hydrogen", boostsVocabulary: false,
    )
    #expect(profiles.profile(.everyday).endpointLeg?.credential == Credential(.google))
    #expect(profiles.profile(.accurate).endpointLeg?.credential == Credential(.google))
    #expect(profiles.profile(.custom).endpointLeg?.credential == Credential(.google))

    // Overriding a factory profile onto a gateway moves its credential to that gateway's host.
    try profiles.setEndpoint(
      #require(URL(string: "https://aig.thurstons.house/v1")),
      for: .everyday,
    )
    #expect(
      profiles.profile(.everyday).endpointLeg?.credential
        == Credential(service: .host("aig.thurstons.house")),
    )
  }

  @Test func `legacy scribeOverride on active accurate carries into ScribeRetirement and Custom`(
  ) throws {
    let file = Data(#"""
    {"active": "accurate",
     "scribeOverride": {"endpoint": "https://gateway.example/el/v1/speech-to-text", "model": "scribe_v1"},
     "screenContext": {"accurate": "screenshot"}}
    """#.utf8)

    var profiles = try JSONDecoder().decode(ProfileSettings.self, from: file)
    #expect(profiles.active == .accurate)
    #expect(profiles.retirement == .hydrogen)

    profiles.noteLegacyAccurateScribe()
    let roundTripped = try JSONDecoder().decode(
      ProfileSettings.self, from: JSONEncoder().encode(profiles),
    )
    let retired = try #require(roundTripped.scribeRetirement)
    #expect(retired.speech?.endpoint == URL(string: "https://gateway.example/el/v1/speech-to-text"))
    #expect(retired.speech?.model == "scribe_v1")

    var keeping = roundTripped
    keeping.keepRetiredInCustom()
    keeping.active = .custom
    #expect(keeping.retirement == nil)
    #expect(keeping.custom.engine == .scribe)
    #expect(keeping.custom.speech == retired.speech)
    #expect(keeping.custom.cleanupEnabled)
    #expect(keeping.custom.endpoint
      == URL(string: "https://generativelanguage.googleapis.com/v1beta/openai"))
    #expect(keeping.custom.model == "gemini-helium")
    #expect(keeping.custom.boostsVocabulary)
    #expect(keeping.profile(.custom).endpointLeg?.reasoningEffort == .off)
    #expect(keeping.screenContextMode(for: .custom) == .screenshot)
    #expect(
      keeping.profile(.custom).engineCredential
        == Credential(service: .host("gateway.example")),
    )

    var accepting = roundTripped
    accepting.finishRetirement()
    #expect(accepting.retirement == nil)
    #expect(accepting.active == .accurate)
    #expect(accepting.custom == .defaults)
  }

  @Test func `legacy haikuRetirement JSON key still decodes into generalized retirement`() throws {
    let file = Data(#"""
    {"active": "everyday",
     "haikuRetirement": {"endpoint": "https://api.anthropic.com/v1", "model": "claude-haiku-5-5",
                         "reasoningEffort": "none"}}
    """#.utf8)

    let profiles = try JSONDecoder().decode(ProfileSettings.self, from: file)
    #expect(profiles.haikuRetirement?.model == "claude-haiku-5-5")
    #expect(profiles.haikuRetirement?.reasoningEffort == .off)
  }
}
