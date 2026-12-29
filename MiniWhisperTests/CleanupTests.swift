import AppSettings
import ASREngine
import ComposableArchitecture
import FieldContext
import Foundation
import History
import HotkeyListener
import Metrics
@testable import MiniWhisper
import ModelLibrary
import Testing
import TranscriptCleanup

/// The wait on the cleanup endpoint: what is asked, what its answer changes, and everything a
/// user can do to it before it answers.
@MainActor struct CleanupTests {
  // MARK: Internal

  // MARK: The pass

  @Test func `the cleaned text is what lands, and History keeps both`() async throws {
    let desk = Desk(cleanup: .answers(.cleaned("--help", stripped: [.leadingLabel, .codeFence])))
    desk.world.withValue {
      $0.frontmost = .pane("%3")
      $0.field = .available(.field(before: "$ "))
    }
    await desk.dictate("dash dash help")
    await desk.until("the entry is kept") { $0.entries.count == 1 }

    let request = try #require(desk.world.requests.first)
    #expect(request.transcript == "dash dash help")
    #expect(request.targetBundleID == "com.mitchellh.ghostty")
    #expect(request.focusedTextContext == .field(before: "$ "))
    #expect(desk.pasted == ["--help"])
    #expect(desk.store.lastTranscript == "--help")
    let entry = try #require(desk.entries.first)
    #expect(entry.original?.text == "dash dash help")
    #expect(try entry.original?.cleanup == CleanupRecord(
      disposition: .cleaned("--help"), model: "gpt-oss-120b",
      endpoint: #require(URL(string: "https://gateway.example/v1")), durationSeconds: 0,
    ))

    // One line for the dictation, joined to its entry by id, with the shape of each text and none
    // of the words.
    #expect(desk.world.metrics.count == 1)
    let metrics = try #require(desk.world.metrics.first)
    let line = try String(decoding: MetricsLog.line(metrics), as: UTF8.self)
    #expect(metrics.id == entry.id)
    for expected in [
      #""outcome":"delivered""#, #""stripped":["leadingLabel","codeFence"]"#, #""kind":"tmux""#,
      #""raw":{"chars":14,"end":"none","first":"lower","upper":0,"words":3}"#,
      #""cleaned":{"chars":6,"end":"none","first":"lower","upper":0,"words":1}"#,
    ] {
      #expect(line.contains(expected))
    }
    #expect(!line.contains("dash") && !line.contains("--help"))
  }

  @Test func `a pass that fails delivers the words as heard and says so`() async {
    for failure in [
      CleanupFailure.unreachable("connection refused"), .timedOut(10),
      .httpStatus(code: 503, message: "overloaded"), .degenerateResponse(.empty),
    ] {
      let desk = Desk(cleanup: .answers(.failed(failure)))
      await desk.dictate("dash dash help")
      await desk.until("the entry is kept") {
        $0.entries.count == 1 && $0.notice == .cleanupUnavailable
      }
      #expect(desk.pasted == ["dash dash help"])
      #expect(desk.entries.first?.original?.cleanup?.disposition == .failed(failure.historyDetail))
    }
  }

  /// A refused key reads invalid from the dictation that was refused until one that cleans.
  @Test func `a refused key is marked until a pass succeeds`() async {
    let desk = Desk(cleanup: .answers(.failed(.httpStatus(code: 401, message: nil))))
    await desk.dictate("one")
    await desk.until("the key is marked") {
      $0.store.health.rejectedKeys == [Credential(service: .host("gateway.example"))]
    }
    await desk.until("the entry is kept") { $0.entries.count == 1 }
    desk.world.withValue { $0.cleanup = .answers(.failed(.timedOut(10))) }
    await desk.dictate("two")
    await desk.until("the entry is kept") { $0.entries.count == 2 }
    #expect(!desk.store.health.rejectedKeys.isEmpty, "A timeout says nothing about the key")
    desk.world.withValue { $0.cleanup = .answers(.cleaned("three", stripped: [])) }
    await desk.dictate("three")
    await desk.until("the key is cleared") { $0.store.health.rejectedKeys.isEmpty }
  }

  @Test func `an unreadable Keychain fails the pass, not the dictation`() async {
    let desk = Desk(cleanup: .thinks) {
      $0.keychain.read = { _ in throw KeychainError(operation: .read, status: -25300) }
    }
    await desk.dictate("as heard")
    await desk.until("the entry is kept") { $0.entries.count == 1 }
    #expect(desk.pasted == ["as heard"] && desk.world.requests.isEmpty)
    #expect(desk.entries.first?.original?.cleanup?.disposition == .failed("keyUnreadable"))
  }

  /// A Custom endpoint may take no key; a provider's profile without one has nothing to run.
  @Test(arguments: [ProfileID.custom, .everyday])
  func `only Custom is cleaned without a key`(profile: ProfileID) async {
    let sentKeys = Locked<[String?]>([])
    let desk = Desk(cleanup: .thinks, settings: { $0.profiles.active = profile }) {
      $0.keychain.read = { _ in nil }
      $0.cleanup.clean = { _, _, key in
        sentKeys.withValue { $0.append(key) }
        return .cleaned("cleaned", stripped: [])
      }
    }
    await desk.dictate("as heard")
    await desk.until("the entry is kept") { $0.entries.count == 1 }
    #expect(sentKeys.value == (profile == .custom ? [nil] : []))
    #expect(desk.pasted == [profile == .custom ? "cleaned" : "as heard"])
  }

  @Test func `an unfinished Custom endpoint is a pass-through`() async {
    let desk = Desk(cleanup: .thinks, settings: { $0.profiles.custom.endpoint = nil })
    await desk.dictate("as heard")
    await desk.until("the entry is kept") { $0.entries.count == 1 }
    #expect(desk.pasted == ["as heard"] && desk.world.requests.isEmpty)
    #expect(desk.entries.first?.original?.cleanup == nil)
  }

  @Test(arguments: [true, false])
  func `Offline cleans on this Mac once its model is there`(installed: Bool) async {
    let desk = Desk(cleanup: .thinks, settings: { $0.profiles.active = .offline }) {
      $0.keychain.read = { _ in
        Issue.record("Offline never reads a key")
        return nil
      }
      $0.modelLibrary.isInstalled = { $0 != .s1Mini || installed }
      $0.cleanup.cleanLocally = { transcript, timeout in
        #expect(timeout == MiniWhisperSettings.defaults.cleanupTimeout)
        return .cleaned("local \(transcript)", stripped: [])
      }
    }
    await desk.dictate("words")
    await desk.until("the entry is kept") { $0.entries.count == 1 }
    #expect(desk.pasted == [installed ? "local words" : "words"])
    #expect(desk.entries.first?.original?.cleanup?.model == (installed ? "s1-mini" : nil))
    #expect(desk.world.requests.isEmpty)
  }

  /// The engine heard the dictation under one profile, so that profile cleans it.
  @Test func `switching profile mid-dictation leaves its cleanup alone`() async {
    let engine = Turnstile()
    let keysRead = Locked<[Credential]>([])
    let desk = Desk(cleanup: .answers(.cleaned("cleaned", stripped: []))) {
      $0.asrEngine.submit = { _, _, _ in
        await engine.wait()
        return .transcript("words")
      }
      $0.keychain.read = { credential in
        keysRead.withValue { $0.append(credential) }
        return "sk-test"
      }
    }
    await desk.hold()
    desk.release()
    await desk.until("the recording is over") { $0.store.pendingDictation != nil }
    desk.store.state.$settings.withLock { $0.profiles.active = .everyday }
    engine.open()
    await desk.until("the entry is kept") { $0.entries.count == 1 }
    #expect(desk.entries.first?.original?.cleanup?.model == "gpt-oss-120b")
    #expect(keysRead.value == [Credential(service: .host("gateway.example"))])
  }

  /// Text mode reads the screen as words and keeps its picture for History; Screenshot mode shows
  /// cleanup the picture. Either way a short dictation waits for the read that began at its press.
  @Test(arguments: [
    ScreenCapture(
      context: ScreenContext(
        windowTitle: "agent", structured: .init(source: .tmux, text: "CleanupPlan.keyUnreadable"),
        recognizedText: nil,
      ),
      screenshot: Data([0xFF, 0xD8]), showsScreenshot: false,
    ),
    ScreenCapture(context: nil, screenshot: Data([0xFF, 0xD8]), showsScreenshot: true),
  ]) func `cleanup waits for the screen, then reads it`(screen: ScreenCapture) async {
    let reading = Turnstile()
    let desk = Desk(
      cleanup: .answers(.cleaned("cleaned", stripped: [])),
      settings: { $0.profiles.setScreenContextMode(.text, for: .custom) },
    ) {
      $0.screenContext.capture = { _, _ in
        await reading.wait()
        return screen
      }
    }
    await desk.dictate("words")
    await desk.until("the field is read") { $0.store.pendingDictation?.capture != nil }
    await desk.settle()
    #expect(desk.world.requests.isEmpty)
    reading.open()
    await desk.until("the entry is kept") { $0.entries.count == 1 }
    #expect(desk.world.requests.map(\.screenContext) == [screen.context])
    #expect(desk.world
      .requests
      .map(\.screenshot) == [screen.showsScreenshot ? screen.screenshot : nil])
    #expect(desk.entries.first?.screenContext == screen.context)
  }

  // MARK: The wait

  @Test func `the pill offers the skip while the endpoint thinks`() async {
    let desk = await polishing()
    #expect(desk.store.pill.presentation == .polishing(.init(skipComponents: ["Right ⌥"])))
    desk.endpointAnswers(.cleaned("cleaned", stripped: []))
    await desk.until("the pill is gone") { $0.store.pill.presentation == nil }
    #expect(desk.store.gestureMachine.phase == .idle)
  }

  @Test func `a tap while polishing pastes as heard, once`() async {
    let desk = await polishing()
    await desk.tap()
    await desk.until("the entry is kept") { $0.entries.count == 1 }
    #expect(desk.pasted == ["as heard"])
    #expect(desk.entries.first?.original?.cleanup?.disposition == .skipped)
    #expect(desk.store.gestureMachine.phase == .idle)
    await desk.until("the tap's recording is gone") { $0.store.recording.phase == .idle }
    #expect(!desk.store.dictationInFlight)
    // The endpoint answers late, for a dictation nothing is waiting on any more.
    desk.endpointAnswers(.cleaned("too late", stripped: []))
    await desk.settle()
    #expect(desk.pasted == ["as heard"] && desk.entries.count == 1)
  }

  @Test func `a hold while polishing detaches the dictation and records the next`() async {
    let desk = await polishing()
    await desk.hold()
    #expect(desk.pasted.isEmpty)
    desk.endpointAnswers(.cleaned("cleaned", stripped: []))
    await desk.until("the first is kept") { $0.entries.count == 1 }
    #expect(desk.pasted == ["cleaned"])
    #expect(desk.entries.first?.original?.cleanup?.disposition == .cleaned("cleaned"))
    #expect(desk.store.lastTranscript == "cleaned")
    // The microphone is open and the pill is the next dictation's, so the first ends unannounced.
    #expect(desk.store.recording.phase == .recording)
    #expect(desk.sounds.count(where: { $0 == "drop-complete" }) == 0)
    #expect(desk.world.metrics.first?.gesture?.detached == true)
  }

  @Test func `a press that cannot record leaves the dictation polishing`() async {
    let desk = await polishing()
    desk.store.send(.engineReadinessUpdated(desk.store.health.engine, .failed("model failure")))
    await desk.tap()
    await desk.settle()
    #expect(desk.store.backgroundDictations.isEmpty)
    #expect(desk.store.gestureMachine.phase == .cleanupPending)
    desk.endpointAnswers(.cleaned("cleaned", stripped: []))
    await desk.until("the entry is kept") { $0.entries.count == 1 }
    #expect(desk.pasted == ["cleaned"])
  }

  @Test func `Return while polishing submits the cleaned text; again, the text as heard`() async {
    for returns in 1 ... 2 {
      let desk = await polishing()
      desk.send(.submitKey)
      await desk.until("the pill promises to submit") { $0.store.pill.submits }
      #expect(desk.store.gestureMachine.phase == .cleanupPending)
      if returns == 2 {
        desk.send(.submitKey)
      } else {
        desk.endpointAnswers(.cleaned("cleaned", stripped: []))
      }
      await desk.until("the entry is kept") { $0.entries.count == 1 }
      #expect(desk.world.pasted == [
        .init(text: returns == 1 ? "cleaned" : "as heard", target: .editor, submits: true),
      ])
      #expect(desk.store.gestureMachine.phase == .idle)
      if returns == 2 {
        #expect(desk.entries.first?.original?.cleanup?.disposition == .skipped)
        desk.endpointAnswers(.cancelled)
      }
    }
  }

  /// The same key interrupts a terminal agent, so Escape cancels only where the dictation lands.
  @Test(arguments: [true, false]) func `Escape cancels at the target alone`(atTarget: Bool) async {
    let desk = await polishing()
    if !atTarget {
      desk.world.withValue { $0.frontmost = .browser }
    }
    desk.send(.escape)
    if atTarget {
      await desk.until("the entry is kept") {
        $0.entries.count == 1 && $0.notice == .cancelledSavedToHistory
      }
      #expect(desk.pasted.isEmpty)
      #expect(desk.entries.first?.original?.text == "as heard")
      #expect(desk.entries.first?.original?.cleanup?.disposition == .skipped)
      #expect(desk.sounds.last == "drop-cancel")
      desk.endpointAnswers(.cancelled)
    } else {
      await desk.settle()
      #expect(desk.notice == nil && desk.entries.isEmpty)
      desk.endpointAnswers(.cleaned("cleaned", stripped: []))
      await desk.until("the entry is kept") { $0.entries.count == 1 }
      #expect(desk.pasted == ["cleaned"])
    }
  }

  // MARK: Private

  /// A dictation heard as "as heard", waiting on the endpoint.
  private func polishing() async -> Desk {
    let desk = Desk(cleanup: .thinks)
    await desk.dictate("as heard")
    await desk.until("it is polishing") {
      $0.world.thinking.count == 1 && $0.store.gestureMachine.phase == .cleanupPending
    }
    return desk
  }
}
