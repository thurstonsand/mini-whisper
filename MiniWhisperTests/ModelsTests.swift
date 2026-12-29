import AppSettings
import ASREngine
import ComposableArchitecture
import Foundation
import History
@testable import MiniWhisper
import ModelLibrary
import SpeechDictionary
import Testing
import TranscriptCleanup

// MARK: - ModelsTests

/// What is on this Mac, who runs on it, and the keys for what is not.
@MainActor struct ModelsTests {
  // MARK: Internal

  @Test func `only what the active profile runs on is asked about before it goes`() {
    let pane = pane()
    pane.send(.cursorHovered(.asset(.s1Mini)), .pressRequested)
    #expect(pane.state.pendingDeletion == nil)
    #expect(pane.told == [.deleteAsset(.s1Mini)])
    pane.send(.deleteTapped(.parakeet))
    #expect(pane.state.pendingDeletion == .parakeet)
    #expect(pane.told == [.deleteAsset(.s1Mini)])
    pane.send(.deletionConfirmed)
    #expect(pane.state.pendingDeletion == nil)
    #expect(pane.told == [.deleteAsset(.s1Mini), .deleteAsset(.parakeet)])
  }

  /// Pulling a model's files mid-compile would turn a setup into a failure.
  @Test func `a model an engine is loading has no Delete to land on`() {
    let pane = pane(health: .healthy { $0.readinessByEngine[.parakeet] = .compiling })
    #expect(ModelAsset.allCases.filter(pane.state.isDeletable) == [.cohere, .s1Mini])
    #expect(pane.state.rows == ProfileID.allCases.map(ModelsFeature.Row.profile)
      + [.asset(.cohere), .asset(.s1Mini)] + pane.state.services.map(ModelsFeature.Row.service))
  }

  @Test func `a missing model is downloaded with the same key`() {
    let pane = pane(assets: [.cohere: .missing])
    pane.send(.cursorHovered(.asset(.cohere)), .pressRequested)
    #expect(pane.told == [.downloadAsset(.cohere)])
  }

  @Test func `a preview changes nothing and ends where it began: pointer or keyboard`() {
    let pane = pane()
    pane.send(.cursorHovered(.profile(.offline)), .cursorHovered(.asset(.s1Mini)))
    #expect(pane.state.previewProfile == .offline)
    #expect(pane.state.settings == .defaults)
    pane.send(.pointerExited)
    #expect(pane.state.previewProfile == nil)

    pane.send(.cursorHovered(.profile(.cerebras)), .rowMoved(.next))
    #expect(pane.state.previewProfile == .custom)
    pane.send(.rowMoved(.next), .pointerExited)
    #expect(pane.state.cursorRow == .asset(.gate))
    #expect(pane.state.previewProfile == .custom)
    pane.send(.previewCleared)
    #expect(pane.state.previewProfile == nil)
  }

  @Test func `each profile is wired to what it runs on`() {
    let state = pane().state
    func wires(_ id: ProfileID) -> [ModelsFeature.Component?] {
      let profile = state.settings.profiles.profile(id)
      return [state.component(.speech, of: profile), state.component(.cleanup, of: profile)]
    }
    #expect(wires(.everyday) == [.asset(.parakeet), .service(Credential(.google))])
    #expect(wires(.accurate) == [.asset(.cohere), .service(Credential(.google))])
    #expect(wires(.cerebras) == [.asset(.parakeet), .service(Credential(.cerebras))])
    #expect(wires(.offline) == [.asset(.parakeet), .asset(.s1Mini)])
    // Custom's cleanup starts off.
    #expect(wires(.custom) == [.asset(.parakeet), nil])
  }

  /// A provider no profile uses any more still shows while its key is in the Keychain.
  @Test func `a service names the models it runs, or that nothing does`() {
    let pane = pane()
    let anthropic = Credential(.anthropic)
    #expect(!pane.state.services.contains(anthropic))
    pane.send(.storedKeysRead([anthropic: "sk-ant"]))
    #expect(pane.state.services.contains(anthropic))
    #expect(pane.state.modelsSummary(for: anthropic) == "Unused")
    #expect(pane.state.modelsSummary(for: Credential(.google)) == "gemini-helium")
  }

  @Test func `a key is proven, kept, shown by its prefix, and removed`() async {
    let google = Credential(.google)
    let stored = Locked<[Credential: String]>([:])
    let pane = pane(health: .healthy { $0.rejectedKeys = [google] }) {
      $0.keychain.store = { secret, credential in stored.withValue { $0[credential] = secret } }
      $0.keychain.delete = { credential in stored.withValue { $0[credential] = nil } }
      $0.cleanup.verify = { _, key in
        key == "AIza-bad" ? .failed(.httpStatus(code: 401, message: nil)) : .verified
      }
    }
    pane.send(.storedKeysRead([:]), .editKeyTapped(google))
    #expect(pane.state.keyEditor?.usedBy == ["Everyday", "Most accurate"])
    #expect(pane.state.cursorRow == .service(google))
    #expect(pane.state.keyProblem(for: google) == "Key rejected")

    pane.send(.keyEditor(.presented(.keyEdited("AIza-bad"))))
    await pane.run(.keyEditor(.presented(.saveTapped)))
    #expect(pane.state.keyEditor?.failureMessage == "Invalid key.")
    #expect(stored.isEmpty)

    pane.send(.keyEditor(.presented(.keyEdited("AIzaSyValidKey"))))
    await pane.run(.keyEditor(.presented(.saveTapped)))
    #expect(stored.value == [google: "AIzaSyValidKey"])
    #expect(pane.state.storedKeys == [google: "AIzaSy"])
    #expect(pane.state.keyProblem(for: google) == nil)
    #expect(pane.state.keyEditor == nil)
    #expect(pane.told == [.keysChanged([google])])

    pane.send(.editKeyTapped(google))
    await pane.run(.keyEditor(.presented(.removeTapped)))
    #expect(stored.isEmpty)
    #expect(pane.state.keyProblem(for: google) == "No key")
    #expect(pane.told == [.keysChanged([google]), .keysChanged([google])])
  }

  @Test func `a key editor opened before the Keychain answers fills in when it does`() {
    let pane = pane()
    pane.send(.editKeyTapped(Credential(.google)))
    #expect(pane.state.keyEditor?.hasStoredKey == false)
    pane.send(.storedKeysRead([Credential(.google): "AIzaSy"]))
    #expect(pane.state.keyEditor?.storedPrefix == "AIzaSy")
    #expect(pane.state.keyEditor?.hasStoredKey == true)
  }

  @Test func `the pane watches the library only while it is open`() async {
    let isOver = Locked(false)
    let (library, states) = AsyncStream.makeStream(of: [ModelAsset: AssetState].self)
    states.onTermination = { _ in isOver.setValue(true) }
    let pane = pane {
      $0.modelLibrary.states = { library }
      $0.keychain.read = { _ in nil }
    }
    pane.send(.task, .cursorHovered(.profile(.offline)))
    states.yield([.parakeet: .downloading(0.5)])
    await pane.until("the library is heard") { $0.assets == [.parakeet: .downloading(0.5)] }
    await pane.until("the Keychain is read") { $0.storedKeys == [:] }
    pane.send(.paneDisappeared)
    await pane.until("the library is let go") { _ in isOver.value }
    #expect(pane.state.previewProfile == nil)
  }

  /// The key editor lives in Models, whose own read of the Keychain may not have happened yet.
  @Test func `Edit in Models carries over what Profiles knows of the key`() async {
    let window = Bench(SettingsWindowFeature(), .init(
      selection: .profiles, history: Shared(value: .init()), settings: Shared(value: .defaults),
      dictionary: Shared(value: .empty), health: Shared(value: AppHealth()),
    ))
    window.send(.profiles(.storedKeysRead([Credential(.google): "AIzaSy"])))
    window.send(.profiles(.keyTapped(Credential(.google))))
    await window.until("the editor opens") { $0.models.keyEditor != nil }
    #expect(window.state.selection == .models)
    #expect(window.state.models.keyEditor?.credential == Credential(.google))
    #expect(window.state.models.keyEditor?.storedPrefix == "AIzaSy")
  }

  // MARK: Private

  private func pane(
    assets changes: [ModelAsset: AssetState] = [:], health: AppHealth = AppHealth(),
    _ dependencies: @escaping (inout DependencyValues) -> Void = { _ in },
  ) -> Bench<ModelsFeature> {
    var state = ModelsFeature.State(
      settings: Shared(value: .defaults), health: Shared(value: health),
    )
    for asset in ModelAsset.allCases {
      state.assets[asset] = changes[asset] ?? .installed(bytes: asset.pinnedBytes)
    }
    return Bench(ModelsFeature(), state, dependencies)
  }
}

private extension Bench<ModelsFeature> {
  var told: [ModelsFeature.Action.Delegate] {
    sent.compactMap {
      guard case let .delegate(delegate) = $0 else {
        return nil
      }
      return delegate
    }
  }
}
