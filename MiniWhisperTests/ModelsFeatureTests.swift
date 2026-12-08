import AppSettings
import ASREngine
import ComposableArchitecture
import Foundation
@testable import MiniWhisper
import ModelLibrary
import Sharing
import Testing
import TranscriptCleanup

// MARK: - ModelsFeatureTests

@MainActor struct ModelsFeatureTests {
  @Test func `deleting what the active profile runs on asks first, anything else goes at once`(
  ) async {
    let store = modelsStore(assets: installed)

    await store.send(.deleteTapped(.s1Mini))
    await store.receive(.delegate(.deleteAsset(.s1Mini)))

    await store.send(.deleteTapped(.parakeet)) { $0.pendingDeletion = .parakeet }
    await store.send(.deletionConfirmed) { $0.pendingDeletion = nil }
    await store.receive(.delegate(.deleteAsset(.parakeet)))
  }

  /// Pulling a model's files mid-compile would turn a setup into a failure.
  @Test func `a model an engine is still loading cannot be deleted`() {
    var health = AppHealth()
    health.readinessByEngine[.parakeet] = .compiling
    var loaded = ModelsFeature.State(
      settings: Shared(value: .defaults), health: Shared(value: health),
    )
    loaded.assets = installed
    #expect(!loaded.isDeletable(.parakeet))
    #expect(loaded.isDeletable(.s1Mini))
    #expect(
      loaded.rows == ProfileID.allCases.map(ModelsFeature.Row.profile)
        + [.asset(.cohere), .asset(.s1Mini)]
        + loaded.services.map(ModelsFeature.Row.service),
    )
  }

  @Test func `preview leaves the active profile intact and clears at the pane edge`() async {
    let store = modelsStore(assets: installed)

    await store.send(.cursorHovered(.profile(.offline))) {
      $0.cursor = .profile(.offline)
      $0.previewProfile = .offline
    }
    await store.send(.cursorHovered(.asset(.s1Mini))) { $0.cursor = .asset(.s1Mini) }
    #expect(store.state.previewProfile == .offline)
    #expect(store.state.settings.profiles.active == .everyday)
    await store.send(.pointerExited) { $0.previewProfile = nil }

    // Return on a model row presses its one button.
    await store.send(.pressRequested)
    await store.receive(.deleteTapped(.s1Mini))
    await store.receive(.delegate(.deleteAsset(.s1Mini)))
  }

  @Test func `keyboard preview survives crossing to assets and clears on Escape`() async {
    let store = modelsStore(assets: installed)
    await store.send(.cursorHovered(.profile(.cerebras))) {
      $0.cursor = .profile(.cerebras)
      $0.previewProfile = .cerebras
    }
    await store.send(.rowMoved(.next)) {
      $0.cursor = .profile(.custom)
      $0.previewProfile = .custom
      $0.isKeyboardPreview = true
    }
    await store.send(.rowMoved(.next)) { $0.cursor = .asset(.gate) }
    await store.send(.pointerExited)
    #expect(store.state.previewProfile == .custom)
    await store.send(.previewCleared) { $0.previewProfile = nil }
  }

  @Test func `each leg plugs into what that profile runs on, and nothing when it has none`() {
    let state = ModelsFeature.State(
      settings: Shared(value: .defaults), health: Shared(value: AppHealth()),
    )
    let lineup = state.settings.profiles.lineup
    func plug(_ id: ProfileID, _ leg: ModelsFeature.Leg) -> ModelsFeature.Component? {
      state.component(leg, of: lineup.first { $0.id == id }!)
    }
    #expect(plug(.everyday, .speech) == .asset(.parakeet))
    #expect(plug(.everyday, .cleanup) == .service(Credential(.google)))
    #expect(plug(.accurate, .speech) == .asset(.cohere))
    #expect(plug(.accurate, .cleanup) == .service(Credential(.google)))
    #expect(plug(.offline, .cleanup) == .asset(.s1Mini))
    #expect(plug(.cerebras, .cleanup) == .service(Credential(.cerebras)))
    // Custom's cleanup starts off.
    #expect(plug(.custom, .cleanup) == nil)
  }

  @Test func `saving and removing a key in Models verifies, updates prefixes, and notifies the app`(
  ) async {
    let stored = TestBox<[Credential: String]>([:])
    var health = AppHealth()
    health.rejectedKeys = [Credential(.google)]
    var state = ModelsFeature.State(
      settings: Shared(value: .defaults), health: Shared(value: health),
    )
    state.storedKeys = [:]
    let store = TestStore(initialState: state) { ModelsFeature() } withDependencies: {
      $0.keychain.store = { secret, credential in stored.value[credential] = secret }
      $0.keychain.delete = { credential in stored.value[credential] = nil }
      $0.cleanup.verify = { _, apiKey in
        apiKey == "AIza-bad" ? .failed(.httpStatus(code: 401, message: nil)) : .verified
      }
    }
    store.exhaustivity = .off(showSkippedAssertions: false)

    await store.send(.editKeyTapped(Credential(.google)))
    #expect(store.state.keyEditor?.credential == Credential(.google))
    #expect(store.state.keyEditor?.usedBy == ["Everyday", "Most accurate"])

    await store.send(.keyEditor(.presented(.keyEdited("AIza-bad"))))
    await store.send(.keyEditor(.presented(.saveTapped)))
    await store.receive(.keyEditor(.presented(.verificationFailed("Invalid key."))))
    #expect(stored.value.isEmpty)

    await store.send(.keyEditor(.presented(.keyEdited("AIzaSyValidKey"))))
    await store.send(.keyEditor(.presented(.saveTapped)))
    await store.receive(.delegate(.keysChanged([Credential(.google)])))
    await store.finish()

    #expect(stored.value[Credential(.google)] == "AIzaSyValidKey")
    #expect(store.state.storedKeys?[Credential(.google)] == "AIzaSy")
    #expect(store.state.health.rejectedKeys.isEmpty)
    #expect(store.state.keyEditor == nil)

    await store.send(.editKeyTapped(Credential(.google)))
    await store.send(.keyEditor(.presented(.removeTapped)))
    await store.receive(.delegate(.keysChanged([Credential(.google)])))
    await store.finish()

    #expect(stored.value[Credential(.google)] == nil)
    #expect(store.state.storedKeys?[Credential(.google)] == nil)
  }

  @Test func `opening the key editor before keys load populates storedPrefix once read`() async {
    let store = modelsStore(assets: installed)
    store.exhaustivity = .off(showSkippedAssertions: false)

    await store.send(.editKeyTapped(Credential(.google)))
    #expect(store.state.keyEditor?.storedPrefix == nil)

    await store.send(.storedKeysRead([Credential(.google): "AIzaSy"]))
    #expect(store.state.keyEditor?.storedPrefix == "AIzaSy")
    #expect(store.state.keyEditor?.hasStoredKey == true)
  }

  @Test func `leaving the pane clears its preview and stops watching assets`() async {
    let (stream, _) = AsyncStream.makeStream(of: [ModelAsset: AssetState].self)
    let state = ModelsFeature.State(
      settings: Shared(value: .defaults), health: Shared(value: AppHealth()),
    )
    let store = TestStore(initialState: state) { ModelsFeature() } withDependencies: {
      $0.modelLibrary.states = { stream }
      $0.keychain.read = { _ in nil }
    }

    await store.send(.task)
    await store.receive(.storedKeysRead([:])) { $0.storedKeys = [:] }
    await store.send(.cursorHovered(.profile(.offline))) {
      $0.cursor = .profile(.offline)
      $0.previewProfile = .offline
    }
    await store.send(.paneDisappeared) { $0.previewProfile = nil }
    await store.finish()
  }
}

private let installed: [ModelAsset: AssetState] = Dictionary(
  uniqueKeysWithValues: ModelAsset.allCases.map { ($0, .installed(bytes: $0.pinnedBytes)) },
)

@MainActor private func modelsStore(
  assets: [ModelAsset: AssetState],
) -> TestStoreOf<ModelsFeature> {
  var state = ModelsFeature.State(
    settings: Shared(value: .defaults), health: Shared(value: AppHealth()),
  )
  state.assets = assets
  return TestStore(initialState: state) { ModelsFeature() }
}
