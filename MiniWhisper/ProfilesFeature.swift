import AppSettings
import ASREngine
import ComposableArchitecture
import Foundation
import ModelLibrary
import OSLog
import TranscriptCleanup

private let profilesPaneLogger = Logger(
  subsystem: "com.thurstonsand.MiniWhisper", category: "profiles-pane",
)

// MARK: - ProfilesFeature

/// The Profiles pane: which stack dictates, and the endpoint, key, and model behind its cleanup.
/// The picker, the toggles, and the global rows write straight through to settings, because they
/// are answerable on their own. The endpoint's facts are only ever written together, by a Save
/// that proved them first: nothing reaches the Keychain or the settings file that the endpoint has
/// not just answered with.
@Reducer struct ProfilesFeature {
  // MARK: Internal

  enum CursorMovement: Equatable {
    case previous
    case next
  }

  /// What Save writes together, and what a failed Save can blame.
  enum Field: Hashable {
    case engineEndpoint
    case engineModel
    case endpoint
    case model
  }

  enum Row: Hashable {
    case profile
    case engine
    case localCleanup
    case enabled
    case engineKey
    case engineEndpoint
    case engineModel
    case speechAdvanced
    case advanced
    case endpoint
    case apiKey
    case model
    case customModel
    /// Set Up at rest, Cancel and Save while editing.
    case actions
    case reasoning
    case boostsVocabulary
    case timeout
    case instructions
    case expandedContext
  }

  enum RetirementAnswer: Equatable {
    case useDefault
    case keepInCustom
  }

  struct Upgrade {
    enum Acceptance {
      case switchTo(String)
      case addKey(CredentialProvider)
      case download(ModelAsset)
    }

    let title: String
    let message: String
    let previous: String
    let acceptance: Acceptance
    let requestScreenRecordingOnKeep: Bool
  }

  enum Target: Equatable {
    case profile
    case engine
    case download(ModelAsset)
    case enabled
    case engineKey
    case apiKey
    case speechAdvanced
    case advanced
    case edit(Field)
    case reset(Field)
    case field(Field)
    case loadModels
    case customModel
    case setUp
    case cancel
    case save
    case reasoning
    case boostsVocabulary
    case timeout
    case instructions
    case screenContextInfo
    case grantScreenRecording
    case expandedContext
  }

  /// `GET /v1/models` is a convenience. A gateway that does not serve it is not broken, so a
  /// failed listing is a caption beside a Custom field, not an error to fix.
  enum ModelListing: Equatable {
    case notLoaded
    case loading
    case loaded([String])
    case unavailable(String)
  }

  enum ModelChoice: Equatable {
    case listed(String)
    case custom
  }

  /// What a profile says beside its name in the picker. A problem costs the user a dictation or
  /// its cleanup; a note is only worth knowing.
  enum Status: Equatable {
    case ready
    case problem(String)
    case note(String)
  }

  struct Failure: Equatable {
    let field: Field
    let message: String
  }

  /// What a Save proved. Endpoint and model are optional because Custom on Scribe may save speech
  /// overrides while cleanup is unconfigured.
  struct Saved: Equatable {
    let endpoint: URL?
    let model: String?
    var speech: HostedASREngine.Configuration?
  }

  /// The endpoint's facts while they are being changed. Nothing in here is anywhere else yet.
  struct Editor: Equatable {
    var endpointText: String
    var engineEndpointText = ""
    var engineModel = ""
    var modelChoice: ModelChoice
    var customModel: String
    var listing: ModelListing
    var isChecking = false
    var failure: Failure?
    /// The field asked to take the keys, and a count so asking twice is still a change.
    var focus: Field?
    var focusRequest = 0

    /// The model Save would write: whichever of the two fields the choice points at.
    var resolvedModel: String {
      switch modelChoice {
      case let .listed(model):
        model
      case .custom:
        customModel.trimmingCharacters(in: .whitespacesAndNewlines)
      }
    }

    var listedModels: [String] {
      guard case let .loaded(models) = listing else {
        return []
      }
      return models
    }

    mutating func requestFocus(_ field: Field) {
      focus = field
      focusRequest += 1
    }
  }

  struct Cursor: Equatable {
    var row: Row?
    var target = 0
  }

  @ObservableState struct State: Equatable {
    // MARK: Lifecycle

    init(settings: Shared<MiniWhisperSettings>, health: Shared<AppHealth>) {
      _settings = settings
      _health = health
      instructions = settings.wrappedValue.additionalInstructions
    }

    // MARK: Internal

    static let timeoutPresets: [TimeInterval] = [5, 10, 20, 30]

    @Shared var settings: MiniWhisperSettings
    @Shared var health: AppHealth
    /// Empty until the library first answers, and an asset nobody has heard about yet is not
    /// reported missing.
    var assets: [ModelAsset: AssetState] = [:]
    /// The last successful listing per endpoint, so a configured model reads as the listed choice
    /// it was rather than as typed text the moment the editor opens.
    @Shared(.modelListings) var modelListings: [String: [String]] = [:]
    var instructions: String
    /// Enough of each stored key to recognise it, per service. Read from the Keychain itself, never
    /// from settings, so the file and the keychain cannot disagree; nil until it has answered.
    var storedKeys: [Credential: String]?
    var editor: Editor?
    var isCleanupExpanded = false
    var isSpeechExpanded = false
    var cursor = Cursor()
    /// The field the user is typing in, if any. The window's letter keys are the pane's grammar
    /// everywhere except inside a field, where they are just letters.
    var editingField: Row?
    /// Return has to reach controls that only answer to a click or a first-responder change, and
    /// a view cannot be told to do the same thing twice by a value that stays the same.
    var profileActivation = 0
    var engineActivation = 0
    var timeoutActivation = 0
    var reasoningActivation = 0
    /// Set by the app while a recording runs, which holds the profile picker still.
    var isRecording = false
    var screenContextActivation = 0
    /// Read when the pane opens and whenever the app comes back to the front, which is how the
    /// user returns from granting it in System Settings.
    var hasScreenRecording = true
    var isScreenContextInfoPresented = false

    var modelActivation = 0
    var instructionsActivation = 0

    /// Without Screen Recording nothing is read, so every profile shows Off until the grant
    /// brings back what the profile would read.
    var screenContextMode: ScreenContextMode {
      hasScreenRecording ? settings.profiles.screenContextMode(for: profile.id) : .off
    }

    var profile: Profile {
      settings.activeProfile
    }

    var upgrade: Upgrade? {
      let needsGoogleKey = storedKeys?[Credential(.google)] == nil
      return switch settings.profiles.retirement {
      case .hydrogen:
        Upgrade(
          title: "Gemini Helium is available",
          message: "Helium was faster than Hydrogen in our cleanup tests. "
            + "Do you want to update \(profile.name) to use it?",
          previous: "Hydrogen", acceptance: .switchTo("Helium"),
          requestScreenRecordingOnKeep: false,
        )
      case .haiku:
        Upgrade(
          title: "Everyday now cleans up with Gemini",
          message: "Everyday now uses Gemini Helium for cleanup."
            + (needsGoogleKey ? " It needs a Google key." : ""),
          previous: "Claude Haiku",
          acceptance: needsGoogleKey ? .addKey(.google) : .switchTo("Gemini"),
          requestScreenRecordingOnKeep: true,
        )
      case .scribe:
        Upgrade(
          title: "Most accurate now runs on this Mac",
          message: "Cohere Transcribe 2 makes about as few mistakes as Scribe, is faster, and keeps "
            + "your audio on this Mac. It’s a 1.4 GB download.",
          previous: "ElevenLabs Scribe", acceptance: .download(.cohere),
          requestScreenRecordingOnKeep: false,
        )
      case nil:
        nil
      }
    }

    var credential: Credential? {
      profile.endpointLeg?.credential
    }

    var engineCredential: Credential? {
      profile.engineCredential
    }

    /// Custom has nothing to show until its first Save; every factory profile ships set up.
    var isSetUp: Bool {
      guard let leg = profile.endpointLeg else {
        return true
      }
      return leg.endpoint != nil && leg.model?.isEmpty == false
    }

    var isEditingField: Bool {
      editingField != nil
    }

    var timeout: TimeInterval {
      settings.cleanupTimeout
    }

    /// The limit only binds a profile that cleans at all.
    var showsTimeout: Bool {
      profile.cleanup != .none
    }

    /// Additional instructions reach a model that reads a prompt. S1-mini reads none.
    var hasPromptSurface: Bool {
      if case .endpoint = profile.cleanup {
        return true
      }
      return false
    }

    var showsCleanupConnection: Bool {
      profile.isCustom || isCleanupExpanded || profile.isEndpointOverridden || profile
        .isModelOverridden
    }

    /// Reasoning is written straight through, like the timeout, so it waits out an edit in
    /// progress rather than sitting under a Save it is not part of.
    var showsReasoning: Bool {
      hasPromptSurface && isSetUp && editor == nil
    }

    var showsSpeechConnection: Bool {
      isSpeechExpanded || settings.profiles.custom.speech != nil
    }

    var rows: [Row] {
      var rows: [Row] = [.profile]
      if profile.isCustom || profile.engine
        .assets
        .contains(where: { assets[$0]?.isDownloadable == true })
      {
        rows.append(.engine)
      }
      if engineCredential != nil {
        rows.append(.engineKey)
        rows += showsSpeechConnection ? [.engineEndpoint, .engineModel] : [.speechAdvanced]
      }
      if profile.isCustom, profile.engine.supportsBoost {
        rows.append(.boostsVocabulary)
      }
      if profile.cleanup == .local, assets[.s1Mini]?.isDownloadable == true {
        rows.append(.localCleanup)
      }
      if profile.isCustom, isSetUp {
        rows.append(.enabled)
      }
      if profile.endpointLeg != nil, isSetUp || editor != nil {
        if profile.isCustom {
          rows.append(.endpoint)
          if credential != nil, editor == nil {
            rows.append(.apiKey)
          }
          rows.append(.model)
        } else {
          if credential != nil {
            rows.append(.apiKey)
          }
          rows += showsCleanupConnection ? [.endpoint, .model] : [.advanced]
        }
        if editor?.modelChoice == .custom, showsCleanupConnection {
          rows.append(.customModel)
        }
        if editor != nil {
          rows.append(.actions)
        }
      } else if profile.endpointLeg != nil {
        rows.append(.actions)
      }
      if showsReasoning {
        rows += [.reasoning, .expandedContext]
      }
      if showsTimeout {
        rows.append(.timeout)
      }
      if hasPromptSurface {
        rows.append(.instructions)
      }
      return rows
    }

    var cursorRow: Row {
      guard let row = cursor.row, rows.contains(row) else {
        return rows[0]
      }
      return row
    }

    var targets: [Target] {
      let isEditing = editor != nil
      switch cursorRow {
      case .profile:
        return [.profile]
      case .engine:
        return (profile.isCustom ? [Target.engine] : []) + profile.engine
          .assets
          .filter { assets[$0]?.isDownloadable == true }
          .map(Target.download)
      case .localCleanup:
        return [.download(.s1Mini)]
      case .enabled:
        return [.enabled]
      case .speechAdvanced:
        return [.speechAdvanced]
      case .advanced:
        return [.advanced]
      case .engineKey:
        return [.engineKey]
      case .engineEndpoint:
        if isEditing {
          return [.field(.engineEndpoint)]
        }
        return [.edit(.engineEndpoint)] +
          (settings.profiles.custom.speech?.endpoint != nil ? [.reset(.engineEndpoint)] : [])
      case .engineModel:
        if isEditing {
          return [.field(.engineModel)]
        }
        return [.edit(.engineModel)] +
          (settings.profiles.custom.speech?.model != nil ? [.reset(.engineModel)] : [])
      case .endpoint:
        if isEditing {
          return [.field(.endpoint)]
        }
        return [.edit(.endpoint)] + (profile.isEndpointOverridden ? [.reset(.endpoint)] : [])
      case .apiKey:
        return [.apiKey]
      case .model:
        if isEditing {
          return [.field(.model), .loadModels]
        }
        return [.edit(.model)] + (profile.isModelOverridden ? [.reset(.model)] : [])
      case .customModel:
        return [.customModel]
      case .actions:
        return isEditing ? [.cancel, .save] : [.setUp]
      case .reasoning:
        return [.reasoning]
      case .boostsVocabulary:
        return [.boostsVocabulary]
      case .timeout:
        return [.timeout]
      case .instructions:
        return [.instructions]
      case .expandedContext:
        return [.screenContextInfo] + (hasScreenRecording ? [] : [.grantScreenRecording])
          + [.expandedContext]
      }
    }

    var cursorTarget: Target {
      targets[min(cursor.target, targets.count - 1)]
    }

    mutating func revealConnection(for field: Field) {
      switch field {
      case .engineEndpoint,
           .engineModel:
        isSpeechExpanded = true
      case .endpoint,
           .model:
        isCleanupExpanded = true
      }
    }

    /// Speech assets block dictation; cleanup assets only prevent the cleanup pass.
    func status(of profile: Profile) -> Status {
      for asset in profile.assets {
        switch assets[asset] {
        case .missing:
          return .problem("Needs \(asset.name)")
        case .failed:
          return .problem("\(asset.name) failed to download")
        case .downloading:
          return .problem("Downloading \(asset.name)")
        case .installed,
             nil:
          continue
        }
      }
      if let credential = profile.engineCredential, let storedKeys, storedKeys[credential] == nil {
        return .problem("Needs \(credential.keyPhrase)")
      }
      switch profile.cleanup {
      case .none:
        return .note("No cleanup")
      case .local:
        return .ready
      case let .endpoint(leg):
        if leg.endpoint == nil {
          return .problem("Needs an address")
        }
        if leg.model?.isEmpty != false {
          return .problem("Needs a model")
        }
        if let credential = leg.credential {
          // Non-provider hosts may run locally without a key.
          if !credential.isKeyOptional, let storedKeys, storedKeys[credential] == nil {
            return .problem("Needs \(credential.keyPhrase)")
          }
          if health.rejectedKeys.contains(credential) {
            return .problem("Cleanup key rejected")
          }
        }
        return .ready
      }
    }

    /// Everything the editor shows starts from what the active profile already holds.
    func makeEditor() -> Editor {
      let leg = profile.endpointLeg
      let model = leg?.model ?? ""
      var editor = Editor(
        endpointText: EndpointAddress.display(leg?.endpoint), modelChoice: .custom,
        customModel: model, listing: .notLoaded,
      )
      if engineCredential != nil {
        editor.engineEndpointText = settings.profiles.scribeConfiguration.endpoint.absoluteString
        editor.engineModel = settings.profiles.scribeConfiguration.model
      }
      if let endpoint = leg?.endpoint, let cached = modelListings[endpoint.absoluteString] {
        editor.listing = .loaded(cached)
        editor.modelChoice = cached.contains(model) ? .listed(model) : .custom
      }
      return editor
    }

    func row(for field: Field) -> Row {
      switch field {
      case .engineEndpoint:
        .engineEndpoint
      case .engineModel:
        .engineModel
      case .endpoint:
        .endpoint
      case .model:
        editor?.modelChoice == .custom ? .customModel : .model
      }
    }
  }

  enum Action: Equatable {
    case task
    case paneDisappeared
    case storedKeysRead([Credential: String])
    case profileSelected(ProfileID)
    case customEngineSelected(SpeechEngine)
    case enabledToggled(Bool)
    case boostsVocabularyToggled(Bool)
    case advancedRevealed
    case speechAdvancedRevealed
    case timeoutSelected(TimeInterval)
    case reasoningSelected(ReasoningEffort)
    case instructionsEdited(String)
    case screenContextSelected(ScreenContextMode)
    case screenContextInfoPresented(Bool)
    case screenRecordingRefreshed
    case screenRecordingObserved(Bool)
    case grantScreenRecordingTapped
    case retirementAnswered(RetirementAnswer)
    case keyTapped(Credential)
    case editTapped(Field)
    case resetTapped(Field)
    case endpointEdited(String)
    case engineEndpointEdited(String)
    case engineModelEdited(String)
    case modelSelected(ModelChoice)
    case customModelEdited(String)
    case loadModelsTapped
    case downloadTapped(ModelAsset)
    case modelsListed(discovered: URL?, ModelListing)
    case listingRefreshed(URL, [String])
    case saveTapped
    case saveSucceeded(Saved)
    case saveFailed(Failure)
    case cancelTapped
    case fieldFocusChanged(Row, Bool)
    case rowMoved(CursorMovement)
    case leftPressed
    case rightPressed
    case pressRequested
    case cursorHovered(Row)
    case assetsUpdated([ModelAsset: AssetState])
  }

  @Dependency(\.asrEngine) var asrEngine
  @Dependency(\.cleanup) var cleanupClient
  @Dependency(\.keychain) var keychain
  @Dependency(\.modelLibrary) var modelLibrary
  @Dependency(\.screenContext) var screenContext

  var body: some ReducerOf<Self> {
    Reduce { state, action in
      switch action {
      case .task:
        let credentials = Set(state.settings.profiles.lineup.flatMap(\.allCredentials))
        let assets = Effect<Action>.run { send in
          for await states in modelLibrary.states() {
            await send(.assetsUpdated(states))
          }
        }
        .cancellable(id: CancelID.assets, cancelInFlight: true)
        return .merge(assets, .concatenate(
          observeScreenRecording(),
          .run { send in
            var stored: [Credential: String] = [:]
            for credential in credentials {
              do {
                stored[credential] = try keychain.read(credential).map(KeyMask.prefix(of:))
              } catch {
                profilesPaneLogger.error(
                  "Key unreadable: \(error.localizedDescription, privacy: .public)",
                )
              }
            }
            await send(.storedKeysRead(stored))
          }
          .cancellable(id: CancelID.keys, cancelInFlight: true),
          refreshListing(state),
        ))
      // Leaving the pane is leaving the edit: a draft nobody can see is not one to keep.
      case .paneDisappeared:
        state.isCleanupExpanded = false
        state.isSpeechExpanded = false
        return .merge(
          discardEditor(&state),
          .cancel(id: CancelID.assets),
          .cancel(id: CancelID.refresh),
          .cancel(id: CancelID.keys),
        )
      case let .storedKeysRead(keys):
        state.storedKeys = keys
        return .none
      case let .profileSelected(id):
        guard id != state.settings.profiles.active else {
          return .none
        }
        let discard = discardEditor(&state)
        state.$settings.withLock { $0.profiles.active = id }
        state.isCleanupExpanded = false
        state.isSpeechExpanded = false
        return .merge(discard, refreshListing(state))
      case let .customEngineSelected(engine):
        guard state.profile.isCustom, engine != state.settings.profiles.custom.engine else {
          return .none
        }
        let discard = discardEditor(&state)
        state.$settings.withLock { $0.profiles.custom.engine = engine }
        state.isSpeechExpanded = false
        let clamp = clampTarget(&state)
        guard let credential = state.engineCredential, state.storedKeys?[credential] == nil else {
          return .merge(discard, clamp)
        }
        let existing = state.storedKeys ?? [:]
        return .merge(discard, clamp, .run { send in
          var updated = existing
          if let secret = try? keychain.read(credential) {
            updated[credential] = KeyMask.prefix(of: secret)
          }
          await send(.storedKeysRead(updated))
        })
      case .advancedRevealed:
        state.isCleanupExpanded = true
        state.cursor = Cursor(row: .endpoint)
        return .none
      case .speechAdvancedRevealed:
        state.isSpeechExpanded = true
        state.cursor = Cursor(row: .engineEndpoint)
        return .none
      case let .enabledToggled(enabled):
        state.$settings.withLock { $0.profiles.custom.cleanupEnabled = enabled }
        return clampTarget(&state)
      case let .boostsVocabularyToggled(enabled):
        state.$settings.withLock { $0.profiles.custom.boostsVocabulary = enabled }
        return .none
      case let .timeoutSelected(timeout):
        state.$settings.withLock { $0.setCleanupTimeout(timeout) }
        return .none
      case let .reasoningSelected(effort):
        let id = state.profile.id
        state.$settings.withLock { $0.profiles.setReasoningEffort(effort, for: id) }
        return .none
      case let .instructionsEdited(text):
        state.instructions = text
        state.$settings.withLock { $0.additionalInstructions = text }
        return .none
      // Without the grant Off is the only mode on offer, and choosing it is not choosing it over
      // Text: the profile goes back to its default once the grant arrives.
      case let .screenContextSelected(mode):
        guard state.hasScreenRecording else {
          return .none
        }
        let id = state.profile.id
        state.$settings.withLock { $0.profiles.setScreenContextMode(mode, for: id) }
        return .none
      case let .screenContextInfoPresented(isPresented):
        state.isScreenContextInfoPresented = isPresented
        return .none
      case .screenRecordingRefreshed:
        return observeScreenRecording()
      case let .screenRecordingObserved(granted):
        state.hasScreenRecording = granted
        return .none
      // Every mode but Off waits on this button rather than asking when it is picked.
      case .grantScreenRecordingTapped:
        return .run { _ in await screenContext.requestScreenRecording() }
      // Keys are app-wide, so none of these moves a Keychain item.
      case let .retirementAnswered(answer):
        guard let upgrade = state.upgrade else {
          preconditionFailure("No profile upgrade pending")
        }
        switch answer {
        case .useDefault:
          state.$settings.withLock { $0.profiles.finishRetirement() }
          switch upgrade.acceptance {
          case .switchTo:
            return .none
          case let .addKey(provider):
            return .send(.keyTapped(Credential(provider)))
          case let .download(asset):
            return .send(.downloadTapped(asset))
          }
        case .keepInCustom:
          state.$settings.withLock { $0.profiles.keepRetiredInCustom() }
          return .merge(
            .send(.profileSelected(.custom)),
            upgrade.requestScreenRecordingOnKeep
              ? .run { _ in await screenContext.requestScreenRecording() } : .none,
          )
        }
      case let .editTapped(field):
        if state.editor == nil {
          state.editor = state.makeEditor()
        }
        state.revealConnection(for: field)
        state.editor?.requestFocus(field)
        state.cursor = Cursor(row: state.row(for: field))
        return .none
      // A reset is an edit back to the factory value, so it is proven like any other.
      case let .resetTapped(field):
        state.revealConnection(for: field)
        var editor = state.makeEditor()
        switch field {
        case .engineEndpoint:
          guard state.engineCredential != nil else {
            return .none
          }
          editor.engineEndpointText = HostedASREngine.Configuration.scribe.endpoint.absoluteString
        case .engineModel:
          guard state.engineCredential != nil else {
            return .none
          }
          editor.engineModel = HostedASREngine.Configuration.scribe.model
        case .endpoint:
          guard let factory = state.profile.factory else {
            return .none
          }
          editor.endpointText = factory.endpoint.absoluteString
        case .model:
          guard let factory = state.profile.factory else {
            return .none
          }
          editor.modelChoice =
            editor.listedModels.contains(factory.model) ? .listed(factory.model) : .custom
          editor.customModel = factory.model
        }
        state.editor = editor
        return save(&state)
      case let .endpointEdited(text):
        state.editor?.endpointText = text
        return .none
      case let .engineEndpointEdited(text):
        state.editor?.engineEndpointText = text
        return .none
      case let .engineModelEdited(text):
        state.editor?.engineModel = text
        return .none
      case let .modelSelected(choice):
        state.editor?.modelChoice = choice
        return clampTarget(&state)
      case let .customModelEdited(text):
        state.editor?.customModel = text
        return .none
      case .loadModelsTapped:
        guard let editor = state.editor else {
          return .none
        }
        guard let endpoint = EndpointAddress.conform(editor.endpointText) else {
          state.editor?.listing = .unavailable("Enter the address first.")
          return .none
        }
        state.editor?.listing = .loading
        let candidates = EndpointAddress.candidates(for: endpoint)
        let model = editor.resolvedModel
        let credential = Credential(endpoint: endpoint)
        return .run { send in
          let apiKey = try keychain.read(credential)
          let outcome = await probe(candidates, model: model) { configuration in
            switch await cleanupClient.listModels(configuration, apiKey) {
            case let .models(models):
              .answered(models)
            case .cancelled:
              .cancelled
            case let .unavailable(failure):
              .failed(failure)
            }
          }
          switch outcome {
          case let .answered(base, models):
            let discovered = base == endpoint ? nil : base
            guard !models.isEmpty else {
              await send(.modelsListed(
                discovered: discovered, .unavailable("This endpoint lists no models."),
              ))
              return
            }
            await send(.listingRefreshed(base, models.sorted()))
            await send(.modelsListed(discovered: discovered, .loaded(models.sorted())))
          case .cancelled:
            await send(.modelsListed(discovered: nil, .notLoaded))
          case let .exhausted(failures):
            let reason = candidates.count > 1 && failures.allSatisfy(\.isNotFound)
              ? "Couldn’t find an OpenAI-compatible API at that address."
              : "This endpoint doesn’t list its models."
            await send(.modelsListed(discovered: nil, .unavailable(reason)))
          }
        } catch: { error, send in
          profilesPaneLogger.error(
            "Key unreadable: \(error.localizedDescription, privacy: .public)",
          )
          await send(.modelsListed(
            discovered: nil, .unavailable("Couldn’t read the key from the Keychain."),
          ))
        }
        .cancellable(id: CancelID.listing, cancelInFlight: true)
      case let .modelsListed(discovered, listing):
        guard var editor = state.editor else {
          return .none
        }
        // Whatever base answered is the one Save will prove, so it is the one the field says.
        if let discovered {
          editor.endpointText = discovered.absoluteString
        }
        editor.listing = listing
        // A model already chosen is now a listed one, and one the listing no longer offers is
        // shown as what it now is: text. A listing that failed leaves the Custom field open with
        // what was typed still in it.
        let model = editor.resolvedModel
        if case let .loaded(models) = listing, models.contains(model) {
          editor.modelChoice = .listed(model)
        } else if listing != .loading, listing != .notLoaded {
          editor.customModel = model
          editor.modelChoice = .custom
        }
        state.editor = editor
        return clampTarget(&state)
      // The quiet refresh only ever adds what the cache lacked; it never takes over a listing the
      // user is waiting on, and never says anything when it fails.
      case let .listingRefreshed(endpoint, models):
        state.$modelListings.withLock { $0[endpoint.absoluteString] = models }
        guard let editor = state.editor,
              EndpointAddress.conform(editor.endpointText) == endpoint,
              editor.listing != .loading
        else {
          return .none
        }
        return .send(.modelsListed(discovered: nil, .loaded(models)))
      case .saveTapped:
        return save(&state)
      case let .saveSucceeded(saved):
        let id = state.profile.id
        let wasSetUp = state.isSetUp
        state.$settings.withLock {
          if let endpoint = saved.endpoint, let model = saved.model {
            $0.profiles.setEndpoint(endpoint, for: id)
            $0.profiles.setModel(model, for: id)
            // Setting Custom up is asking for its cleanup; turning it off later is a separate say.
            if id == .custom, !wasSetUp {
              $0.profiles.custom.cleanupEnabled = true
            }
          }
          if let speech = saved.speech {
            let factory = HostedASREngine.Configuration.scribe
            $0.profiles.custom.speech = speech == factory ? nil : EndpointOverride(
              endpoint: speech.endpoint == factory.endpoint ? nil : speech.endpoint,
              model: speech.model == factory.model ? nil : speech.model,
            )
          }
        }
        // The endpoint just answered with this credential, whatever the last dictation was told.
        if let credential = state.credential {
          state.$health.withLock { _ = $0.rejectedKeys.remove(credential) }
        }
        state.editor = nil
        state.editingField = nil
        _ = clampTarget(&state)
        return .none
      case let .saveFailed(failure):
        guard state.editor?.isChecking == true else {
          return .none
        }
        state.editor?.isChecking = false
        state.editor?.failure = failure
        state.revealConnection(for: failure.field)
        state.editor?.requestFocus(failure.field)
        state.cursor = Cursor(row: state.row(for: failure.field))
        return .none
      // The first Cancel stops a check and keeps what was typed; the next one throws it away.
      case .cancelTapped:
        guard state.editor?.isChecking != true else {
          state.editor?.isChecking = false
          return .cancel(id: CancelID.verification)
        }
        return discardEditor(&state)
      case let .fieldFocusChanged(row, isFocused):
        if isFocused {
          state.editingField = row
          state.cursor = Cursor(row: row)
        } else if state.editingField == row {
          state.editingField = nil
        }
        return .none
      case let .rowMoved(movement):
        let rows = state.rows
        guard let current = rows.firstIndex(of: state.cursorRow) else {
          return .none
        }
        let offset = movement == .next ? 1 : -1
        state.cursor = Cursor(row: rows[min(max(current + offset, 0), rows.count - 1)])
        return .none
      case .leftPressed:
        state.cursor.target = max(state.cursor.target - 1, 0)
        return .none
      case .rightPressed:
        state.cursor.target = min(state.cursor.target + 1, state.targets.count - 1)
        return .none
      case .pressRequested:
        switch state.cursorTarget {
        case .profile:
          state.profileActivation += 1
          return .none
        case .engine:
          state.engineActivation += 1
          return .none
        case let .download(asset):
          return .send(.downloadTapped(asset))
        case .enabled:
          return .send(.enabledToggled(!state.settings.profiles.custom.cleanupEnabled))
        case .engineKey:
          return state.engineCredential.map { .send(.keyTapped($0)) } ?? .none
        case .apiKey:
          return state.credential.map { .send(.keyTapped($0)) } ?? .none
        case .speechAdvanced:
          return .send(.speechAdvancedRevealed)
        case .advanced:
          return .send(.advancedRevealed)
        case let .edit(field):
          return .send(.editTapped(field))
        case let .reset(field):
          return .send(.resetTapped(field))
        case .field(.model):
          state.modelActivation += 1
          return .none
        case let .field(field):
          state.editor?.requestFocus(field)
          return .none
        case .customModel:
          state.editor?.requestFocus(.model)
          return .none
        case .loadModels:
          return .send(.loadModelsTapped)
        case .setUp:
          return .send(.editTapped(.endpoint))
        case .cancel:
          return .send(.cancelTapped)
        case .save:
          return .send(.saveTapped)
        case .boostsVocabulary:
          return .send(.boostsVocabularyToggled(!state.settings.profiles.custom.boostsVocabulary))
        case .reasoning:
          state.reasoningActivation += 1
          return .none
        case .timeout:
          state.timeoutActivation += 1
          return .none
        case .instructions:
          state.instructionsActivation += 1
          return .none
        case .expandedContext:
          state.screenContextActivation += 1
          return .none
        case .screenContextInfo:
          state.isScreenContextInfoPresented.toggle()
          return .none
        case .grantScreenRecording:
          return .send(.grantScreenRecordingTapped)
        }
      case let .cursorHovered(row):
        guard state.rows.contains(row) else {
          return .none
        }
        state.cursor = Cursor(row: row)
        return .none
      case let .assetsUpdated(assets):
        state.assets = assets
        return .none
      case .downloadTapped,
           .keyTapped:
        return .none
      }
    }
  }

  // MARK: Private

  /// How one candidate base answered a question. The client's two questions return different
  /// shapes for the same three outcomes, so the pane names the three once.
  private enum Answer<Success> {
    case answered(Success)
    case cancelled
    case failed(CleanupFailure)
  }

  /// What walking the candidate bases came to.
  private enum Probe<Success> {
    case answered(URL, Success)
    case cancelled
    case exhausted([CleanupFailure])
  }

  private enum CancelID {
    case verification
    case listing
    case refresh
    case assets
    case keys
  }

  /// Save proves the endpoint, not a dictation, so it runs on the verification budget rather than
  /// the user's own time limit, and the prompt's instructions have no bearing on it.
  private static func configuration(endpoint: URL, model: String) -> CleanupConfiguration {
    CleanupConfiguration(
      endpoint: endpoint, model: model, reasoningEffort: .modelDecides,
      timeout: CleanupConfiguration.verificationTimeout,
      additionalInstructions: "",
    )
  }

  /// One sentence under the one field it blames. A bare host that answered nowhere is a failure
  /// of discovery, and a 404 while probing only says "not here"; any other failure is the
  /// endpoint speaking, and it is reported as itself.
  private static func failure(
    _ failures: [CleanupFailure], endpoint: URL, model: String, sentKey: Bool,
  ) -> Failure {
    let host = endpoint.port.map { "\(endpoint.host() ?? ""):\($0)" } ?? endpoint.host() ?? ""
    let speaking = failures.first { !$0.isNotFound }
    guard let failure = speaking ?? failures.first else {
      return Failure(field: .endpoint, message: "That endpoint didn’t answer.")
    }
    if failure.rejectsKey {
      return sentKey
        ? Failure(field: .endpoint, message: "Invalid key. Replace it in Models.")
        : Failure(field: .endpoint, message: "This endpoint needs an API key. Add one in Models.")
    }
    switch failure {
    case .unreachable,
         .timedOut:
      return Failure(field: .endpoint, message: "Couldn’t reach \(host).")
    case let .httpStatus(404, message):
      if message?.localizedCaseInsensitiveContains("model") == true {
        return Failure(field: .model, message: "\(host) has no model ‘\(model)’.")
      }
      return Failure(
        field: .endpoint, message: failures.count > 1
          ? "Couldn’t find an OpenAI-compatible API at that address."
          : "\(host) has no chat completions endpoint.",
      )
    case let .httpStatus(code, message):
      return Failure(
        field: .endpoint, message: message ?? "That endpoint answered with HTTP \(code).",
      )
    case .degenerateResponse,
         .malformedResponse,
         .localModel,
         .keyUnreadable:
      return Failure(
        field: .endpoint, message: "That endpoint didn’t answer like an OpenAI-compatible one.",
      )
    }
  }

  /// Proves the draft, and only then stores it: the address and model the endpoint answered at.
  /// When no key is stored yet for a service that asks for auth, the reachable address still saves
  /// so the user can add its key in Models rather than hitting a deadlock.
  private func save(_ state: inout State) -> Effect<Action> {
    guard var editor = state.editor, !editor.isChecking else {
      return .none
    }
    func fail(_ field: Field, _ message: String) -> Effect<Action> {
      editor.failure = Failure(field: field, message: message)
      editor.requestFocus(field)
      state.editor = editor
      state.revealConnection(for: field)
      state.cursor = Cursor(row: state.row(for: field))
      return .none
    }
    let hasCleanupDraft = state.isSetUp
      || !editor.endpointText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      || !editor.resolvedModel.isEmpty
    var endpoint: URL?
    var model: String?
    if hasCleanupDraft {
      guard let conformed = EndpointAddress.conform(editor.endpointText) else {
        return fail(.endpoint, "Enter an address like https://gateway.example/v1.")
      }
      let resolved = editor.resolvedModel
      guard !resolved.isEmpty else {
        return fail(.model, "Choose a model, or enter one.")
      }
      editor.endpointText = conformed.absoluteString
      endpoint = conformed
      model = resolved
    }
    var speech: HostedASREngine.Configuration?
    if state.engineCredential != nil {
      guard let address = EndpointAddress.conform(editor.engineEndpointText) else {
        return fail(.engineEndpoint, "Enter the full speech-to-text URL.")
      }
      let speechModel = editor.engineModel.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !speechModel.isEmpty else {
        return fail(.engineModel, "Enter a model ID.")
      }
      editor.engineEndpointText = address.absoluteString
      editor.engineModel = speechModel
      speech = .init(endpoint: address, model: speechModel)
    }
    guard endpoint != nil || speech != nil else {
      return fail(.endpoint, "Enter an address like https://gateway.example/v1.")
    }
    let speechChanged = speech != nil && speech != state.settings.profiles.scribeConfiguration
    editor.isChecking = true
    editor.failure = nil
    state.editor = editor
    let cleanupEndpoint = endpoint
    let cleanupModel = model
    return .run { [speech] send in
      if let speech, speechChanged {
        let speechCredential = Credential(endpoint: speech.endpoint)
        if let engineKey = try keychain.read(speechCredential) {
          do {
            try await asrEngine.verifyHosted(speech, engineKey)
          } catch ASREngineError.credentialRejected {
            await send(.saveFailed(Failure(
              field: .engineEndpoint, message: "Invalid key. Replace it in Models.",
            )))
            return
          } catch is URLError {
            await send(.saveFailed(Failure(
              field: .engineEndpoint, message: "Couldn’t reach the speech endpoint.",
            )))
            return
          } catch let ASREngineError.hostedFailure(status, message) {
            let field: Field = message.contains("model_id") ? .engineModel : .engineEndpoint
            await send(.saveFailed(Failure(
              field: field, message: field == .engineModel
                ? "The speech endpoint has no model ‘\(speech.model)’."
                : "The speech endpoint refused this request (HTTP \(status)).",
            )))
            return
          } catch {
            profilesPaneLogger.error(
              "Engine endpoint check failed: \(error.localizedDescription, privacy: .public)",
            )
            await send(.saveFailed(Failure(
              field: .engineEndpoint,
              message: "Couldn’t check the speech endpoint.",
            )))
            return
          }
        }
      }
      guard let cleanupEndpoint, let cleanupModel else {
        await send(.saveSucceeded(Saved(endpoint: nil, model: nil, speech: speech)))
        return
      }
      let cleanupCredential = Credential(endpoint: cleanupEndpoint)
      let candidates = EndpointAddress.candidates(for: cleanupEndpoint)
      let apiKey = try keychain.read(cleanupCredential)
      let outcome = await probe(candidates, model: cleanupModel) { configuration in
        switch await cleanupClient.verify(configuration, apiKey) {
        case .verified:
          .answered(())
        case .cancelled:
          .cancelled
        case let .failed(failure):
          .failed(failure)
        }
      }
      switch outcome {
      case let .answered(base, _):
        await send(.saveSucceeded(Saved(endpoint: base, model: cleanupModel, speech: speech)))
      case .cancelled:
        return
      case let .exhausted(failures):
        if apiKey == nil,
           let reachableBase = zip(candidates, failures).first(where: { $0.1.rejectsKey })?.0
        {
          await send(.saveSucceeded(
            Saved(endpoint: reachableBase, model: cleanupModel, speech: speech),
          ))
          return
        }
        await send(.saveFailed(
          Self.failure(
            failures,
            endpoint: cleanupEndpoint,
            model: cleanupModel,
            sentKey: apiKey != nil,
          ),
        ))
      }
    } catch: { error, send in
      profilesPaneLogger.error("Key unreadable: \(error.localizedDescription, privacy: .public)")
      await send(.saveFailed(Failure(
        field: .endpoint, message: "Couldn’t read the key from the Keychain.",
      )))
    }
    .cancellable(id: CancelID.verification, cancelInFlight: true)
  }

  /// Tries each candidate base in turn and stops at the first that answers. Whichever base that
  /// is comes back with the answer, because it is the base the client will use from here on.
  private func probe<Success>(
    _ candidates: [URL], model: String,
    ask: (CleanupConfiguration) async -> Answer<Success>,
  ) async -> Probe<Success> {
    var failures: [CleanupFailure] = []
    for base in candidates {
      switch await ask(Self.configuration(endpoint: base, model: model)) {
      case let .answered(success):
        return .answered(base, success)
      case .cancelled:
        return .cancelled
      case let .failed(failure):
        profilesPaneLogger.error(
          """
          Cleanup probe failed at \(base.absoluteString, privacy: .public): \
          \(failure.localizedDescription, privacy: .public)
          """,
        )
        failures.append(failure)
      }
    }
    return .exhausted(failures)
  }

  /// Refetches the active endpoint's listing behind the cached one, quietly: a gateway that cannot
  /// list its models has nothing to report to a user who never asked it to.
  private func refreshListing(_ state: State) -> Effect<Action> {
    guard let leg = state.profile.endpointLeg, let endpoint = leg.endpoint,
          let credential = leg.credential
    else {
      return .none
    }
    let configuration = Self.configuration(endpoint: endpoint, model: leg.model ?? "")
    return .run { send in
      let apiKey = (try? keychain.read(credential)) ?? nil
      // A known provider will only refuse a request without its key.
      if apiKey == nil, !credential.isKeyOptional {
        return
      }
      guard case let .models(models) = await cleanupClient.listModels(configuration, apiKey),
            !models.isEmpty
      else {
        return
      }
      await send(.listingRefreshed(endpoint, models.sorted()))
    }.cancellable(id: CancelID.refresh, cancelInFlight: true)
  }

  private func discardEditor(_ state: inout State) -> Effect<Action> {
    state.editor = nil
    state.editingField = nil
    _ = clampTarget(&state)
    return .merge(.cancel(id: CancelID.verification), .cancel(id: CancelID.listing))
  }

  private func observeScreenRecording() -> Effect<Action> {
    .run { send in await send(.screenRecordingObserved(screenContext.hasScreenRecording())) }
  }

  private func clampTarget(_ state: inout State) -> Effect<Action> {
    state.cursor.target = min(state.cursor.target, state.targets.count - 1)
    return .none
  }
}

private extension Profile {
  /// Every service the profile could hold a key for, whether or not its cleanup is on.
  var allCredentials: [Credential] {
    [engineCredential, endpointLeg?.credential].compactMap(\.self)
  }
}

private extension CleanupFailure {
  var isNotFound: Bool {
    if case .httpStatus(404, _) = self {
      return true
    }
    return false
  }
}
