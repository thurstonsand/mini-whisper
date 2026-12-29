import AppSettings
import ASREngine
import AudioCapture
import ComposableArchitecture
import Foundation
import History
import HotkeyListener
@testable import MiniWhisper
import ModelLibrary
import Sharing
import Testing
import TranscriptCleanup

// MARK: - LaunchTests

/// Starting up, listening for the key, and getting a model onto the Mac.
@MainActor struct LaunchTests {
  // MARK: Startup

  @Test func `a finished user's launch listens at once and hears the engine warm up`() async {
    let (engine, readiness) = AsyncStream.makeStream(of: EngineReadiness.self)
    let machine = Machine()
    let desk = machine.launch { $0.asrEngine.prepareInstalled = { _ in engine } }
    readiness.yield(.compiling)
    await desk.until("the key is listened for") { $0.store.health.hotkeyTap == .active }
    #expect(desk.store.health.engineReadiness == .compiling)
    #expect(desk.store.health.micStatus == .granted)
    #expect(machine.bindings.value == [[
      HotkeyBinding(hotkey: .testRightOption, route: .gesture),
      HotkeyBinding(hotkey: .testPasteLastTranscript, route: .action(.pasteLastTranscript)),
    ]])
    readiness.yield(.ready)
    await desk.until("the engine is ready") { $0.store.health.degradations.isEmpty }
    #expect(!desk.store.onboarding.isPresented)
  }

  @Test func `a first launch welcomes, then waits for consent before downloading`() async {
    let machine = Machine()
    machine.facts.withValue {
      $0 = .init(
        onboarded: false, consented: false, accessibility: false, microphone: .undetermined,
        readiness: .modelMissing,
      )
    }
    let desk = machine.launch()
    await desk.until("the welcome is up") { $0.store.onboarding.isShowingWelcome }
    #expect(desk.store.onboarding.isPresented)
    #expect(machine.installs.value.isEmpty)
    #expect(desk.store.health.hotkeyTap != .active)

    desk.store.send(.onboarding(.downloadModel))
    await desk.until("the download starts") { _ in machine.installs.value == [.parakeet] }
    #expect(machine.facts.consented)
    await desk.until("the welcome steps aside") { !$0.store.onboarding.isShowingWelcome }
    #expect(desk.store.onboarding.step == .permissions)

    // A press during setup must not raise a permission prompt of its own.
    desk.press()
    await desk.settle()
    #expect(desk.world.captures == 0)

    machine.facts.withValue {
      $0.accessibility = true
      $0.microphone = .granted
    }
    await desk.clock.advance(by: .seconds(1))
    await desk.until("the grants start the listener") { $0.store.health.hotkeyTap == .active }
  }

  /// Consent makes a download durable, so an interrupted one resumes; a failed one is left alone,
  /// because retrying every launch would be a network loop nobody asked for.
  @Test(arguments: [
    (true, EngineReadiness.modelMissing, true), (false, .modelMissing, false),
    (true, .failed("compile crashed"), false), (true, .ready, false),
  ]) func `launch resumes only a consented, interrupted download`(
    consented: Bool, readiness: EngineReadiness, installs: Bool,
  ) async {
    let machine = Machine()
    machine.facts.withValue {
      $0.consented = consented
      $0.readiness = readiness
    }
    let desk = machine.launch()
    await desk.until("the launch settles") { $0.store.health.hotkeyTap == .active }
    await desk.settle()
    #expect(machine.installs.value == (installs ? [.parakeet] : []))
    #expect(!desk.store.onboarding.isPresented)
  }

  @Test func `Cohere waits for the Scribe retirement to be answered`() async {
    let machine = Machine()
    machine.facts.withValue { $0.readiness = .modelMissing }
    let desk = machine.launch(settings: {
      $0.profiles.active = .accurate
      $0.profiles.noteLegacyAccurateScribe()
    })
    await desk.until("the question is asked") { $0.store.asksAboutRetirement }
    await desk.settle()
    #expect(machine.installs.value.isEmpty)
    desk.store.send(.settingsWindow(.profiles(.retirementAnswered(.useDefault))))
    await desk.until("the download starts") { _ in machine.installs.value == [.cohere] }
    #expect(!desk.store.asksAboutRetirement)
  }

  @Test(arguments: [true, false], ["haiku", "everyday", "accurate"])
  func `a retired cleanup model is asked about after onboarding, or answered by it`(
    onboarded: Bool, active: String,
  ) async throws {
    let legacy = try SettingsCoding.decode(Data(#"{"profiles": {"active": "\#(active)"}}"#.utf8))
    let machine = Machine()
    machine.facts.withValue { $0.onboarded = onboarded }
    let desk = machine.launch(settings: { $0 = legacy })
    await desk.until("the launch settles") { $0.store.asksAboutRetirement == onboarded
      && $0.store.onboarding.isPresented != onboarded
    }
    guard !onboarded else {
      return
    }
    #expect(desk.store.settings.profiles.retirement != nil)
    desk.store.send(.onboarding(.delegate(.completed)))
    #expect(desk.store.settings.profiles.retirement == nil)
    #expect(!desk.store.asksAboutRetirement)
  }

  // MARK: The listener

  /// Recording a shortcut has to hear the old one as keys, so the tap stands down for it.
  @Test(arguments: HotkeyCommand.allCases) func `recording a shortcut pauses the listener`(
    command: HotkeyCommand,
  ) async throws {
    let replacement = try Hotkey(keyCode: 15, modifiers: [.rightControl])
    let (recorder, recorded) = AsyncStream.makeStream(of: HotkeyRecorderEvent.self)
    let machine = Machine()
    let desk = machine.launch { $0.hotkeyListener.record = { recorder } }
    await desk.until("the key is listened for") { $0.store.health.hotkeyTap == .active }

    desk.store.send(.settingsWindow(
      .settingsPane(.bindingEditors(.element(id: command, action: .bindingTapped(0)))),
    ))
    await desk.until("the listener stands down") { $0.store.health.hotkeyTap == .idle }
    #expect(desk.store.health.degradations.isEmpty, "A tap stood down is not a tap lost")
    recorded.yield(.committed(replacement))
    await desk.until("the listener returns") { $0.store.health.hotkeyTap == .active }
    let bindings = try #require(machine.bindings.value.last)
    #expect(bindings.map(\.hotkey) == (
      command == .activate
        ? [replacement, .testPasteLastTranscript] : [.testRightOption, replacement]
    ))
    #expect(bindings.map(\.route) == [.gesture, .action(.pasteLastTranscript)])
  }

  @Test func `a lost tap is a failure the repair can fix`() async {
    let machine = Machine()
    let desk = machine.launch()
    await desk.until("the key is listened for") { $0.store.health.hotkeyTap == .active }
    machine.tap.value?.finish()
    await desk.until("the loss is noticed") { $0.store.health.degradations == [.hotkeyTapDead] }
    desk.store.send(.repairRequested(.hotkeyTapDead))
    await desk.until("the listener returns") { $0.store.health.hotkeyTap == .active }
    // macOS re-enables a tap it disabled for being slow; only an invalidated one is gone.
    machine.tap.value?.yield(.monitoringInterrupted(.timeout))
    await desk.settle()
    #expect(desk.store.health.hotkeyTap == .active)
    machine.tap.value?.yield(.monitoringInterrupted(.invalidated))
    await desk.until("the loss is noticed") { $0.store.health.hotkeyTap == .dead }
  }

  @Test func `the listener runs for either command, and for none not at all`() async {
    for bound in [true, false] {
      let machine = Machine()
      let desk = machine.launch(settings: {
        $0.bindings.set([], for: .activate)
        if !bound {
          $0.bindings.set([], for: .pasteLastTranscript)
        }
      })
      await desk.until("the launch settles") {
        $0.store.health.hotkeyTap == (bound ? .active : .idle)
          && $0.store.health.engineReadiness == .ready
      }
      #expect(machine.bindings.value.count == (bound ? 1 : 0))
    }
  }

  @Test func `removing the last shortcut stops listening`() async {
    let machine = Machine()
    let desk = machine.launch(settings: { $0.bindings.set([], for: .pasteLastTranscript) })
    await desk.until("the key is listened for") { $0.store.health.hotkeyTap == .active }
    let isOver = Locked(false)
    machine.tap.value?.onTermination = { _ in isOver.setValue(true) }
    desk.store.send(.settingsWindow(
      .settingsPane(.bindingEditors(.element(id: .activate, action: .removeTapped(0)))),
    ))
    await desk.until("the tap is let go") { _ in isOver.value }
    #expect(desk.store.health.hotkeyTap == .idle)
  }

  @Test func `a grant revoked while the app was away is noticed on return`() async {
    let machine = Machine()
    let desk = machine.launch()
    await desk.until("the key is listened for") { $0.store.health.hotkeyTap == .active }
    machine.facts.withValue {
      $0.accessibility = false
      $0.microphone = .denied
    }
    desk.store.send(.applicationBecameActive)
    #expect(desk.store.health.degradations == [.accessibilityDenied, .microphoneAccessDenied])
  }

  // MARK: The model

  @Test func `a missing model is installed in place, once`() async {
    let (engine, readiness) = AsyncStream.makeStream(of: EngineReadiness.self)
    let machine = Machine()
    machine.facts.withValue { $0.consented = false }
    let desk = machine.desk(health: .healthy(but: { $0.engineReadiness = .modelMissing })) {
      $0.asrEngine.installAndPrepare = { asked in
        machine.installs.withValue { $0.append(asked) }
        return engine
      }
    }
    desk.store.send(.repairRequested(.modelMissing))
    #expect(desk.store.health.engineReadiness == .downloading(0))
    desk.store.send(.repairRequested(.modelMissing))
    readiness.yield(.downloading(0.5))
    await desk
      .until("the download reports") { $0.store.health.engineReadiness == .downloading(0.5) }
    // A profile that shares the engine leaves its download running.
    desk.store.send(.settingsWindow(.profiles(.profileSelected(.cerebras))))
    readiness.yield(.ready)
    await desk.until("the model is ready") { $0.store.health.engineReadiness == .ready }
    #expect(machine.installs.value == [.parakeet])
    #expect(machine.facts.consented)
    #expect(!desk.store.onboarding.isPresented)
    desk.store.send(.repairRequested(.modelMissing))
    await desk.settle()
    #expect(machine.installs.value == [.parakeet], "A ready model is not installed again")
  }

  @Test func `consent that cannot be recorded stops the download`() async {
    let machine = Machine()
    machine.facts.withValue { $0.consented = false }
    let desk = machine.desk(health: .healthy(but: { $0.engineReadiness = .modelMissing })) {
      $0.modelDownloadConsent.markConsented = { throw Refusal(message: "disk full") }
    }
    desk.store.send(.repairRequested(.modelMissing))
    await desk.until("the failure is said") {
      $0.store.health.engineReadiness == .failed("Could not record download consent: disk full")
        && $0.sounds == ["drop-error"]
    }
    #expect(machine.installs.value.isEmpty)
    #expect(desk.store.health.degradations == [.modelSetupFailed])
  }

  @Test func `consent already covered by a ready model installs nothing`() async {
    let machine = Machine()
    machine.facts.withValue {
      $0.onboarded = false
      $0.consented = false
    }
    let desk = machine.launch()
    await desk.until("the welcome is up") { $0.store.onboarding.isShowingWelcome }
    desk.store.send(.onboarding(.downloadModel))
    await desk.until("the welcome steps aside") { !$0.store.onboarding.isShowingWelcome }
    #expect(machine.facts.consented && machine.installs.value.isEmpty)
    #expect(desk.store.onboarding.snapshot.hasModelDownloadConsent)
    #expect(desk.store.health.engineReadiness == .ready)
  }

  /// The engine holds the model's files open, so it lets go before they are deleted.
  @Test func `deleting a model unloads its engine first and says what is lost`() async {
    let calls = Locked<[String]>([])
    let desk = Machine().desk {
      $0.asrEngine
        .unload = { engine in calls.withValue { $0.append("unload \(engine.shortName)") } }
      $0.modelLibrary
        .delete = { asset in calls.withValue { $0.append("delete \(asset.rawValue)") } }
    }
    desk.store.send(.settingsWindow(.models(.delegate(.deleteAsset(.parakeet)))))
    await desk.until("the model is gone") { _ in calls.value.count == 2 }
    #expect(calls.value == ["unload Parakeet v2", "delete parakeet"])
    #expect(desk.store.health.degradations == [.modelMissing])

    let failing = Machine().desk {
      $0.asrEngine.unload = { _ in }
      $0.modelLibrary.delete = { _ in throw Refusal(message: "busy") }
    }
    failing.store.send(.settingsWindow(.models(.delegate(.deleteAsset(.gate)))))
    await failing.until("the pane says so") {
      $0.store.settingsWindow.models.assetFailure == "Couldn’t delete the model."
    }
  }

  /// Offline's cleanup model is part of its setup, so consent downloads it beside the engine's;
  /// asked for alone, it is installed and warmed without touching the engine.
  @Test(arguments: [true, false]) func `Offline's cleanup model downloads and warms`(
    withEngine: Bool,
  ) async {
    let machine = Machine()
    let calls = Locked<[String]>([])
    let desk = machine.desk(
      settings: { $0.profiles.active = .offline },
      health: .healthy(but: { $0.engineReadiness = withEngine ? .modelMissing : .ready }),
    ) {
      $0.modelLibrary.isInstalled = { _ in false }
      $0.modelLibrary.install = { asset in calls.withValue { $0.append(asset.rawValue) } }
      $0.cleanup.prepareLocal = { calls.withValue { $0.append("warm") } }
    }
    desk.store.send(withEngine
      ? .onboarding(.delegate(.setupModelRequested))
      : .settingsWindow(.models(.delegate(.downloadAsset(.s1Mini)))))
    await desk
      .until("the model is warm") { _ in calls.value == [ModelAsset.s1Mini.rawValue, "warm"] }
    #expect(machine.installs.value == (withEngine ? [.parakeet] : []))
  }

  @Test(arguments: [OnboardingFeature.Action.useCustomTapped, .useOfflineTapped])
  func `going keyless keeps the engine, or takes Offline's`(choice: OnboardingFeature
    .Action) async
  {
    let machine = Machine()
    machine.facts.withValue { $0.onboarded = false }
    let assets = Locked<[ModelAsset]>([])
    let desk = machine.launch(settings: { $0.profiles.active = .accurate }) {
      $0.keychain.read = { _ in nil }
      $0.asrEngine.prepareInstalled = { _ in
        AsyncStream {
          $0.yield(.ready)
          $0.finish()
        }
      }
      $0.modelLibrary.isInstalled = { _ in false }
      $0.modelLibrary.install = { asset in assets.withValue { $0.append(asset) } }
      $0.cleanup.prepareLocal = {}
    }
    await desk.until("a key is asked for") { $0.store.onboarding.step == .keys }
    #expect(desk.store.health.engine == .cohere)
    desk.store.send(.onboarding(choice))
    #expect(desk.store.onboarding.missingKeys.isEmpty)
    if choice == .useCustomTapped {
      await desk.settle()
      #expect(desk.store.settings.profiles.active == .custom)
      #expect(desk.store.settings.profiles.custom.engine == .cohere)
      #expect(!desk.store.settings.profiles.custom.cleanupEnabled)
      #expect(desk.store.health.engine == .cohere)
      #expect(machine.installs.value.isEmpty && assets.value.isEmpty)
    } else {
      await desk.until("both models download") { _ in
        assets.value == [.s1Mini] && machine.installs.value == [.parakeet]
      }
      #expect(desk.store.health.engine == .parakeet)
    }
  }

  // MARK: Profiles and keys

  @Test func `the profile's cleanup key decides whether it is degraded`() {
    let keys = Locked<[Credential: String]>([:])
    let desk = Machine().desk(settings: { $0.profiles.active = .everyday }) {
      $0.keychain.read = { keys.value[$0] }
    }
    desk.store.send(.settingsWindow(.profiles(.profileSelected(.cerebras))))
    #expect(desk.store.health.missingCleanupKey == .cerebras)
    keys.withValue { $0[Credential(.cerebras)] = "csk-key" }
    desk.store.send(.settingsWindow(.models(.delegate(.keysChanged([Credential(.cerebras)])))))
    #expect(desk.store.health.missingCleanupKey == nil)
    // Custom's cleanup is optional, so its missing key never stops a raw dictation.
    desk.store.send(.settingsWindow(.profiles(.profileSelected(.custom))))
    #expect(desk.store.health.missingCleanupKey == nil)
  }

  @Test func `a download that outlives its profile never speaks for the new one`() async {
    let (parakeet, readiness) = AsyncStream.makeStream(of: EngineReadiness.self)
    let desk = Machine().desk(
      settings: {
        $0.profiles.active = .everyday
        $0.profiles.custom.engine = .scribe
      }, health: .healthy(but: { $0.engineReadiness = .modelMissing }),
    ) {
      $0.asrEngine.installAndPrepare = { _ in parakeet }
      $0.asrEngine.prepareInstalled = { engine in
        AsyncStream {
          $0.yield(engine == .scribe ? .credentialMissing : .failed("network down"))
          $0.finish()
        }
      }
      $0.keychain.read = { $0.provider == .elevenlabs ? nil : "sk-test" }
      $0.cleanup.listModels = { _, _ in .cancelled }
    }
    desk.store.send(.repairRequested(.modelMissing))
    desk.store.send(.settingsWindow(.profiles(.profileSelected(.custom))))
    await desk.until("Scribe answers") { $0.store.health.degradations == [.engineKeyMissing] }
    readiness.yield(.failed("network down"))
    await desk.until("Parakeet's failure is noted") {
      $0.store.health.readinessByEngine[.parakeet] == .failed("network down")
    }
    #expect(desk.store.health.degradations == [.engineKeyMissing])
    #expect(desk.sounds.isEmpty)
    desk.store.send(.settingsWindow(.profiles(.profileSelected(.everyday))))
    await desk.until("Parakeet is in use again") {
      $0.store.health.degradations == [.modelSetupFailed]
    }
    #expect(desk.sounds.isEmpty, "An old failure is not news")
  }

  @Test func `an engine failure is heard once`() async {
    let desk = Machine().desk()
    desk.store.send(.engineReadinessUpdated(.parakeet, .failed("first")))
    desk.store.send(.engineReadinessUpdated(.parakeet, .failed("second")))
    await desk.until("the cue plays") { $0.sounds == ["drop-error"] }
    await desk.settle()
    #expect(desk.sounds == ["drop-error"])
    #expect(desk.store.health.engineReadiness == .failed("second"))
  }

  /// A refused key is the profile needing setup again, not the engine breaking.
  @Test func `a hosted engine that refuses its key needs a key`() async {
    let desk = Machine().desk(
      settings: { $0.profiles.custom.engine = .scribe },
      health: .healthy(but: {
        $0.engine = .scribe
        $0.engineReadiness = .ready
      }),
    ) { $0.asrEngine.submit = { _, _, _ in throw ASREngineError.credentialRejected } }
    await desk.hold()
    desk.release()
    await desk.until("the failure is said") { $0.notice == .transcriptionFailed }
    #expect(desk.store.health.degradations == [.engineKeyMissing])
  }

  // MARK: Files

  /// Writing over a broken file is its repair, whether by the reset button or by any setting.
  @Test(arguments: [true, false]) func `an unreadable settings file is left alone until repaired`(
    resets: Bool,
  ) async throws {
    let folder = try TemporaryFolder()
    let file = folder.url.appending(path: "settings.json")
    let malformed = Data("{ \"soundTheme\": ".utf8)
    try malformed.write(to: file)
    let settings = withDependencies { $0.defaultFileStorage = .fileSystem } operation: {
      Shared(
        wrappedValue: .defaults,
        .fileStorage(file, decode: SettingsCoding.decode, encode: SettingsCoding.encode),
      )
    }
    let desk = Machine().launch(stored: settings)
    await desk.until("the file is flagged") {
      $0.store.health.degradations.contains(.settingsFileUnreadable)
    }
    #expect(try Data(contentsOf: file) == malformed)
    desk.store.send(.settingsWindow(.settingsPane(
      resets ? .delegate(.resetFile(.settings)) : .soundThemeSelected(.hum),
    )))
    await desk.until("the flag clears") {
      !$0.store.health.degradations.contains(.settingsFileUnreadable)
    }
    let saved = try SettingsCoding.decode(Data(contentsOf: file))
    #expect(resets ? saved == .defaults : saved.soundTheme == .hum)
  }

  // MARK: What counts as broken

  @Test func `failures are listed worst first and progress is not one`() {
    func broken(_ change: (inout AppHealth) -> Void) -> [Degradation] {
      AppHealth.healthy(but: change).degradations
    }
    #expect(broken { _ in }.isEmpty)
    for readiness in [EngineReadiness.downloading(0.42), .compiling, .prewarming] {
      #expect(broken { $0.engineReadiness = readiness }.isEmpty)
    }
    #expect(broken { $0.micStatus = .undetermined }.isEmpty)
    for status in [MicPermissionStatus.denied, .restricted, .unknown] {
      #expect(broken { $0.micStatus = status } == [.microphoneAccessDenied])
    }
    #expect(broken { $0.accessibilityGranted = false } == [.accessibilityDenied])
    #expect(broken { $0.engineReadiness = .failed("crashed") } == [.modelSetupFailed])
    // A revoked grant kills the tap, so it speaks for both.
    for accessibilityGranted in [true, false] {
      #expect(broken {
        $0.hotkeyTap = .dead
        $0.micStatus = .denied
        $0.accessibilityGranted = accessibilityGranted
        $0.engineReadiness = .modelMissing
      } == [
        accessibilityGranted ? .hotkeyTapDead : .accessibilityDenied, .microphoneAccessDenied,
        .modelMissing,
      ])
    }
  }
}

// MARK: - Machine

/// The Mac a launch finds: what was granted, consented to, and installed before.
@MainActor private struct Machine {
  struct Facts {
    var onboarded = true
    var consented = true
    var accessibility = true
    var microphone = MicPermissionStatus.granted
    var readiness = EngineReadiness.ready
  }

  let facts = Locked(Facts())
  let installs = Locked<[SpeechEngine]>([])
  let bindings = Locked<[[HotkeyBinding<HotkeyAction>]]>([])
  let tap = Locked<AsyncStream<HotkeyListenerEvent<HotkeyAction>>.Continuation?>(nil)

  func launch(
    settings: (inout MiniWhisperSettings) -> Void = { $0.profiles.active = .everyday },
    stored: Shared<MiniWhisperSettings>? = nil,
    _ override: @escaping (inout DependencyValues) -> Void = { _ in },
  ) -> Desk {
    let desk = desk(settings: settings, stored: stored, health: AppHealth(), override)
    desk.store.send(.task)
    return desk
  }

  func desk(
    settings: (inout MiniWhisperSettings) -> Void = { _ in },
    stored: Shared<MiniWhisperSettings>? = nil, health: AppHealth = .healthy,
    _ override: @escaping (inout DependencyValues) -> Void = { _ in },
  ) -> Desk {
    let facts = facts
    let installs = installs
    let bindings = bindings
    let tap = tap
    return Desk(settings: settings, stored: stored, health: health) {
      $0.audioCapture.prepare = { _ in }
      $0.accessibilityPermission.hasPermission = { facts.accessibility }
      $0.microphonePermission.status = { facts.microphone }
      $0.screenContext.hasScreenRecording = { false }
      $0.onboardingCompletion.isCompleted = { facts.onboarded }
      $0.modelDownloadConsent.isConsented = { facts.consented }
      $0.modelDownloadConsent.markConsented = { facts.withValue { $0.consented = true } }
      $0.asrEngine.prepareInstalled = { _ in
        AsyncStream {
          $0.yield(facts.readiness)
          $0.finish()
        }
      }
      $0.asrEngine.installAndPrepare = { engine in
        installs.withValue { $0.append(engine) }
        return AsyncStream { $0.finish() }
      }
      $0.hotkeyListener.events = { asked in
        bindings.withValue { $0.append(asked) }
        let (events, continuation) = AsyncStream.makeStream(
          of: HotkeyListenerEvent<HotkeyAction>.self,
        )
        tap.setValue(continuation)
        continuation.yield(.monitoringStarted)
        return events
      }
      override(&$0)
    }
  }
}
