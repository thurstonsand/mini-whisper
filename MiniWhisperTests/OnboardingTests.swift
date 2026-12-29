import AppSettings
import ASREngine
import AudioCapture
import ComposableArchitecture
import Foundation
@testable import MiniWhisper
import ModelLibrary
import Testing
import TranscriptCleanup

// MARK: - OnboardingTests

/// The order setup happens in, and what each step asks of macOS and the services. The pages and
/// their keys are WindowTests' business.
@MainActor struct OnboardingTests {
  // MARK: Internal

  // MARK: Order

  /// Each fact that lands moves setup to the next thing missing, and a lost one moves it back.
  @Test func `setup asks for the first thing missing`() {
    var state = state {
      $0.snapshot.permissions.microphoneStatus = .undetermined
      $0.snapshot.permissions.hasAccessibilityPermission = false
      $0.storedKeys = []
      $0.hasCompletedShortcut = false
      $0.$health.withLock { $0.engineReadiness = .modelMissing }
    }
    #expect(state.step == .keys)
    state.storedKeys = [google]
    #expect(state.step == .permissions)
    #expect(state.activePermission == .microphone)
    #expect(!state.canRequest(.accessibility))
    state.snapshot.permissions.microphoneStatus = .granted
    #expect(state.step == .permissions)
    #expect(state.activePermission == .accessibility)
    state.snapshot.permissions.hasAccessibilityPermission = true
    #expect(state.step == .shortcut)
    #expect(state.activePermission == nil)
    state.hasCompletedShortcut = true
    #expect(state.step == .model)
    state.$health.withLock { $0.engineReadiness = .ready }
    #expect(state.step == .tryIt)
    state.snapshot.isCompleted = true
    #expect(state.step == .ready)
    for status in [MicPermissionStatus.denied, .restricted, .undetermined, .unknown] {
      state.snapshot.permissions.microphoneStatus = status
      #expect(state.step == .permissions)
    }
  }

  @Test func `Offline waits for its cleanup model too, weighing both downloads`() throws {
    var state = state { $0.$settings.withLock { $0.profiles.active = .offline } }
    func progress() throws -> String {
      try DownloadProgress.percentage(#require(state.modelDownloadProgress))
    }
    state.$health.withLock { $0.engineReadiness = .downloading(0.2) }
    state.assets = [.s1Mini: .downloading(0.8)]
    #expect(try progress() == "47%")
    state.$health.withLock { $0.engineReadiness = .ready }
    #expect(try progress() == "90%")
    #expect(state.step == .model)
    #expect(!state.needsModelSetup)
    state.assets[.s1Mini] = .failed("offline")
    #expect(state.needsModelSetup)
    state.assets[.s1Mini] = .installed(bytes: 1)
    #expect(state.step == .tryIt)
    #expect(state.modelDownloadProgress == nil)
  }

  @Test func `the rail shows any page without claiming it is done`() {
    let setup = setup { $0.$health.withLock { $0.engineReadiness = .modelMissing } }
    setup.send(.navigate(.tryIt))
    #expect(setup.state.visibleStep == .tryIt)
    #expect(setup.state.step == .model)
    setup.send(.navigate(.permissions))
    #expect(setup.state.isRevisitingPermissions)
  }

  @Test func `Continue leaves the shortcut and the model for whatever is next`() {
    let setup = setup {
      $0.hasCompletedShortcut = false
      $0.$health.withLock { $0.engineReadiness = .modelMissing }
    }
    setup.send(.shortcutContinueTapped)
    #expect(setup.state.visibleStep == .model)
    setup.state.$health.withLock { $0.engineReadiness = .ready }
    setup.send(.navigate(.model))
    #expect(setup.state.canContinueFromModel)
    setup.send(.modelContinueTapped)
    #expect(setup.state.visibleStep == .tryIt)
  }

  @Test func `nothing moves while a shortcut is being recorded`() {
    let setup = setup {
      $0.hasCompletedShortcut = false
      $0.shortcutBindings.target = .existing(0)
    }
    setup.send(.shortcutContinueTapped, .navigate(.permissions))
    #expect(setup.state.visibleStep == .shortcut)
    #expect(!setup.state.hasCompletedShortcut)
  }

  // MARK: Permissions

  @Test func `a grant made in System Settings is noticed, and Screen Recording waited for`() async {
    let clock = TestClock()
    let granted = Locked(OnboardingPermissionStatuses(
      microphoneStatus: .undetermined, hasAccessibilityPermission: false, hasScreenRecording: false,
    ))
    let setup = Bench(OnboardingFeature(), .init()) {
      $0.continuousClock = clock
      $0.microphonePermission.status = { granted.microphoneStatus }
      $0.accessibilityPermission.hasPermission = { granted.hasAccessibilityPermission }
      $0.screenContext.hasScreenRecording = { granted.hasScreenRecording }
      $0.keychain.read = { _ in "AIza-test" }
    }
    setup.send(.present(.init(
      permissions: granted.value, hasModelDownloadConsent: true, isCompleted: false,
    )))
    #expect(!setup.state.isShowingWelcome)
    #expect(setup.sent.contains(.delegate(.setupModelRequested)))

    granted.withValue { $0.microphoneStatus = .granted }
    await clock.advance(by: .seconds(1))
    await setup.until("the microphone counts") { $0.activePermission == .accessibility }
    granted.withValue { $0.hasAccessibilityPermission = true }
    await clock.advance(by: .seconds(1))
    await setup.until("dictation could go on") { $0.step == .shortcut }
    #expect(setup.sent.last == .delegate(.permissionsUpdated(granted.value)))
    #expect(setup.state.visibleStep == .permissions)
    granted.withValue { $0.hasScreenRecording = true }
    await clock.advance(by: .seconds(1))
    await setup.until("the page moves on") { $0.visibleStep == .shortcut }
  }

  @Test func `grants that arrive on a later page do not pull the user back`() {
    let setup = setup {
      $0.snapshot.permissions.hasAccessibilityPermission = false
      $0.selectedStep = .model
    }
    setup.send(.permissionStatusesObserved(.granted))
    #expect(setup.state.visibleStep == .model)
  }

  @Test func `Screen Recording is asked for once and can be passed by`() async {
    let asked = Locked(0)
    let setup = setup {
      $0.selectedStep = .permissions
    } _: {
      $0.screenContext.requestScreenRecording = { asked.withValue { $0 += 1 } }
    }
    #expect(setup.state.isOfferingScreenRecording)
    await setup.run(.requestPermission(.screenRecording))
    await setup.run(.requestPermission(.screenRecording))
    #expect(asked.value == 1)
    #expect(setup.state.needsSystemSettings(for: .screenRecording))
    setup.send(.permissionsContinueTapped)
    #expect(setup.state.visibleStep != .permissions)
  }

  /// macOS answers the Accessibility request before the user has: asking or checking again while
  /// its prompt is up would stack prompts or read a stale no.
  @Test func `while a prompt is up nothing asks or checks until the user is back`() async {
    let asked = Locked(0)
    let checked = Locked(0)
    let opened = Locked<[URL]>([])
    let setup = setup {
      $0.snapshot.permissions.hasAccessibilityPermission = false
    } _: {
      $0.microphonePermission.status = { .granted }
      $0.screenContext.hasScreenRecording = { false }
      $0.accessibilityPermission.hasPermission = {
        checked.withValue { $0 += 1 }
        return false
      }
      $0.accessibilityPermission.requestPermission = {
        asked.withValue { $0 += 1 }
        return false
      }
      $0.workspace.open = { url in opened.withValue { $0.append(url) } }
    }
    setup.send(.requestPermission(.accessibility))
    await setup.until("the prompt is up") { $0.requestingPermission == nil }
    setup.send(
      .requestPermission(.accessibility), .refreshPermissionStatuses,
      .permissionStatusesObserved(.granted),
    )
    #expect(asked.value == 1)
    #expect(checked.value == 0)
    #expect(setup.state.activePermission == .accessibility)

    setup.send(.applicationBecameActive)
    await setup.until("the grant is checked") { _ in checked.value == 1 }
    #expect(setup.state.needsSystemSettings(for: .accessibility))
    setup.send(.openSystemSettings(.accessibility))
    await setup.until("Settings opens") { _ in opened.value == [SystemSettingsPane.accessibility] }
  }

  @Test(arguments: [OnboardingPermission.microphone, .accessibility])
  func `a grant given at the prompt counts at once`(permission: OnboardingPermission) async {
    let setup = setup {
      $0.snapshot.permissions
        .microphoneStatus = permission == .microphone ? .undetermined : .granted
      $0.snapshot.permissions.hasAccessibilityPermission = permission == .microphone
    } _: {
      $0.microphonePermission.requestIfNeeded = { .granted }
      $0.accessibilityPermission.requestPermission = { true }
    }
    #expect(setup.state.activePermission == permission)
    setup.send(.requestPermission(permission))
    await setup.until("it is granted") { $0.activePermission == nil }
    #expect(setup.state.pendingSystemPermissionPrompt == nil)
    #expect(setup.sent.contains(.delegate(.permissionsUpdated(setup.state.snapshot.permissions))))
  }

  // MARK: Model

  @Test func `a failed setup is asked for again, a running one is not`() {
    let setup = setup {
      $0.failureMessage = "network unavailable"
      $0.$health.withLock { $0.engineReadiness = .failed("network unavailable") }
    }
    setup.send(.setupModel)
    #expect(setup.state.failureMessage == nil)
    #expect(setup.sent.last == .delegate(.setupModelRequested))
    setup.state.$health.withLock { $0.engineReadiness = .downloading(0.5) }
    setup.send(.setupModel)
    #expect(setup.sent.last == .setupModel)
  }

  @Test func `the welcome weighs what is left to download`() {
    var state = state { $0.isShowingWelcome = true }
    #expect(state.welcomeFootnote == "568.3 MB downloads while you finish setup.")
    #expect(state.welcomeActionTitle == "Download & Continue")
    state.$settings.withLock { $0.profiles.active = .offline }
    state.assets[.gate] = .installed(bytes: ModelAsset.gate.pinnedBytes)
    state.assets[.parakeet] = .installed(bytes: ModelAsset.parakeet.pinnedBytes)
    #expect(state.welcomeFootnote == "484.2 MB downloads while you finish setup.")
    state.assets[.s1Mini] = .installed(bytes: ModelAsset.s1Mini.pinnedBytes)
    #expect(state.welcomeActionTitle == "Continue")
  }

  /// Once the download it chose has started, another card press would leave the rail describing a
  /// profile that is not downloading.
  @Test func `a profile is chosen only on the welcome page`() {
    let setup = setup { $0.isShowingWelcome = true } _: { $0.keychain.read = { _ in nil } }
    setup.send(.profileSelected(.offline))
    #expect(setup.state.settings.profiles.active == .offline)
    #expect(setup.sent.last == .delegate(.profileSelected))
    let later = self.setup()
    later.send(.profileSelected(.offline))
    #expect(later.state.settings.profiles.active == .everyday)
  }

  // MARK: Keys

  /// Two services, two keys: one pasted into the wrong field would go to the wrong company.
  @Test func `every key is proven before any is stored, each under its own service`() async {
    let stored = Locked<[Credential: String]>([:])
    let checked = Locked<[String]>([])
    let setup = setup(twoKeys) {
      $0.keychain.store = { key, credential in stored.withValue { $0[credential] = key } }
      $0.keychain.read = { stored.value[$0] }
      $0.asrEngine.verifyHosted = { engine, key in
        #expect(engine == .scribe)
        checked.withValue { $0.append(key) }
      }
      $0.cleanup.verify = { configuration, key in
        #expect(stored.value.isEmpty)
        checked.withValue { $0.append("\(configuration.endpoint.host()!) \(key ?? "")") }
        return .verified
      }
    }
    setup.send(.keyEdited(elevenLabs, " sk_eleven "))
    #expect(!setup.state.canContinueFromKeys)
    setup.send(.keysContinueTapped)
    #expect(checked.value.isEmpty)
    setup.send(.keyEdited(google, "AIzaGoogle"), .keysContinueTapped)
    #expect(setup.state.isCheckingKeys)
    await setup.until("the keys are stored") { $0.step != .keys }
    #expect(!setup.state.isCheckingKeys)
    #expect(checked.value == ["sk_eleven", "generativelanguage.googleapis.com AIzaGoogle"])
    #expect(stored.value == [elevenLabs: "sk_eleven", google: "AIzaGoogle"])
    #expect(setup.state.step != .keys)
    #expect(setup.state.keyDrafts.isEmpty)
    #expect(setup.sent.last == .delegate(.keysStored))
  }

  @Test(arguments: [
    true,
    false
  ]) func `a refused key is blamed on its own service and never stored`(
    isEngineKey: Bool,
  ) async {
    let refused = isEngineKey ? elevenLabs : google
    let setup = setup(twoKeys) {
      $0.keychain.store = { _, _ in Issue.record("A refused key was stored") }
      $0.asrEngine.verifyHosted = { _, _ in
        if isEngineKey {
          throw ASREngineError.credentialRejected
        }
      }
      $0.cleanup.verify = { _, _ in
        #expect(!isEngineKey, "The engine's key had already failed")
        return .failed(.httpStatus(code: 401, message: nil))
      }
    }
    setup.send(.keyEdited(elevenLabs, "sk_1"), .keyEdited(google, "AIza"))
    await setup.run(.keysContinueTapped)
    #expect(setup.state.keyFailure == .init(
      credential: refused, message: "Invalid \(isEngineKey ? "ElevenLabs" : "Google") key.",
    ))
    #expect(setup.state.step == .keys)
    #expect(setup.state.canContinueFromKeys)
    // Only an edit to the blamed key answers the complaint.
    setup.send(.keyEdited(isEngineKey ? google : elevenLabs, "other"))
    #expect(setup.state.keyFailure?.credential == refused)
    setup.send(.keyEdited(refused, "replacement"))
    #expect(setup.state.keyFailure == nil)
  }

  @Test func `keys can be left for later, but nothing can be tried without them`() {
    let setup = setup { $0.storedKeys = [] }
    setup.send(.navigate(.tryIt))
    #expect(setup.state.step == .tryIt)
    #expect(!setup.state.canTryDictation)
    #expect(setup.state.canSkip)
    setup.send(.navigate(.keys))
    #expect(setup.state.visibleStep == .keys)
  }

  @Test func `going keyless is Custom with its cleanup off`() {
    let setup = setup {
      $0.storedKeys = []
      $0.$settings.withLock { $0.profiles.custom.cleanupEnabled = true }
    } _: {
      $0.keychain.read = { _ in nil }
    }
    setup.send(.useCustomTapped)
    #expect(setup.state.settings.profiles.active == .custom)
    #expect(!setup.state.settings.profiles.custom.cleanupEnabled)
    #expect(setup.state.step != .keys)
    #expect(setup.sent.last == .delegate(.keylessProfileSelected))
  }

  // MARK: The end

  @Test func `the first delivered dictation completes setup, and more can follow`() async {
    let completions = Locked(0)
    let setup = setup {
      $0.onboardingCompletion.markCompleted = { completions.withValue { $0 += 1 } }
    }
    setup.send(.dictationDelivered("MiniWhisper is ready."))
    await setup.until("setup is complete") { $0.step == .ready }
    #expect(setup.sent.last == .delegate(.completed))
    #expect(setup.state.canTryDictation)
    await setup.run(.dictationDelivered("Another."))
    #expect(setup.state.tryItText == "Another.")
    #expect(completions.value == 1)
    #expect(setup.state.isPresented)
    setup.send(.finish)
    #expect(!setup.state.isPresented)
    #expect(setup.sent.last == .delegate(.dismissed))
  }

  @Test(arguments: [OnboardingStep.permissions, .model, .tryIt, .ready])
  func `only the last page, unfinished, can be skipped`(step: OnboardingStep) async {
    let completions = Locked(0)
    let setup = setup {
      $0.selectedStep = step
      $0.snapshot.isCompleted = step == .ready
      $0.$health.withLock { $0.engineReadiness = .modelMissing }
    } _: {
      $0.onboardingCompletion.markCompleted = { completions.withValue { $0 += 1 } }
    }
    #expect(setup.state.canSkip == (step == .tryIt))
    await setup.run(.skip)
    #expect(completions.value == (step == .tryIt ? 1 : 0))
    #expect(setup.state.isPresented == (step != .tryIt))
  }

  // MARK: Private

  private let google = Credential(.google)
  private let elevenLabs = Credential(.elevenlabs)

  /// Custom on Scribe with Google cleanup, the one stack that needs two keys.
  private var twoKeys: (inout OnboardingFeature.State) -> Void {
    {
      $0.storedKeys = []
      $0.$settings.withLock {
        $0.profiles.active = .custom
        $0.profiles.custom = CustomProfileSettings(
          engine: .scribe, speech: nil, cleanupEnabled: true,
          endpoint: URL(string: "https://generativelanguage.googleapis.com/v1beta/openai"),
          model: "gemini-4-hydrogen", boostsVocabulary: true,
        )
      }
    }
  }

  /// Everything done but the test dictation, less whatever a test takes away.
  private func state(
    _ adjust: (inout OnboardingFeature.State) -> Void = { _ in },
  ) -> OnboardingFeature.State {
    var state = OnboardingFeature.State(
      settings: Shared(value: .defaults), health: Shared(value: .healthy),
    )
    state.isPresented = true
    state.snapshot = OnboardingSnapshot(
      permissions: OnboardingPermissionStatuses(
        microphoneStatus: .granted, hasAccessibilityPermission: true, hasScreenRecording: false,
      ),
      hasModelDownloadConsent: true, isCompleted: false,
    )
    state.hasCompletedShortcut = true
    state.storedKeys = [google]
    adjust(&state)
    return state
  }

  private func setup(
    _ adjust: (inout OnboardingFeature.State) -> Void = { _ in },
    _ dependencies: @escaping (inout DependencyValues) -> Void = { _ in },
  ) -> Bench<OnboardingFeature> {
    Bench(OnboardingFeature(), state(adjust), dependencies)
  }
}

private extension OnboardingPermissionStatuses {
  static let granted = Self(
    microphoneStatus: .granted, hasAccessibilityPermission: true, hasScreenRecording: true,
  )
}
