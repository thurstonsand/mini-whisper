import AppSettings
import ASREngine
import AudioCapture
import ComposableArchitecture
import Foundation
@testable import MiniWhisper
import Testing

// MARK: - RecordingTests

/// The microphone, whose starts and stops take time: whatever order they land in, one capture is
/// live at most and what the user asked for last is what happens.
@MainActor struct RecordingTests {
  // MARK: Internal

  @Test func `launch warms up the chosen microphone`() async {
    let warmed = Locked<[MicrophoneSelection]>([])
    let studio = MicrophoneSelection.device(uid: "studio", lastKnownName: "Studio Microphone")
    let bench = bench(microphone: studio) {
      $0.audioCapture.prepare = { selection in warmed.withValue { $0.append(selection) } }
    }
    await bench.run(.task)
    #expect(warmed.value == [studio])
  }

  @Test func `a stop hands over the recording, live or not`() async {
    for isLive in [true, false] {
      let mic = Mic(isLive: isLive)
      let bench = bench { mic.connect(to: &$0) }
      bench.send(.startRecording)
      await bench.until("the capture has begun") {
        isLive ? $0.phase == .recording : $0.captureSessionID != nil
      }
      bench.send(.stopAndRetain)
      await bench.until("the microphone is let go") { $0.phase == .idle }
      await bench.expect(.delegate(.completed(mic.recording)))
      #expect(bench.state.captureSessionID == nil)
      #expect(bench.sent.contains(.delegate(.recordingStarted(inputDeviceName: "Test Microphone")))
        == isLive)
    }
  }

  @Test func `a cancel throws the recording away and blames nobody`() async {
    let mic = Mic()
    let bench = bench { mic.connect(to: &$0) }
    bench.state.$health.withLock { $0.micStatus = .granted }
    bench.send(.startRecording)
    await bench.until("the microphone is live") { $0.phase == .recording }
    bench.send(.cancelRecording)
    await bench.until("the microphone is let go") { $0.phase == .idle }
    #expect(mic.log.value == ["start 1", "cancel 1"])
    #expect(bench.outcomes == [.discarded])
    #expect(bench.state.health.micStatus == .granted)
  }

  /// The stop or the cancel arrives before the capture has an identity to stop.
  @Test(arguments: [true, false]) func `a cancel outranks a stop while the microphone opens`(
    cancels: Bool,
  ) async {
    let mic = Mic(isLive: false, isStuck: true)
    let bench = bench { mic.connect(to: &$0) }
    bench.send(.startRecording)
    if cancels {
      bench.send(.cancelRecording)
    }
    bench.send(.stopAndRetain)
    mic.unstick()
    await bench.until("the microphone is let go") { $0.phase == .idle }
    await bench.expect(.delegate(cancels ? .discarded : .completed(mic.recording)))
    #expect(bench.outcomes == [cancels ? .discarded : .completed(mic.recording)])
    #expect(mic.log.value == ["start 1", cancels ? "cancel 1" : "stop 1"])
  }

  @Test func `a second press keeps a capture that is still opening`() async {
    let mic = Mic(isStuck: true)
    let bench = bench { mic.connect(to: &$0) }
    bench.send(.startRecording, .stopAndRetain, .startRecording)
    mic.unstick()
    await bench.until("the microphone is live") { $0.phase == .recording }
    #expect(mic.log.value == ["start 1"])
  }

  @Test func `a second press while stopping records afresh`() async {
    let mic = Mic()
    let bench = bench { mic.connect(to: &$0) }
    bench.send(.startRecording)
    await bench.until("the microphone is live") { $0.phase == .recording }
    bench.send(.stopAndRetain, .startRecording)
    await bench.until("the second capture is live") {
      $0.captureGeneration == 2 && $0.phase == .recording
    }
    #expect(mic.log.first == "start 1")
    #expect(mic.log.last == "start 2")
    #expect(bench.outcomes.isEmpty)

    // Whatever the first capture still has to say, nobody is listening.
    let live = bench.state
    bench.send(
      .levelUpdated(1, AudioLevel(decibels: 0, normalizedPower: 1)),
      .captureStopped(1, mic.recording), .captureCancelled(1),
    )
    #expect(bench.state == live)
    #expect(bench.outcomes.isEmpty)
  }

  @Test func `a cancel while stopping drops the recording that arrives late`() async {
    let mic = Mic()
    let bench = bench { mic.connect(to: &$0) }
    bench.send(.startRecording)
    await bench.until("the microphone is live") { $0.phase == .recording }
    bench.send(.stopAndRetain, .cancelRecording)
    await bench.until("the microphone is let go") { $0.phase == .idle }
    bench.send(.captureStopped(1, mic.recording))
    #expect(bench.outcomes == [.discarded])
  }

  @Test func `a refused microphone is remembered as refused`() async {
    let bench = bench {
      $0.audioCapture.start = { _ in throw AudioCaptureError.microphonePermission(.denied) }
      $0.audioCapture.cancel = { _ in }
    }
    bench.state.$health.withLock { $0.micStatus = .granted }
    bench.send(.startRecording)
    await bench.until("the failure is over") { $0.phase == .idle }
    #expect(bench.state.health.micStatus == .denied)
    #expect(bench.state.captureError == .microphonePermission(.denied))
    #expect(bench.outcomes == [.failed(.microphonePermission(.denied))])
  }

  @Test func `a microphone that fails to stop is a failed recording`() async {
    let mic = Mic()
    let bench = bench {
      mic.connect(to: &$0)
      $0.audioCapture.stop = { _ in throw AudioCaptureError.engineConfigurationChanged }
    }
    bench.send(.startRecording)
    await bench.until("the microphone is live") { $0.phase == .recording }
    bench.send(.stopAndRetain)
    await bench.until("the failure is over") { $0.phase == .idle }
    #expect(bench.outcomes == [.failed(.engineConfigurationChanged)])
    #expect(mic.log.value == ["start 1", "cancel 1"])
  }

  @Test func `a start already discarded fails in silence`() async {
    let (stuck, unstick) = AsyncStream.makeStream(of: Void.self)
    let bench = bench {
      $0.audioCapture.start = { _ in
        for await _ in stuck {}
        throw AudioCaptureError.engineStartFailed("busy")
      }
      $0.audioCapture.cancel = { _ in }
    }
    bench.send(.startRecording, .cancelRecording)
    unstick.finish()
    await bench.until("the failure is over") { $0.phase == .idle }
    #expect(bench.outcomes == [.discarded])
  }

  // MARK: Private

  private func bench(
    microphone: MicrophoneSelection = .systemDefault,
    _ dependencies: @escaping (inout DependencyValues) -> Void,
  ) -> Bench<RecordingFeature> {
    var settings = MiniWhisperSettings.defaults
    settings.microphone = microphone
    return Bench(
      RecordingFeature(),
      .init(settings: Shared(value: settings), health: Shared(value: AppHealth())), dependencies,
    )
  }
}

// MARK: - Mic

/// A microphone that numbers its captures and writes down what is done to them.
private final class Mic: Sendable {
  // MARK: Lifecycle

  init(isLive: Bool = true, isStuck: Bool = false) {
    self.isLive = isLive
    if !isStuck {
      unstick()
    }
  }

  // MARK: Internal

  let log = Locked<[String]>([])
  let recording = CanonicalRecording(samples: [0.25])

  func unstick() {
    opened.finish()
  }

  func connect(to values: inout DependencyValues) {
    values.audioCapture.start = { [self] _ in
      for await _ in opening {}
      let id = UUID()
      let number = sessions.withValue {
        $0.append(id)
        return $0.count
      }
      log.withValue { $0.append("start \(number)") }
      let (events, continuation) = AsyncStream.makeStream(of: AudioCaptureEvent.self)
      if isLive {
        continuation.yield(.captureBecameLive)
      }
      return AudioCaptureSession(id: id, inputDeviceName: "Test Microphone", events: events)
    }
    values.audioCapture.stop = { [self] id in
      note("stop", id)
      return recording
    }
    values.audioCapture.cancel = { [self] id in note("cancel", id) }
  }

  // MARK: Private

  private let isLive: Bool
  private let sessions = Locked<[UUID]>([])
  private let (opening, opened) = AsyncStream.makeStream(of: Void.self)

  private func note(_ verb: String, _ id: UUID) {
    let number = sessions.value.firstIndex(of: id).map { $0 + 1 } ?? 0
    log.withValue { $0.append("\(verb) \(number)") }
  }
}

private extension Bench<RecordingFeature> {
  /// How each recording ended, as the app was told.
  var outcomes: [RecordingFeature.Action.Delegate] {
    sent.compactMap {
      guard case let .delegate(delegate) = $0 else {
        return nil
      }
      if case .recordingStarted = delegate {
        return nil
      }
      return delegate
    }
  }

  func expect(_ action: RecordingFeature.Action) async {
    await until("\(action) is reported") { _ in self.sent.contains(action) }
  }
}
