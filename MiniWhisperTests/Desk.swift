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

// MARK: - Desk

/// Someone dictating: the whole app store with every edge of it faked. Tests press keys, speak,
/// and let the endpoint answer, then look at what reached the world: what was pasted where, what
/// was played, what History kept, what the pill says. None of them names an action, so none of
/// them breaks when the actions in between are rearranged.
@MainActor final class Desk {
  // MARK: Lifecycle

  init(
    cleanup: Cleanup = .off, settings adjust: (inout MiniWhisperSettings) -> Void = { _ in },
    stored: Shared<MiniWhisperSettings>? = nil,
    history: Shared<HistoryLog> = Shared(value: HistoryLog()),
    dictionary: DictionaryContents = .empty, health: AppHealth = .healthy,
    _ override: @escaping (inout DependencyValues) -> Void = { _ in },
  ) {
    var settings = MiniWhisperSettings.defaults
    settings.retention.audio = .never
    settings.profiles.active = .custom
    settings.profiles.custom = CustomProfileSettings(
      cleanupEnabled: cleanup != .off, endpoint: URL(string: "https://gateway.example/v1")!,
      model: "gpt-oss-120b", boostsVocabulary: true,
    )
    adjust(&settings)
    var state = AppFeature.State(
      history: history, settings: stored ?? Shared(value: settings),
      dictionary: Shared(value: dictionary),
      health: Shared(value: health),
    )
    state.onboardingCompleted = true
    let world = world
    let clock = clock
    store = Store(initialState: state) { AppFeature() } withDependencies: {
      world.connect(to: &$0)
      $0.continuousClock = clock
      override(&$0)
    }
    world.withValue { $0.cleanup = cleanup }
  }

  // MARK: Internal

  enum Cleanup: Equatable {
    case off
    /// The endpoint says this at once.
    case answers(CleanupOutcome)
    /// The endpoint is thinking until the test calls `endpointAnswers`.
    case thinks
  }

  let store: StoreOf<AppFeature>
  let clock = TestClock()
  let world = Locked(World())

  var pasted: [String] {
    world.pasted.map(\.text)
  }

  var sounds: [String] {
    world.sounds
  }

  var entries: [HistoryEntry] {
    store.history.entries
  }

  var notice: PillFeature.State.Presentation.Notice? {
    guard case let .notice(notice) = store.pill.presentation else {
      return nil
    }
    return notice
  }

  // MARK: Hands

  /// Holds the key for a second and says `words`, where the engine will hear them.
  func dictate(_ words: String) async {
    world.withValue { $0.heard = .transcript(words) }
    await hold()
    release()
  }

  /// Presses and waits for the microphone to be live.
  func hold(at time: Duration? = nil) async {
    press(at: time)
    await until("the microphone is live") { $0.store.recording.phase == .recording }
  }

  func press(at time: Duration? = nil) {
    now = time ?? now + .seconds(10)
    send(.activation(at: now))
  }

  func release(after duration: Duration = .seconds(1)) {
    now += duration
    send(.release(at: now))
  }

  /// A press too short to be a hold, and the silence that makes it a lone one.
  func tap() async {
    press()
    release(after: .milliseconds(80))
    await clock.advance(by: .milliseconds(300))
  }

  func send(_ input: GestureInput) {
    store.send(.hotkeyListenerEvent(.gestureInput(input)))
  }

  /// Answers the oldest cleanup request still waiting.
  func endpointAnswers(_ outcome: CleanupOutcome) {
    world.withValue { $0.thinking.removeFirst() }.resume(returning: outcome)
  }

  // MARK: Eyes

  /// Waits for a claim to hold. Every test shares the main actor, so the deadline counts turns of
  /// it, not seconds: whatever holds up the claim holds up the count.
  func until(
    _ claim: String, sourceLocation: SourceLocation = #_sourceLocation, _ holds: (Desk) -> Bool,
  ) async {
    for _ in 0 ..< 2000 {
      if holds(self) {
        return
      }
      try? await Task.sleep(for: .milliseconds(1))
    }
    Issue.record(
      """
      Never: \(claim)
      pill \(String(describing: store.pill.presentation)) phase \(store.recording.phase)
      world \(world.value)
      """, sourceLocation: sourceLocation,
    )
  }

  /// Lets everything that is going to happen, happen, before a claim that something did not.
  func settle() async {
    for _ in 0 ..< 10 {
      await Task.yield()
      try? await Task.sleep(for: .microseconds(300))
    }
  }

  // MARK: Private

  private var now = Duration.zero
}

// MARK: - World

/// What the app can touch, and what it has touched.
struct World {
  struct Paste: Equatable {
    var text: String
    var target: DeliveryTarget
    var submits: Bool
  }

  // What the user and the machine are doing.
  var cleanup = Desk.Cleanup.off
  var heard = TranscriptionOutcome.transcript("")
  var frontmost = DeliveryTarget.editor
  var field = ContextCapture.unavailable(.noTextRange(role: "AXTextArea"))
  var pasting: Result<DeliveryOutcome, DeliveryError> = .success(.pasted(.restored))
  var time = Date(timeIntervalSince1970: 1000)

  // What the app has done about it.
  var pasted: [Paste] = []
  var copied: [String] = []
  var sounds: [String] = []
  var fieldsRead: [DeliveryTarget] = []
  var requests: [CleanupRequest] = []
  var thinking: [CheckedContinuation<CleanupOutcome, Never>] = []
  var metrics: [DictationMetrics] = []
  var captures = 0
  var stops = 0
  var cancels = 0
  var submitted: [TranscriptionDictionary] = []
  var microphone: AsyncStream<AudioCaptureEvent>.Continuation?
}

extension Locked<World> {
  func connect(to values: inout DependencyValues) {
    let world = self
    let recording = CanonicalRecording(samples: [Float](repeating: 0.25, count: 16))
    values.date = DateGenerator { world.time }
    values.uuid = .incrementing
    values.keychain.read = { _ in "sk-test" }
    values.modelLibrary.isInstalled = { _ in true }
    values.audioCapture.currentInputDeviceName = { _ in "Test Microphone" }
    values.audioCapture.start = { _ in
      let (events, continuation) = AsyncStream.makeStream(of: AudioCaptureEvent.self)
      continuation.yield(.captureBecameLive)
      world.withValue {
        $0.captures += 1
        $0.microphone = continuation
      }
      return AudioCaptureSession(id: UUID(), inputDeviceName: "Test Microphone", events: events)
    }
    values.audioCapture.stop = { _ in
      world.withValue { $0.stops += 1 }
      return recording
    }
    values.audioCapture.cancel = { _ in world.withValue { $0.cancels += 1 } }
    values.asrEngine.identity = { _ in "test-engine" }
    values.asrEngine.prepareForActivation = { _ in AsyncStream { $0.finish() } }
    values.asrEngine.submit = { _, _, dictionary in
      world.withValue {
        $0.submitted.append(dictionary)
        return $0.heard
      }
    }
    values.contextCapture.prewarmFrontmostApp = {}
    values.contextCapture.capture = { target in
      world.withValue {
        $0.fieldsRead.append(target)
        return $0.field
      }
    }
    values.deliveryTarget.capture = { world.frontmost }
    values.deliveryTarget.isCurrent = { world.frontmost == $0 }
    values.delivery.copy = { text in world.withValue { $0.copied.append(text) } }
    values.delivery.deliver = { text, target, submits in
      try world.withValue {
        $0.pasted.append(World.Paste(text: text, target: target, submits: submits))
        return $0.pasting
      }
      .get()
    }
    values.sounds.play = { name in world.withValue { $0.sounds.append(name) } }
    values.metrics.record = { record in world.withValue { $0.metrics.append(record) } }
    values.cleanup.clean = { request, _, _ in
      world.withValue { $0.requests.append(request) }
      switch world.cleanup {
      case .off:
        Issue.record("Cleanup is off, but the endpoint was asked")
        return .cancelled
      case let .answers(outcome):
        return outcome
      case .thinks:
        return await withCheckedContinuation { waiting in
          world.withValue { $0.thinking.append(waiting) }
        }
      }
    }
  }
}

// MARK: - Fixtures

extension HotkeyBindingsSettings {
  mutating func set(_ hotkeys: [Hotkey], for command: HotkeyCommand) {
    self = HotkeyBindingsSettings(
      activate: command == .activate ? hotkeys : self.hotkeys(for: .activate),
      pasteLastTranscript: command == .pasteLastTranscript
        ? hotkeys : self.hotkeys(for: .pasteLastTranscript),
    )
  }
}

extension Hotkey {
  static let testRightOption = try! Hotkey(modifiers: [.rightOption])
  static let testPasteLastTranscript = try! Hotkey(
    keyCode: 9, modifiers: [.leftOption, .leftCommand],
  )
}

extension DeliveryTarget {
  static let editor = DeliveryTarget(
    app: TargetApp(bundleID: "com.example.Editor", name: "Editor"), processID: 1,
    window: nil, element: nil, pane: nil,
  )
  static let browser = DeliveryTarget(
    app: TargetApp(bundleID: "com.example.Browser", name: "Browser"), processID: 2,
    window: nil, element: nil, pane: nil,
  )

  static func pane(_ id: String) -> DeliveryTarget {
    DeliveryTarget(
      app: TargetApp(bundleID: "com.mitchellh.ghostty", name: "Ghostty"), processID: 512,
      window: nil, element: nil,
      pane: TmuxPane(
        executable: "/opt/homebrew/bin/tmux", socket: "/private/tmp/tmux-501/swb", paneID: id,
        panePID: 900, session: "agents", command: "pi",
      ),
    )
  }
}

extension FocusedTextContext {
  static func field(before: String) -> FocusedTextContext {
    FocusedTextContext(
      role: "AXTextArea", before: before, selected: "", after: "",
      selectedRange: before.utf16.count ..< before.utf16.count, beforeWasTruncated: false,
      selectionWasTruncated: false, afterWasTruncated: false,
    )
  }
}

extension AppHealth {
  static let healthy = AppHealth(
    hotkeyTap: .active, micStatus: .granted, accessibilityGranted: true, engineReadiness: .ready,
  )

  static func healthy(but break: (inout AppHealth) -> Void) -> AppHealth {
    var health = healthy
    `break`(&health)
    return health
  }
}

extension HistoryEntry {
  static func entry(
    _ text: String, cleaned: String? = nil, at seconds: TimeInterval = 1,
    audio: AudioMetadata? = nil,
  ) -> HistoryEntry {
    let date = Date(timeIntervalSince1970: seconds)
    return HistoryEntry(
      id: UUID(), createdAt: date, targetApp: nil,
      original: History.Transcription(
        text: text, engine: "test-engine", transcribedAt: date,
        cleanup: cleaned.map {
          CleanupRecord(
            disposition: .cleaned($0), model: "m", endpoint: URL(string: "https://e.example")!,
            durationSeconds: 1,
          )
        },
      ),
      delivery: nil, audio: audio,
    )
  }
}
