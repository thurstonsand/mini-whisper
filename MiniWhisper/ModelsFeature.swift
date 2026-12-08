import AppSettings
import ASREngine
import ComposableArchitecture
import Foundation
import ModelLibrary
import OSLog
import TranscriptCleanup

private let modelsPaneLogger = Logger(
  subsystem: "com.thurstonsand.MiniWhisper", category: "models-pane",
)

// MARK: - ModelsFeature

/// The Models pane: every profile wired to what it runs on, the one home for what is on disk, and
/// the one home for app-wide service keys. Nothing is deleted implicitly, so this is the only place
/// a model or a key goes away.
@Reducer struct ModelsFeature {
  // MARK: Internal

  enum CursorMovement: Equatable {
    case previous
    case next
  }

  enum Row: Hashable {
    case profile(ProfileID)
    case asset(ModelAsset)
    case service(Credential)
  }

  /// Something a profile's leg runs on: a model on this Mac, or a service off it.
  enum Component: Hashable {
    case asset(ModelAsset)
    case service(Credential)
  }

  enum Leg: Hashable {
    case speech
    case cleanup
  }

  @ObservableState struct State: Equatable {
    // MARK: Lifecycle

    init(settings: Shared<MiniWhisperSettings>, health: Shared<AppHealth>) {
      _settings = settings
      _health = health
    }

    // MARK: Internal

    @Shared var settings: MiniWhisperSettings
    @Shared var health: AppHealth
    /// Empty until the library first answers, and an asset nobody has heard about yet is not
    /// reported missing.
    var assets: [ModelAsset: AssetState] = [:]
    /// The asset whose deletion is waiting on the user, because the active profile needs it.
    var pendingDeletion: ModelAsset?
    /// What the last Delete or Download could not do.
    var assetFailure: String?
    var cursor: Row?
    var previewProfile: ProfileID?
    var isKeyboardPreview = false
    /// Key prefixes by service credential. Nil until the Keychain has been read.
    var storedKeys: [Credential: String]?
    @Presents var keyEditor: KeyEditorFeature.State?

    /// Services shown under "Off this Mac": every service referenced by a profile, plus any known
    /// provider that still holds a key in the Keychain.
    var services: [Credential] {
      var list: [Credential] = []
      for profile in settings.profiles.lineup {
        if let engineCredential = profile.engineCredential, !list.contains(engineCredential) {
          list.append(engineCredential)
        }
        if let credential = profile.endpointLeg?.credential, !list.contains(credential) {
          list.append(credential)
        }
      }
      if let storedKeys {
        for provider in CredentialProvider.allCases {
          let credential = Credential(provider)
          if storedKeys[credential] != nil, !list.contains(credential) {
            list.append(credential)
          }
        }
      }
      return list
    }

    var rows: [Row] {
      ProfileID.allCases.map(Row.profile)
        + ModelAsset.allCases.filter { isDeletable($0) || isDownloadable($0) }.map(Row.asset)
        + services.map(Row.service)
    }

    var cursorRow: Row {
      guard let cursor, rows.contains(cursor) else {
        return .profile(settings.profiles.active)
      }
      return cursor
    }

    func uses(_ component: Component, profile id: ProfileID) -> Bool {
      let profile = settings.profiles.profile(id)
      return [.speech, .cleanup].contains { self.component($0, of: profile) == component }
    }

    func keyProblem(_ component: Component) -> String? {
      guard case let .service(credential) = component else {
        return nil
      }
      return keyProblem(for: credential)
    }

    func keyProblem(for credential: Credential) -> String? {
      if health.rejectedKeys.contains(credential) {
        return "Key rejected"
      }
      guard !credential.isKeyOptional, let storedKeys else {
        return nil
      }
      return storedKeys[credential] == nil ? "No key" : nil
    }

    func isBroken(_ component: Component) -> Bool {
      switch component {
      case let .asset(asset):
        assets[asset]?.isInstalled == false
      case let .service(credential):
        keyProblem(for: credential) != nil
      }
    }

    func component(_ leg: Leg, of profile: Profile) -> Component? {
      switch leg {
      case .speech:
        if let engineCredential = profile.engineCredential {
          return .service(engineCredential)
        }
        return profile.engine.assets.first(where: { $0 != .gate }).map(Component.asset)
      case .cleanup:
        switch profile.cleanup {
        case .none:
          return nil
        case .local:
          return .asset(.s1Mini)
        case let .endpoint(leg):
          return leg.credential.map(Component.service)
        }
      }
    }

    /// Models wired to this service across the lineup, deduplicated in lineup order.
    func modelsSummary(for credential: Credential) -> String {
      var names: [String] = []
      for profile in settings.profiles.lineup {
        if profile.engineCredential == credential {
          let name = settings.profiles.custom.speech?.model ?? "Scribe v2"
          if !names.contains(name) {
            names.append(name)
          }
        }
        if case let .endpoint(leg) = profile.cleanup, leg.credential == credential,
           let model = leg.model, !model.isEmpty, !names.contains(model)
        {
          names.append(model)
        }
      }
      return names.isEmpty ? "Unused" : names.joined(separator: " · ")
    }

    func profilesUsing(_ credential: Credential) -> [Profile] {
      settings.profiles.lineup.filter { $0.credentials.contains(credential) }
    }

    func makeKeyEditor(for credential: Credential) -> KeyEditorFeature.State {
      KeyEditorFeature.State(
        credential: credential,
        usedBy: profilesUsing(credential).map(\.name),
        storedPrefix: storedKeys?[credential],
        verificationTarget: verificationTarget(for: credential),
      )
    }

    /// Who needs the asset, short enough for a row: one profile by name, more by count. The wires
    /// say which ones.
    func users(of asset: ModelAsset) -> String {
      let users = settings.profiles.lineup.filter { $0.assets.contains(asset) }
      switch users.count {
      case 0:
        return "Not used by any profile"
      case 1:
        return users[0].name
      case ProfileID.allCases.count:
        return "Every profile"
      default:
        return "\(users.count) profiles"
      }
    }

    /// Only an installed asset can be deleted, and not one any engine is loading right now:
    /// pulling its files mid-compile would turn a setup into a failure, and a setup outlives a
    /// switch to another profile.
    func isDeletable(_ asset: ModelAsset) -> Bool {
      guard assets[asset]?.isInstalled == true else {
        return false
      }
      return !SpeechEngine.allCases.contains {
        $0.assets.contains(asset) && health.readinessByEngine[$0]?.isSetupInProgress == true
      }
    }

    func isDownloadable(_ asset: ModelAsset) -> Bool {
      assets[asset]?.isDownloadable == true
    }

    /// Losing what the active profile runs on is the one deletion worth a question.
    func asksBeforeDeleting(_ asset: ModelAsset) -> Bool {
      settings.activeProfile.assets.contains(asset)
    }

    // MARK: Private

    private func verificationTarget(
      for credential: Credential,
    ) -> KeyEditorFeature.VerificationTarget? {
      if credential.provider == .elevenlabs
        || settings.profiles.lineup.contains(where: { $0.engineCredential == credential })
      {
        return .hostedSpeech(settings.profiles.scribeConfiguration)
      }
      for profile in settings.profiles.lineup {
        if let leg = profile.endpointLeg, leg.credential == credential,
           let endpoint = leg.endpoint, let model = leg.model, !model.isEmpty
        {
          return .cleanup(
            CleanupConfiguration(
              endpoint: endpoint, model: model, reasoningEffort: .modelDecides,
              timeout: CleanupConfiguration.verificationTimeout, additionalInstructions: "",
            ),
          )
        }
      }
      switch credential.provider {
      case .google:
        guard let factory = settings.profiles.profile(.everyday).factory else {
          return nil
        }
        return .cleanup(
          CleanupConfiguration(
            endpoint: factory.endpoint, model: factory.model, reasoningEffort: .modelDecides,
            timeout: CleanupConfiguration.verificationTimeout, additionalInstructions: "",
          ),
        )
      case .cerebras:
        guard let factory = settings.profiles.profile(.cerebras).factory else {
          return nil
        }
        return .cleanup(
          CleanupConfiguration(
            endpoint: factory.endpoint, model: factory.model, reasoningEffort: .modelDecides,
            timeout: CleanupConfiguration.verificationTimeout, additionalInstructions: "",
          ),
        )
      case .anthropic:
        return .cleanup(
          CleanupConfiguration(
            endpoint: HaikuRetirement.endpoint, model: HaikuRetirement.model,
            reasoningEffort: .modelDecides, timeout: CleanupConfiguration.verificationTimeout,
            additionalInstructions: "",
          ),
        )
      case .elevenlabs,
           nil:
        return nil
      }
    }
  }

  enum Action: Equatable {
    case task
    case paneDisappeared
    case assetsUpdated([ModelAsset: AssetState])
    case storedKeysRead([Credential: String])
    case cursorHovered(Row)
    case pointerExited
    case previewCleared
    case rowMoved(CursorMovement)
    case pressRequested
    case editKeyTapped(Credential)
    case keyEditor(PresentationAction<KeyEditorFeature.Action>)
    case deleteTapped(ModelAsset)
    case downloadTapped(ModelAsset)
    case deletionConfirmed
    case deletionCancelled
    case assetDeletionFailed(String)
    case assetDownloadFailed(String)
    case delegate(Delegate)

    // MARK: Internal

    enum Delegate: Equatable {
      /// The app owns deletion, because the engine has to let go of an asset before its files go.
      case deleteAsset(ModelAsset)
      /// The app owns downloads too: one the active engine needs is its repair, not the pane's.
      case downloadAsset(ModelAsset)
      /// A service key was saved or removed, so the app re-evaluates cleanup and hosted engines.
      case keysChanged(Set<Credential>)
    }
  }

  @Dependency(\.modelLibrary) var modelLibrary
  @Dependency(\.keychain) var keychain

  var body: some ReducerOf<Self> {
    Reduce { state, action in
      switch action {
      case .task:
        var credentials = Set(state.settings.profiles.lineup.flatMap {
          [$0.engineCredential, $0.endpointLeg?.credential].compactMap(\.self)
        })
        for provider in CredentialProvider.allCases {
          credentials.insert(Credential(provider))
        }
        let assets = Effect<Action>.run { send in
          for await states in modelLibrary.states() {
            await send(.assetsUpdated(states))
          }
        }
        .cancellable(id: CancelID.assets, cancelInFlight: true)
        return .merge(assets, .run { [credentials] send in
          var stored: [Credential: String] = [:]
          for credential in credentials {
            do {
              if let secret = try keychain.read(credential) {
                stored[credential] = KeyMask.prefix(of: secret)
              }
            } catch {
              modelsPaneLogger
                .error("Key unreadable: \(error.localizedDescription, privacy: .public)")
            }
          }
          await send(.storedKeysRead(stored))
        }
        .cancellable(id: CancelID.keys, cancelInFlight: true))
      case .paneDisappeared:
        state.previewProfile = nil
        return .merge(.cancel(id: CancelID.assets), .cancel(id: CancelID.keys))
      case let .assetsUpdated(assets):
        state.assets = assets
        return .none
      case let .storedKeysRead(keys):
        state.storedKeys = keys
        if let credential = state.keyEditor?.credential {
          state.keyEditor?.storedPrefix = keys[credential]
        }
        return .none
      case let .cursorHovered(row):
        guard state.rows.contains(row) else {
          return .none
        }
        state.isKeyboardPreview = false
        move(&state, to: row)
        return .none
      case .pointerExited:
        if !state.isKeyboardPreview {
          state.previewProfile = nil
        }
        return .none
      case .previewCleared:
        state.previewProfile = nil
        return .none
      case let .rowMoved(movement):
        let rows = state.rows
        guard let current = rows.firstIndex(of: state.cursorRow) else {
          return .none
        }
        let offset = movement == .next ? 1 : -1
        state.isKeyboardPreview = true
        move(&state, to: rows[min(max(current + offset, 0), rows.count - 1)])
        return .none
      case .pressRequested:
        switch state.cursorRow {
        case .profile:
          return .none
        case let .service(credential):
          return .send(.editKeyTapped(credential))
        case let .asset(asset):
          return .send(state.isDownloadable(asset) ? .downloadTapped(asset) : .deleteTapped(asset))
        }
      case let .editKeyTapped(credential):
        state.cursor = .service(credential)
        state.keyEditor = state.makeKeyEditor(for: credential)
        return .none
      case let .keyEditor(.presented(.delegate(.saved(credential, prefix)))):
        var stored = state.storedKeys ?? [:]
        stored[credential] = prefix
        state.storedKeys = stored
        state.keyEditor = nil
        state.$health.withLock { _ = $0.rejectedKeys.remove(credential) }
        return .send(.delegate(.keysChanged([credential])))
      case let .keyEditor(.presented(.delegate(.removed(credential)))):
        var stored = state.storedKeys ?? [:]
        stored[credential] = nil
        state.storedKeys = stored
        state.keyEditor = nil
        state.$health.withLock { _ = $0.rejectedKeys.remove(credential) }
        return .send(.delegate(.keysChanged([credential])))
      case .keyEditor(.presented(.delegate(.cancelled))):
        state.keyEditor = nil
        return .none
      case .keyEditor:
        return .none
      case let .downloadTapped(asset):
        state.assetFailure = nil
        return .send(.delegate(.downloadAsset(asset)))
      case let .deleteTapped(asset):
        state.assetFailure = nil
        guard state.asksBeforeDeleting(asset) else {
          return .send(.delegate(.deleteAsset(asset)))
        }
        state.pendingDeletion = asset
        return .none
      case .deletionConfirmed:
        guard let asset = state.pendingDeletion else {
          return .none
        }
        state.pendingDeletion = nil
        return .send(.delegate(.deleteAsset(asset)))
      case .deletionCancelled:
        state.pendingDeletion = nil
        return .none
      case let .assetDownloadFailed(message):
        modelsPaneLogger.error("Model download failed: \(message, privacy: .public)")
        state.assetFailure = "Couldn’t download the model."
        return .none
      case let .assetDeletionFailed(message):
        modelsPaneLogger.error("Model deletion failed: \(message, privacy: .public)")
        state.assetFailure = "Couldn’t delete the model."
        return .none
      case .delegate:
        return .none
      }
    }
    .ifLet(\.$keyEditor, action: \.keyEditor) {
      KeyEditorFeature()
    }
  }

  // MARK: Private

  private enum CancelID {
    case assets
    case keys
  }

  private func move(_ state: inout State, to row: Row) {
    state.cursor = row
    if case let .profile(id) = row {
      state.previewProfile = id == state.settings.profiles.active ? nil : id
    }
  }
}
