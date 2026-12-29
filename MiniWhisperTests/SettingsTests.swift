import AppSettings
import ASREngine
import AudioCapture
import ComposableArchitecture
import Foundation
import HotkeyListener
@testable import MiniWhisper
import Testing

// MARK: - SettingsTests

/// The Settings pane's own decisions: what the cursor can reach, what a press does, and what a
/// choice tells the rest of the app. How the rows look and take keys is WindowTests' business.
@MainActor struct SettingsTests {
  // MARK: Internal

  // MARK: Cursor

  @Test func `the cursor walks rows and their controls, and stops at the ends`() {
    let pane = pane { $0.bindings.set([.testRightOption, .test(15)], for: .activate) }
    #expect(pane.state.cursorTarget == .binding(.activate, 0))
    pane.send(.leftPressed, .rightPressed, .rightPressed)
    #expect(pane.state.cursorTarget == .binding(.activate, 1))
    // Moving to another row starts at its first control, here and on the way back.
    pane.send(.rowMoved(.next))
    #expect(pane.state.cursorTarget == .binding(.pasteLastTranscript, 0))
    pane.send(.rowMoved(.previous))
    #expect(pane.state.cursorTarget == .binding(.activate, 0))

    pane.send(.rowMoved(.next), .rowMoved(.next), .leftPressed)
    #expect(pane.state.cursorTarget == .microphone)
    pane.send(.rowMoved(.next))
    #expect(pane.state.cursorTarget == .soundPicker)
    pane.send(.rightPressed)
    #expect(pane.state.cursorTarget == .soundPreview)
    pane.send(.rowMoved(.next), .rowMoved(.next))
    #expect(pane.state.cursorTarget == .launchAtLogin)
  }

  @Test func `Return opens a pop-up rather than changing it`() {
    let pane = pane()
    pane.send(.cursorHovered(.microphone), .pressRequested)
    #expect(pane.state.microphoneActivation == 1)
    pane.send(.cursorHovered(.sound), .pressRequested)
    #expect(pane.state.soundActivation == 1)
    #expect(pane.state.settings == .defaults)
  }

  @Test func `a fixed problem takes its row, and the cursor on it, away`() {
    let pane = pane(health: .healthy { $0.micStatus = .denied })
    #expect(pane.state.cursorRow == .repair(.microphoneAccessDenied))
    pane.state.$health.withLock { $0.micStatus = .granted }
    #expect(pane.state.cursorTarget == .binding(.activate, 0))
  }

  // MARK: Repairs

  @Test func `problems come first and each opens its own door`() {
    let pane = pane(health: AppHealth(micStatus: .denied, engineReadiness: .failed("nope")))
    for problem in [Degradation.accessibilityDenied, .microphoneAccessDenied, .modelSetupFailed] {
      #expect(pane.state.cursorRow == .repair(problem))
      pane.send(.pressRequested)
      #expect(pane.sent.last == .delegate(.repair(problem)))
      pane.send(.rowMoved(.next))
    }
    #expect(pane.state.cursorRow == .shortcut(.activate))
  }

  /// An unreadable file offers two doors; the destructive one asks before it is opened.
  @Test func `an unreadable file is shown at once but reset only once confirmed`() {
    let pane = pane(health: .healthy { $0.unreadableFiles = [.history] })
    pane.send(.pressRequested)
    #expect(pane.sent.last == .delegate(.revealFile(.history)))
    pane.send(.rightPressed, .pressRequested)
    #expect(pane.state.pendingReset == .history)
    pane.send(.resetFileCancelled)
    #expect(pane.state.pendingReset == nil)
    #expect(!pane.sent.contains(.delegate(.resetFile(.history))))
    pane.send(.pressRequested, .resetFileConfirmed)
    #expect(pane.sent.last == .delegate(.resetFile(.history)))
    #expect(pane.state.pendingReset == nil)
  }

  // MARK: Microphone

  @Test func `a chosen microphone is saved, prewarmed, and metered; choosing it again is nothing`(
  ) async {
    let prepared = Locked<[MicrophoneSelection]>([])
    let metered = Locked<[MicrophoneSelection]>([])
    let desk = Desk {
      $0.audioCapture.prepare = { selection in prepared.withValue { $0.append(selection) } }
      $0.audioInputLevels.levels = { selection in
        metered.withValue { $0.append(selection) }
        return AsyncStream { $0.finish() }
      }
    }
    let choice = MicrophoneSelection.device(uid: studio.uid, lastKnownName: studio.name)
    desk.pane(.inputDevicesUpdated(.init(devices: [builtIn, studio], defaultDevice: builtIn)))
    desk.pane(.microphoneSelected(choice))
    await desk.until("it is prewarmed") { _ in prepared.value == [choice] }
    await desk.until("it is metered") { _ in metered.value == [choice] }
    #expect(desk.store.settings.microphone == choice)

    desk.pane(.microphoneSelected(choice))
    await desk.settle()
    #expect(prepared.value == [choice])
  }

  @Test func `a missing microphone stays chosen and takes over again when it returns`() {
    let choice = MicrophoneSelection.device(uid: studio.uid, lastKnownName: studio.name)
    let pane = pane { $0.microphone = choice }
    pane.send(.inputDevicesUpdated(.init(devices: [builtIn], defaultDevice: builtIn)))
    #expect(pane.state.unavailableMicrophoneName == "Studio Microphone")
    #expect(pane.state.microphone == choice)
    #expect(!pane.sent.contains(.delegate(.microphoneChanged(choice))))
    pane.send(.inputDevicesUpdated(.init(devices: [builtIn, studio], defaultDevice: builtIn)))
    #expect(pane.state.unavailableMicrophoneName == nil)
    #expect(pane.sent.contains(.delegate(.microphoneChanged(choice))))
  }

  @Test func `following the system default follows it when it moves`() {
    let pane = pane()
    pane.send(.inputDevicesUpdated(.init(devices: [builtIn, studio], defaultDevice: builtIn)))
    #expect(!pane.sent.contains(.delegate(.microphoneChanged(.systemDefault))))
    pane.send(.inputDevicesUpdated(.init(devices: [builtIn, studio], defaultDevice: studio)))
    #expect(pane.sent.contains(.delegate(.microphoneChanged(.systemDefault))))
  }

  @Test func `the pane listens to the microphone only while it is open`() async {
    let (levels, speak) = AsyncStream.makeStream(of: AudioLevel.self)
    let (snapshots, plug) = AsyncStream.makeStream(of: AudioInputDeviceSnapshot.self)
    let closed = Locked(0)
    speak.onTermination = { _ in closed.withValue { $0 += 1 } }
    plug.onTermination = { _ in closed.withValue { $0 += 1 } }
    let pane = pane(dependencies: {
      $0.audioInputDevices.snapshots = { snapshots }
      $0.audioInputLevels.levels = { _ in levels }
      $0.launchAtLogin.isRegistered = { true }
    })
    pane.send(.task)
    let level = AudioLevel(decibels: -36, normalizedPower: 0.4)
    speak.yield(level)
    plug.yield(.init(devices: [builtIn], defaultDevice: builtIn))
    await pane.until("the level is metered") { $0.inputLevel == level }
    await pane.until("the devices are listed") { $0.inputDevices.devices == [builtIn] }
    #expect(pane.state.launchAtLoginRegistered)
    pane.send(.paneClosed)
    await pane.until("both streams are let go") { _ in closed.value == 2 }
    #expect(pane.state.inputLevel == nil)
  }

  // MARK: Sound

  @Test func `a chosen theme is heard, start then done, and a newer one cuts it off`() async {
    let clock = TestClock()
    let played = Locked<[String]>([])
    let pane = pane(dependencies: {
      $0.continuousClock = clock
      $0.sounds.play = { name in played.withValue { $0.append(name) } }
    })
    pane.send(.soundPreviewRequested)
    await pane.until("the first starts") { _ in played.value == ["drop-activate"] }
    pane.send(.soundThemeSelected(.hum))
    await pane.until("the second starts") { _ in played.value.count == 2 }
    await clock.advance(by: .milliseconds(699))
    #expect(played.value == ["drop-activate", "hum-activate"])
    await clock.advance(by: .milliseconds(1))
    await pane.until("the second ends") { $0.lastPlayedSound == "hum-complete" }
    #expect(played.value == ["drop-activate", "hum-activate", "hum-complete"])
    #expect(pane.state.settings.soundTheme == .hum)

    pane.send(.soundPreviewRequested)
    await pane.until("a preview starts") { _ in played.value.count == 4 }
    pane.send(.soundThemeSelected(.silent))
    await clock.advance(by: .seconds(1))
    #expect(played.value.count == 4)
  }

  // MARK: Login

  @Test(arguments: [true, false]) func `the login toggle shows what macOS says, not what was asked`(
    isAllowed: Bool,
  ) async {
    let registered = Locked(false)
    let pane = pane(dependencies: {
      $0.launchAtLogin.isRegistered = { registered.value }
      $0.launchAtLogin.setRegistered = {
        guard isAllowed else {
          throw WorkspaceError.openFailed(SystemSettingsPane.microphone)
        }
        registered.setValue($0)
      }
    })
    pane.send(.cursorHovered(.launchAtLogin))
    await pane.run(.pressRequested)
    #expect(pane.state.launchAtLoginRegistered == isAllowed)
  }

  // MARK: Shortcuts

  @Test func `a recorded chord replaces the binding pressed, live as it is held`() async {
    let (events, keyboard) = AsyncStream.makeStream(of: HotkeyRecorderEvent.self)
    let pane = pane {
      $0.bindings.set([.testRightOption, .test(15)], for: .activate)
    }
    dependencies: {
      $0.hotkeyListener.record = { events }
    }
    pane.send(.rightPressed, .pressRequested, .edit(.activate, .recorderReady))
    let held = HotkeyRecordingChord(keyCodes: [1], modifiers: [.rightControl])
    keyboard.yield(.chordChanged(held))
    await pane.until("the chord shows") { $0.bindingEditors[id: .activate]?.liveChord == held }
    keyboard.yield(.validationFailed(.multipleKeys))
    await pane.until("why it cannot be used") {
      $0.bindingEditors[id: .activate]?.validationMessage == "Use at most one non-modifier key."
    }
    #expect(pane.isRecording(.activate))
    keyboard.yield(.committed(.test(1)))
    await pane.until("it is bound") { $0.bindingEditors[id: .activate]?.target == nil }
    #expect(pane.hotkeys(.activate) == [.testRightOption, .test(1)])
    #expect(pane.state.bindingEditors[id: .activate]?.liveChord == nil)
  }

  @Test func `a recorder that cannot run gives the shortcut back`() async {
    struct NoTap: Error {}
    let pane = pane(dependencies: { $0.hotkeyListener.record = { throw NoTap() } })
    pane.send(.edit(.activate, .bindingTapped(0)), .edit(.activate, .recorderReady))
    await pane.until("recording is over") { _ in !pane.isRecording(.activate) }
    #expect(pane.hotkeys(.activate) == [.testRightOption])
  }

  /// A chord in use anywhere, its own place included, changes nothing and says nothing.
  @Test(arguments: [
    Hotkey.testRightOption, .test(15), .testPasteLastTranscript,
  ]) func `a chord already bound is quietly refused`(chord: Hotkey) {
    let pane = pane { $0.bindings.set([.testRightOption, .test(15)], for: .activate) }
    pane.record(.committed(chord), for: .activate, over: .bindingTapped(0))
    pane.record(.committed(chord), for: .activate, over: .addTapped)
    #expect(pane.hotkeys(.activate) == [.testRightOption, .test(15)])
    #expect(pane.hotkeys(.pasteLastTranscript) == [.testPasteLastTranscript])
    #expect(pane.state.bindingEditors[id: .activate]?.validationMessage == nil)
    #expect(!pane.isRecording(.activate))
  }

  @Test(arguments: HotkeyCommand.allCases) func `each command keeps its own shortcuts`(
    command: HotkeyCommand,
  ) throws {
    let pane = pane()
    let other = try #require(HotkeyCommand.allCases.first { $0 != command })
    let original = pane.hotkeys(command)
    let untouched = pane.hotkeys(other)
    pane.record(.committed(.test(1)), for: command, over: .addTapped)
    #expect(pane.hotkeys(command) == original + [.test(1)])
    pane.record(.cancelled, for: command, over: .bindingTapped(0))
    #expect(pane.hotkeys(command) == original + [.test(1)])
    pane.send(.edit(command, .removeTapped(0)))
    #expect(pane.hotkeys(command) == [.test(1)])
    #expect(pane.hotkeys(other) == untouched)
  }

  @Test func `one shortcut records at a time, in a chip of its own when it is new`() {
    let pane = pane()
    pane.send(.edit(.activate, .addTapped))
    #expect(pane.state.targets == [.binding(.activate, 0), .recording(.activate)])
    pane.send(.cursorHovered(.shortcut(.pasteLastTranscript)), .pressRequested)
    #expect(pane.isRecording(.activate))
    #expect(!pane.isRecording(.pasteLastTranscript))
  }

  @Test func `removing the last shortcut leaves the cursor on Set, which records one`() {
    let pane = pane { $0.bindings.set([.testRightOption, .test(15)], for: .activate) }
    pane.send(.rightPressed, .edit(.activate, .removeTapped(1)))
    #expect(pane.state.cursorTarget == .binding(.activate, 0))
    // The window reads this to decide whether Left goes back to the sidebar.
    #expect(pane.state.cursor.target == 0)
    pane.send(.edit(.activate, .removeTapped(0)))
    #expect(pane.state.cursorTarget == .set(.activate))
    pane.send(.pressRequested)
    #expect(pane.state.bindingEditors[id: .activate]?.target == .new)
  }

  // MARK: Private

  private let builtIn = AudioInputDevice(uid: "built-in", name: "MacBook Pro Microphone")
  private let studio = AudioInputDevice(uid: "studio", name: "Studio Microphone")

  private func pane(
    health: AppHealth = .healthy, _ adjust: (inout MiniWhisperSettings) -> Void = { _ in },
    dependencies: @escaping (inout DependencyValues) -> Void = { _ in },
  ) -> Bench<SettingsPaneFeature> {
    var settings = MiniWhisperSettings.defaults
    adjust(&settings)
    return Bench(
      SettingsPaneFeature(),
      .init(settings: Shared(value: settings), health: Shared(value: health)), dependencies,
    )
  }
}

// MARK: - Shorthand

private extension Bench<SettingsPaneFeature> {
  func hotkeys(_ command: HotkeyCommand) -> [Hotkey] {
    state.settings.bindings.hotkeys(for: command)
  }

  func isRecording(_ command: HotkeyCommand) -> Bool {
    state.bindingEditors[id: command]?.target != nil
  }

  /// Starts a recording and ends it with this, as the recorder would report it.
  func record(
    _ ending: HotkeyRecorderEvent, for command: HotkeyCommand,
    over start: HotkeyBindingsFeature.Action,
  ) {
    send(.edit(command, start), .edit(command, .recorderEvent(ending)))
  }
}

private extension SettingsPaneFeature.Action {
  static func edit(_ command: HotkeyCommand, _ action: HotkeyBindingsFeature.Action) -> Self {
    .bindingEditors(.element(id: command, action: action))
  }
}

private extension Desk {
  func pane(_ action: SettingsPaneFeature.Action) {
    store.send(.settingsWindow(.settingsPane(action)))
  }
}

extension Hotkey {
  /// Right ⌃ and a key, a chord none of the defaults use.
  static func test(_ keyCode: UInt16) -> Hotkey {
    try! Hotkey(keyCode: keyCode, modifiers: [.rightControl])
  }
}
