import ComposableArchitecture
import History
@testable import MiniWhisper
import Testing

// MARK: - PillTests

/// What the pill shows and for how long.
@MainActor struct PillTests {
  // MARK: Internal

  typealias Notice = PillFeature.State.Presentation.Notice

  @Test func `the level moves only while the microphone is live, and is read out in tens`() {
    let pill = pill()
    pill.send(.recordingStarting(inputDeviceName: "Shure MV7"), .levelUpdated(1))
    #expect(pill.state.presentation == .recording(.init(
      inputDeviceName: "Shure MV7", level: 0, isLive: false,
    )))
    #expect(pill.state.accessibilityLevel == 0)
    pill.send(.recordingStarted(inputDeviceName: "Shure MV7"))
    for (level, spoken) in [(0.72, 70), (0.74, 70), (0.76, 80), (0.31, 30), (1.4, 100)] as [(
      Float,
      Int,
    )] {
      pill.send(.levelUpdated(level))
      #expect(pill.state.presentation == .recording(.init(
        inputDeviceName: "Shure MV7", level: level, isLive: true,
      )))
      #expect(pill.state.accessibilityLevel == spoken)
    }
  }

  @Test func `a latch bounces the pill once, waiting for it to appear`() {
    let pill = pill()
    pill.send(.latchEngaged)
    #expect(pill.state.bounceCount == 0)
    pill.send(.recordingStarted(inputDeviceName: "Mic"))
    #expect(pill.state.bounceCount == 1)
    pill.send(.recordingStarted(inputDeviceName: "Mic"))
    #expect(pill.state.bounceCount == 1)
    pill.send(.latchEngaged)
    #expect(pill.state.bounceCount == 2)
  }

  /// What the user already knows goes in a second; what they have to act on stays for three.
  @Test(arguments: [
    (Notice.noSpeechDetected, 1), (.cancelled, 1), (.cancelledSavedToHistory, 1),
    (.noTranscriptToPaste, 3), (.copiedToClipboard, 3), (.cleanupUnavailable, 3),
  ]) func `a notice stays long enough to read, then fades`(notice: Notice, seconds: Int) async {
    let pill = pill()
    pill.send(.notice(notice))
    await clock.advance(by: .milliseconds(seconds * 1000 - 1))
    #expect(pill.state.presentation == .notice(notice))
    #expect(!pill.state.isFadingOut)
    await clock.advance(by: .milliseconds(1))
    await pill.until("it fades") { $0.isFadingOut }
    await clock.advance(by: .milliseconds(180))
    await pill.until("it is gone") { $0.presentation == nil && !$0.isFadingOut }
  }

  @Test(arguments: [
    PillFeature.Action.recordingStarted(inputDeviceName: "Mic"), .transcribingStarted(target: nil),
    .polishingStarted(skipComponents: []), .notice(.cancelled), .dismiss,
  ]) func `whatever follows a fading notice is not fading`(next: PillFeature.Action) async {
    let pill = pill()
    pill.send(.notice(.cancelled))
    await clock.advance(by: .seconds(1))
    await pill.until("it fades") { $0.isFadingOut }
    pill.send(next)
    #expect(!pill.state.isFadingOut)
    let shown = pill.state.presentation
    await clock.advance(by: .milliseconds(180))
    #expect(pill.state.presentation == shown)
  }

  @Test func `a newer notice gets its own time, and a dismissed one leaves none behind`() async {
    let pill = pill()
    pill.send(.notice(.noSpeechDetected))
    await clock.advance(by: .milliseconds(500))
    pill.send(.notice(.copiedToClipboard))
    await clock.advance(by: .milliseconds(2900))
    #expect(pill.state.presentation == .notice(.copiedToClipboard))
    #expect(!pill.state.isFadingOut)
    pill.send(.cancel)
    #expect(pill.state.presentation == nil)
    pill.send(.transcribingStarted(target: nil))
    await clock.advance(by: .seconds(4))
    #expect(pill.state.presentation == .transcribing)
    #expect(!pill.state.isFadingOut)
  }

  /// An ordinary cleanup ends unannounced; only a wait worth naming comes with its way out, and
  /// only if there is a key to press.
  @Test func `the skip is offered after three seconds of polishing`() async {
    let pill = pill()
    pill.send(.polishingStarted(skipComponents: ["⌥"]))
    await clock.advance(by: .milliseconds(2999))
    #expect(!pill.offersSkip)
    await clock.advance(by: .milliseconds(1))
    await pill.until("the skip is offered") { _ in pill.offersSkip }

    pill.send(.polishingStarted(skipComponents: []))
    await clock.advance(by: .seconds(4))
    #expect(!pill.offersSkip)

    pill.send(.polishingStarted(skipComponents: ["⌥"]), .dismiss)
    await clock.advance(by: .seconds(4))
    #expect(pill.state.presentation == nil)
  }

  @Test func `the destination is named only while the user is away from it`() async {
    let isThere = Locked(true)
    var target = DeliveryTarget.browser
    target.title = "Pull request #42"
    let pill = pill { $0.deliveryTarget.isCurrent = { _ in isThere.value } }
    pill.send(.transcribingStarted(target: target))
    await clock.advance(by: .seconds(1))
    #expect(pill.state.destination == nil)
    isThere.setValue(false)
    await clock.advance(by: .milliseconds(500))
    await pill.until("it is named") { $0.destination == "Browser · Pull request #42" }
    // It follows the dictation into cleanup, and goes when the user comes back.
    pill.send(.polishingStarted(skipComponents: []))
    #expect(pill.state.destination != nil)
    isThere.setValue(true)
    await clock.advance(by: .milliseconds(500))
    await pill.until("it is dropped") { $0.destination == nil }
    pill.send(.destinationUpdated("Browser"), .submitQueued, .notice(.copiedToClipboard))
    #expect(pill.state.destination == nil)
    #expect(!pill.state.submits)
    pill.send(.destinationUpdated("Browser"))
    #expect(pill.state.destination == nil)
  }

  // MARK: Private

  private let clock = TestClock()

  private func pill(
    _ dependencies: @escaping (inout DependencyValues) -> Void = { _ in },
  ) -> Bench<PillFeature> {
    Bench(PillFeature(), .init()) { [clock] in
      $0.continuousClock = clock
      dependencies(&$0)
    }
  }
}

private extension Bench<PillFeature> {
  var offersSkip: Bool {
    guard case let .polishing(polishing) = state.presentation else {
      return false
    }
    return polishing.isSkipRevealed
  }
}
