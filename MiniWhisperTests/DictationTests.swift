import AppSettings
import ASREngine
import AudioCapture
import ComposableArchitecture
import FieldContext
import Foundation
import History
import HotkeyListener
import Metrics
@testable import MiniWhisper
import SpeechDictionary
import Testing
import TranscriptCleanup

// MARK: - DictationTests

/// One full pass, press to paste: what a dictation delivers, where, and what it leaves behind.
@MainActor struct DictationTests {
  // MARK: Delivery

  @Test func `a hold records, transcribes, and pastes what was said, joined to its field`(
  ) async throws {
    let desk = Desk()
    desk.world.withValue { $0.field = .available(.field(before: "We arrived at noon.")) }
    await desk.hold()
    #expect(desk.store.pill.presentation == .recording(
      .init(inputDeviceName: "Test Microphone", level: 0, isLive: true),
    ))
    // The profile picker holds still while its profile is listening.
    #expect(desk.store.settingsWindow.profiles.isRecording)
    desk.world.withValue { $0.heard = .transcript("delivered text") }
    desk.release()
    await desk.until("the entry is kept") { $0.entries.count == 1 }

    #expect(desk.world.pasted == [.init(text: " Delivered text", target: .editor, submits: false)])
    #expect(desk.sounds == ["drop-activate", "drop-complete"])
    #expect(!desk.store.settingsWindow.profiles.isRecording)
    let entry = try #require(desk.entries.first)
    #expect(entry.original?.text == "delivered text")
    #expect(entry.original?.engine == "test-engine")
    #expect(entry.original?.cleanup == nil)
    #expect(entry.fieldContext == .field(before: "We arrived at noon."))
    #expect(entry.delivery == Delivery(text: " Delivered text", method: .pasted, detail: nil))
    #expect(entry.targetApp?.bundleID == "com.example.Editor")
    await desk.until("the pill is gone") { $0.store.pill.presentation == nil }
    #expect(desk.store.lastTranscript == "delivered text")
  }

  @Test func `a dictation lands where it was started, wherever the user went`() async {
    let desk = Desk()
    await desk.hold()
    await desk.until("the target is known") { $0.store.activationTarget != nil }
    desk.world.withValue {
      $0.frontmost = .browser
      $0.heard = .transcript("words")
    }
    desk.release()
    await desk.until("the entry is kept") { $0.entries.count == 1 }
    #expect(desk.world.fieldsRead == [.editor])
    #expect(desk.world.pasted.map(\.target) == [.editor])
  }

  /// Nothing to paste into: the words go to the clipboard and no paste is synthesized.
  @Test(arguments: [
    (ContextUnavailable.noFocusedElement, "noFocusedElement"),
    (.nonTextElement(role: "AXButton"), "nonTextElement role=AXButton"),
  ]) func `a dictation with no receiver is copied`(
    reason: ContextUnavailable,
    detail: String,
  ) async {
    let desk = Desk()
    desk.world.withValue { $0.field = .unavailable(reason) }
    await desk.dictate("copy me")
    await desk.until("the entry is kept") { $0.entries.count == 1 }
    #expect(desk.world.copied == ["copy me"])
    #expect(desk.pasted.isEmpty)
    #expect(desk
      .notice == .noReceiver(pasteShortcut: Hotkey.testPasteLastTranscript.compactDisplayName))
    #expect(desk.sounds.last == "drop-error")
    #expect(desk.entries.first?.delivery
      == Delivery(text: "copy me", method: .noReceiver, detail: detail))
  }

  @Test(arguments: [
    (DeliveryOutcome.copied(.accessibilityPermissionMissing),
     PillFeature.State.Presentation.Notice.copiedToClipboard as PillFeature.State.Presentation
       .Notice?,
     "drop-error", "accessibilityPermissionMissing" as String?),
    (.copied(.secureInput), .copiedToClipboard, "drop-error", "secureInput"),
    (.pasted(.skipped), nil, "drop-complete", "clipboardChanged"),
  ]) func `each way a delivery ends says so`(
    outcome: DeliveryOutcome, notice: PillFeature.State.Presentation.Notice?, sound: String,
    detail: String?,
  ) async {
    let desk = Desk()
    desk.world.withValue { $0.pasting = .success(outcome) }
    await desk.dictate("words")
    await desk.until("the entry is kept") { $0.entries.count == 1 }
    await desk.until("the pill says how it went") { $0.notice == notice && $0.sounds.last == sound }
    #expect(desk.entries.first?.delivery?.detail == detail)
  }

  @Test func `a delivery that fails keeps the words in History, undelivered`() async {
    let desk = Desk()
    desk.world.withValue { $0.pasting = .failure(.pasteboardWriteFailed) }
    await desk.dictate("recover me")
    await desk.until("the entry is kept") { $0.entries.count == 1 && $0.notice == .pasteFailed }
    #expect(desk.sounds.last == "drop-error")
    #expect(desk.entries.first?.original?.text == "recover me")
    #expect(desk.entries.first?.delivery == nil)
    #expect(desk.entries.first?.targetApp?.name == "Editor")
    #expect(desk.world.metrics.map(\.outcome) == [.deliveryFailed])
  }

  @Test func `a silent theme plays nothing`() async {
    let desk = Desk(settings: { $0.soundTheme = .silent })
    await desk.dictate("words")
    await desk.until("the entry is kept") { $0.entries.count == 1 }
    #expect(desk.sounds.isEmpty)
  }

  @Test func `the engine is given the dictionary, and boosts only if the profile does`() async {
    let added = Date(timeIntervalSince1970: 1)
    let dictionary = DictionaryContents(
      vocabulary: [VocabularyEntry(text: "TCA", addedAt: added)],
      corrections: [CorrectionEntry(
        misspelling: "mini whisper",
        text: "MiniWhisper",
        addedAt: added,
      )],
    )
    for profile in [ProfileID.custom, .everyday] {
      let desk = Desk(
        cleanup: .answers(.cleaned("words", stripped: [])),
        settings: { $0.profiles.active = profile }, dictionary: dictionary,
      )
      await desk.dictate("words")
      await desk.until("the entry is kept") { $0.entries.count == 1 }
      let given = desk.world.submitted.first
      #expect(given?.vocabulary == ["TCA"])
      #expect(given?.corrections.map(\.misspelling) == ["mini whisper"])
      #expect(given?.corrections.map(\.text) == ["MiniWhisper"])
      #expect(given?.boostsVocabulary == (profile == .custom))
      #expect(desk.world.requests.map(\.vocabulary) == [["TCA"]])
    }
  }

  // MARK: Gestures

  @Test func `a double tap latches one continuous recording, cued once`() async {
    let desk = Desk()
    desk.world.withValue { $0.heard = .transcript("continuous") }
    await desk.hold(at: .zero)
    desk.release(after: .milliseconds(100))
    desk.press(at: .milliseconds(200))
    desk.release(after: .milliseconds(100))
    await desk.until("the pill bounces") { $0.store.pill.bounceCount == 1 }
    await desk.clock.advance(by: .seconds(5))
    await desk.settle()
    #expect(desk.store.recording.phase == .recording)
    desk.press()
    await desk.until("the entry is kept") { $0.entries.count == 1 }
    #expect(desk.world.captures == 1)
    #expect(desk.world.stops == 1)
    #expect(desk.sounds == ["drop-activate", "drop-complete"])
    #expect(desk.world.metrics.first?.gesture?.mode == .latch)
  }

  @Test func `a lone tap records through its window, then vanishes without a word`() async {
    let desk = Desk()
    await desk.hold()
    desk.release(after: .milliseconds(100))
    await desk.clock.advance(by: .milliseconds(299))
    await desk.settle()
    #expect(desk.store.recording.phase == .recording)
    await desk.clock.advance(by: .milliseconds(1))
    await desk.until("the capture is dropped") { $0.store.recording.phase == .idle }
    await desk.until("the pill is gone") { $0.store.pill.presentation == nil }
    #expect(desk.world.cancels == 1)
    #expect(desk.world.stops == 0)
    #expect(desk.sounds == ["drop-activate"])
    #expect(desk.entries.isEmpty)
    #expect(!desk.store.dictationInFlight)
  }

  @Test func `Escape while recording keeps the words but delivers nothing`() async {
    let desk = Desk()
    desk.world.withValue { $0.heard = .transcript("recoverable words") }
    await desk.hold()
    desk.send(.escape)
    await desk.until("the entry is kept") { $0.entries.count == 1 }
    #expect(desk.pasted.isEmpty && desk.world.fieldsRead.isEmpty)
    #expect(desk.sounds == ["drop-activate", "drop-cancel"])
    #expect(desk.notice == .cancelledSavedToHistory)
    #expect(desk.entries.first?.original?.text == "recoverable words")
    #expect(desk.entries.first?.delivery == nil)
    #expect(desk.store.lastTranscript == "recoverable words")
    #expect(desk.world.metrics.map(\.outcome) == [.cancelled])
    // The cancel ends with the dictation it cancelled.
    desk.release()
    await desk.dictate("next words")
    await desk.until("the next one lands") { $0.pasted == ["next words"] }
  }

  /// A Return pressed while speaking ends the recording; one pressed after it, at the target,
  /// still submits.
  @Test(arguments: [true, false]) func `Return submits the dictation`(whileRecording: Bool) async {
    let armed = Locked<[Bool]>([])
    let owed = Locked<(@Sendable () -> Bool)?>(nil)
    let engine = Turnstile()
    let desk = Desk {
      $0.hotkeyListener.armSubmitKey = { isArmed in armed.withValue { $0.append(isArmed) } }
      $0.hotkeyListener.armSubmitForDictation = { owed.setValue($0) }
      $0.asrEngine.submit = { _, _, _ in
        await engine.wait()
        return .transcript("Ship it")
      }
    }
    await desk.hold()
    await desk.until("the target is known") { $0.store.activationTarget != nil }
    #expect(armed.value == [true])
    #expect(owed.value == nil)
    if !whileRecording {
      desk.release()
    }
    #expect((owed.value?() ?? false) == !whileRecording)
    desk.world.withValue { $0.frontmost = .browser }
    #expect(owed.value?() != true)
    desk.send(.submitKey)
    #expect(armed.value == [true, false])
    await desk.until("the pill promises to submit") { $0.store.pill.submits }
    engine.open()
    await desk.until("the entry is kept") { $0.entries.count == 1 }
    #expect(desk.world.pasted == [.init(text: "Ship it", target: .editor, submits: true)])
    #expect(owed.value == nil)
    #expect(desk.world.metrics.first?.gesture?.submit == true)
  }

  // MARK: Nothing worth delivering

  @Test func `silence says so; a recording too short says nothing`() async {
    for (outcome, notice, sounds, metric) in [
      (TranscriptionOutcome.noSpeech, PillFeature.State.Presentation.Notice.noSpeechDetected,
       ["drop-activate", "drop-cancel"], DictationMetrics.Outcome.noSpeech),
      (.engineEmpty, .noSpeechDetected, ["drop-activate", "drop-cancel"], .engineEmpty),
      (.tooShort, nil, ["drop-activate"], .tooShort),
    ] as [(TranscriptionOutcome, PillFeature.State.Presentation.Notice?, [String],
           DictationMetrics.Outcome)]
    {
      let desk = Desk()
      desk.world.withValue { $0.heard = outcome }
      await desk.hold()
      desk.release()
      await desk.until("the refusal is counted") { $0.world.metrics.count == 1 }
      await desk.until("\(outcome) shows \(String(describing: notice))") {
        $0.notice == notice && $0.sounds == sounds
          && ($0.store.pill.presentation == nil) == (notice == nil)
      }
      #expect(desk.pasted.isEmpty && desk.entries.isEmpty)
      #expect(desk.world.metrics.first?.outcome == metric)
      #expect(desk.world.metrics.first?.id == nil && desk.world.metrics.first?.text == nil)
    }
  }

  @Test(arguments: [TranscriptionOutcome.noSpeech, .tooShort])
  func `Escape over nothing heard is quiet`(_ outcome: TranscriptionOutcome) async {
    let desk = Desk()
    desk.world.withValue { $0.heard = outcome }
    await desk.hold()
    desk.send(.escape)
    await desk
      .until("it is over") { !$0.store.dictationInFlight && $0.store.pill.presentation == nil }
    #expect(desk.sounds == ["drop-activate", "drop-cancel"])
    #expect(desk.entries.isEmpty)
  }

  /// The audio is all there is to recover, so it is kept without a transcript, unless writing it
  /// fails too.
  @Test(arguments: [
    true,
    false
  ]) func `a failed transcription keeps its audio`(vaultWorks: Bool) async {
    let metadata = AudioMetadata(durationSeconds: 0.5, byteCount: 32044)
    let desk = Desk(settings: { $0.retention.audio = .forever }) {
      $0.asrEngine.submit = { _, _, _ in throw Refusal(message: "engine failed") }
      $0.historyClient.writeAudio = { _, _ in
        guard vaultWorks else {
          throw Refusal(message: "disk full")
        }
        return metadata
      }
    }
    await desk.hold()
    desk.release()
    await desk
      .until("it is over") { !$0.store.dictationInFlight && $0.notice == .transcriptionFailed }
    #expect(desk.sounds.last == "drop-error")
    #expect(desk.store.health.engineReadiness == .failed("engine failed"))
    #expect(desk.entries.map(\.audio) == (vaultWorks ? [metadata] : []))
    #expect(desk.entries.allSatisfy { $0.original == nil && $0.delivery == nil })
    #expect(desk.world.metrics.map(\.outcome) == [.transcriptionFailed])
  }

  @Test(arguments: [
    (AudioCaptureError.microphonePermission(.denied),
     PillFeature.State.Presentation.Notice.microphoneAccessOff),
    (.engineStoppedUnexpectedly, .recordingFailed),
  ]) func `a recording that cannot start says why`(
    error: AudioCaptureError, notice: PillFeature.State.Presentation.Notice,
  ) async {
    let desk = Desk { $0.audioCapture.start = { _ in throw error } }
    desk.press()
    await desk.until("the pill says why") { $0.notice == notice && $0.sounds.last == "drop-error" }
    #expect(!desk.store.dictationInFlight)
  }

  @Test(arguments: [
    (AppHealth.healthy(but: { $0.engineReadiness = .modelMissing }), "Speech model not installed"),
    (.healthy(but: { $0.engineReadiness = .downloading(0.42) }), "Downloading Parakeet v2 · 42%"),
    (.healthy(but: { $0.missingCleanupKey = .google }), "Needs a Google key"),
  ]) func `a press that cannot be served never opens the microphone`(
    health: AppHealth, reason: String,
  ) async {
    let desk = Desk(health: health)
    desk.press()
    await desk.until("the pill says why") {
      $0.notice == .speechModelUnavailable(reason) && $0.sounds == ["drop-error"]
    }
    #expect(desk.world.captures == 0)
    #expect(!desk.store.dictationInFlight)
  }

  // MARK: Overlap

  /// A press while the last dictation is still being heard means try again.
  @Test func `a new press replaces a dictation with no words yet`() async {
    let engine = Turnstile()
    let desk = Desk {
      $0.asrEngine.submit = { _, _, _ in
        await engine.wait()
        return .transcript("late arrival")
      }
    }
    await desk.hold()
    desk.release()
    await desk.until("the first is transcribing") { $0.store.pill.presentation == .transcribing }
    await desk.hold()
    engine.open()
    await desk.until("the first is counted as cancelled") {
      $0.world.metrics.map(\.outcome) == [.cancelled]
    }
    await desk.settle()
    #expect(desk.pasted.isEmpty && desk.entries.isEmpty)
    #expect(desk.store.recording.phase == .recording)
    #expect(desk.store.pill.presentation != nil)
  }

  @Test func `a dictation still being archived survives the next press`() async {
    let vault = Turnstile()
    let metadata = AudioMetadata(durationSeconds: 1, byteCount: 48)
    let desk = Desk(settings: { $0.retention.audio = .forever }) {
      $0.historyClient.writeAudio = { _, _ in
        await vault.wait()
        return metadata
      }
    }
    await desk.dictate("first")
    await desk.until("the first is pasted") { $0.pasted == ["first"] }
    await desk.until("the first is archiving") { $0.store.pendingDictation?.isFinishing == true }
    await desk.hold()
    vault.open()
    await desk.until("the first is kept") { $0.entries.count == 1 }
    #expect(desk.entries.first?.audio == metadata)
    #expect(desk.store.recording.phase == .recording)
    #expect(desk.store.backgroundDictations.isEmpty)
  }

  /// One target hears its dictations in the order they were spoken; another need not wait.
  @Test(arguments: [("%3", ["first", "second"]), ("%7", ["second", "first"])])
  func `dictations to one pane land in order`(second: String, order: [String]) async {
    let desk = Desk(cleanup: .thinks)
    desk.world.withValue { $0.frontmost = .pane("%3") }
    await desk.dictate("first")
    await desk.until("the first is polishing") { $0.world.thinking.count == 1 }
    desk.world.withValue { $0.frontmost = .pane(second) }
    await desk.dictate("second")
    await desk.until("both are polishing") { $0.world.thinking.count == 2 }

    desk.world.withValue { $0.thinking.reverse() }
    desk.endpointAnswers(.cleaned("second", stripped: []))
    await desk.settle()
    #expect(desk.pasted == (second == "%3" ? [] : ["second"]))
    desk.endpointAnswers(.cleaned("first", stripped: []))
    await desk.until("both are kept") { $0.entries.count == 2 }
    #expect(desk.pasted == order)
    #expect(desk.store.lastTranscript == "second")
    #expect(Set(desk.world.metrics.map { $0.gesture?.detached }) == [true, false])
    for entry in desk.entries {
      #expect(entry.delivery?.text == entry.original?.text)
    }
  }

  // MARK: Paste last

  @Test func `paste last prefers this session's words, then History's newest`() async {
    let history = Shared(value: HistoryLog(entries: [.entry(
      "dash dash help",
      cleaned: "Use --help.",
    )]))
    let desk = Desk(history: history)
    desk.world.withValue { $0.field = .available(.field(before: "Finished.")) }
    desk.store.send(.hotkeyListenerEvent(.action(.pasteLastTranscript)))
    await desk.until("History's newest is pasted") { $0.pasted == [" Use --help."] }
    await desk.until("the paste is heard") { $0.sounds == ["drop-complete"] }
    await desk.dictate("memory text")
    await desk.until("the entry is kept") { $0.entries.count == 2 }
    desk.store.send(.hotkeyListenerEvent(.action(.pasteLastTranscript)))
    await desk.until("this session's words are pasted") { $0.pasted.count == 3 }
    #expect(desk.pasted.last == " Memory text")
    await desk.settle()
    #expect(desk.entries.count == 2, "A recovery is not a dictation")
  }

  @Test func `paste last says when it has nothing, or nowhere to put it`() async throws {
    let paste = try Hotkey(keyCode: 15, modifiers: [.leftControl, .rightCommand])
    let desk = Desk(settings: { $0.bindings.set([paste], for: .pasteLastTranscript) })
    desk.store.send(.pasteLastTranscript)
    await desk.until("there is nothing") { $0.notice == .noTranscriptToPaste }
    await desk.dictate("withhold me")
    await desk.until("the entry is kept") { $0.entries.count == 1 }
    desk.world.withValue {
      $0.pasted = []
      $0.field = .unavailable(.noFocusedElement)
    }
    desk.store.send(.pasteLastTranscript)
    await desk.until("there is nowhere") {
      $0.notice == .noReceiver(pasteShortcut: paste.compactDisplayName)
        && $0.sounds.last == "drop-error"
    }
    #expect(desk.world.copied == ["withhold me"])
    #expect(desk.pasted.isEmpty)
  }

  @Test func `paste last waits out a dictation`() async {
    let desk = Desk(history: Shared(value: HistoryLog(entries: [.entry("old")])))
    await desk.hold()
    desk.store.send(.hotkeyListenerEvent(.action(.pasteLastTranscript)))
    await desk.settle()
    #expect(desk.pasted.isEmpty)
  }

  // MARK: The pill

  @Test func `the pill follows the microphone's level and names a chosen one`() async {
    for selection in [
      MicrophoneSelection.systemDefault,
      .device(uid: "test-mic", lastKnownName: "Test Microphone"),
    ] {
      let desk = Desk(settings: { $0.microphone = selection })
      await desk.hold()
      #expect(desk.store.pill.showsInputDeviceName == (selection != .systemDefault))
      desk.world.withValue {
        _ = $0.microphone?.yield(.level(AudioLevel(decibels: -12, normalizedPower: 0.8)))
      }
      await desk.until("the level shows") { $0.store.pill.accessibilityLevel == 80 }
    }
  }

  @Test func `a destination is named by its session, or by its window without the app twice`() {
    var browser = DeliveryTarget.browser
    browser.title = "Pull request #42 - Browser"
    var pane = DeliveryTarget.pane("%3")
    pane.title = "~/Develop"
    #expect(browser.destination == "Browser · Pull request #42")
    #expect(pane.destination == "Ghostty · agents")
  }
}

// MARK: - Turnstile

/// Holds an effect until the test opens it.
final class Turnstile: Sendable {
  // MARK: Lifecycle

  init() {
    (stream, continuation) = AsyncStream.makeStream(of: Void.self)
  }

  // MARK: Internal

  func wait() async {
    for await _ in stream {}
  }

  func open() {
    continuation.finish()
  }

  // MARK: Private

  private let stream: AsyncStream<Void>
  private let continuation: AsyncStream<Void>.Continuation
}

// MARK: - Refusal

struct Refusal: LocalizedError {
  let message: String

  var errorDescription: String? {
    message
  }
}
