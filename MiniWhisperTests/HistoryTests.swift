import AppSettings
import ASREngine
import AudioCapture
import ComposableArchitecture
import FieldContext
import Foundation
import History
import Metrics
@testable import MiniWhisper
import SpeechDictionary
import Testing
import TranscriptCleanup

/// The History pane: finding, copying, deleting, and hearing again what was dictated.
@MainActor struct HistoryTests {
  // MARK: Internal

  // MARK: Finding and copying

  @Test func `search matches the text shown, and restarts a cursor it hides`() {
    let cleaned = HistoryEntry.entry("dash dash help", cleaned: "Use --help.")
    let other = HistoryEntry.entry("Review the MODEL")
    let pane = pane([cleaned, other])
    pane.send(.cursorHovered(other.id), .searchChanged("--HELP"))
    #expect(pane.state.filteredEntries == [cleaned])
    #expect(pane.state.log.entries.count == 2)
    pane.send(.cursorMoved(.next))
    #expect(pane.state.cursor == cleaned.id)
    pane.send(.searchChanged("model"))
    #expect(pane.state.filteredEntries == [other])
    pane.send(.searchChanged("dash"))
    #expect(pane.state.filteredEntries.isEmpty)
  }

  @Test func `a copy takes the row shown, confirms itself, and leaves the cursor to move on`(
  ) async {
    let copied = Locked<[String]>([])
    let clock = TestClock()
    let cleaned = HistoryEntry.entry("dash dash help", cleaned: "Use --help.")
    let plain = HistoryEntry.entry("A plain one")
    let pane = pane([cleaned, plain]) {
      $0.continuousClock = clock
      $0.delivery.copy = { text in copied.withValue { $0.append(text) } }
    }
    pane.send(.copyRequested)
    #expect(pane.state.copiedEntryID == cleaned.id)
    pane.send(.cursorMoved(.next))
    #expect(pane.state.cursor == plain.id)
    #expect(pane.state.copiedEntryID == cleaned.id)
    await clock.advance(by: .milliseconds(1199))
    #expect(pane.state.copiedEntryID == cleaned.id)
    await clock.advance(by: .milliseconds(1))
    await pane.until("the confirmation clears") { $0.copiedEntryID == nil }

    // With the key held, a cleaned row gives up its transcript; a plain one has nothing beneath.
    pane.send(.revealChanged(true), .rowTapped(cleaned.id))
    #expect(pane.state.cursor == cleaned.id)
    pane.send(.rowTapped(plain.id), .revealChanged(false), .rowTapped(cleaned.id))
    await pane.until("every copy lands") { _ in copied.count == 4 }
    #expect(copied.first == "Use --help.")
    #expect(copied.value.sorted()
      == ["A plain one", "Use --help.", "Use --help.", "dash dash help"])
  }

  // MARK: Deleting and playing

  @Test func `deleting takes the audio too and leaves the cursor beside the gap`() async {
    let deleted = Locked<[UUID]>([])
    let entries = ["one", "two", "three"].map { HistoryEntry.entry($0) }
    let pane = pane(entries) {
      $0.historyClient.deleteAudio = { ids in deleted.withValue { $0 += ids } }
    }
    pane.send(.cursorHovered(entries[1].id))
    await pane.run(.deleteTapped(entries[1].id))
    #expect(pane.state.log.entries == [entries[0], entries[2]])
    #expect(pane.state.cursor == entries[2].id)
    await pane.run(.deleteTapped(entries[2].id))
    #expect(pane.state.cursor == entries[0].id)
    await pane.run(.deleteTapped(entries[0].id))
    #expect(pane.state.log.entries.isEmpty)
    #expect(pane.state.cursor == nil)
    #expect(deleted.value == [entries[1].id, entries[2].id, entries[0].id])
  }

  @Test func `a clip plays to its end, and a newer one is not ended by the older`() async {
    let entries = ["one", "two"].map { HistoryEntry.entry($0, audio: clip) }
    let outcomes = Locked<[UUID: PlaybackCompletion]>([entries[1].id: .interrupted])
    let pane = pane(entries) {
      $0.historyPlayback.play = {
        await Task.yield()
        return outcomes.value[$0] ?? .finished
      }
    }
    pane.send(.playTapped(entries[0].id))
    #expect(pane.state.playingEntryID == entries[0].id)
    await pane.until("it ends") { $0.playingEntryID == nil }
    await pane.run(.playTapped(entries[1].id))
    pane.send(.playbackEnded(entries[0].id))
    #expect(pane.state.playingEntryID == entries[1].id)
  }

  @Test func `deleting what is playing stops it`() async {
    let stops = Locked(0)
    let entries = ["one", "two"].map { HistoryEntry.entry($0, audio: clip) }
    let pane = pane(entries) {
      $0.historyClient.deleteAudio = { _ in }
      $0.historyPlayback.play = { _ in .interrupted }
      $0.historyPlayback.stop = { stops.withValue { $0 += 1 } }
    }
    await pane.run(.playTapped(entries[0].id))
    await pane.run(.deleteTapped(entries[1].id))
    #expect(stops.value == 0)
    #expect(pane.state.playingEntryID == entries[0].id)
    await pane.run(.deleteTapped(entries[0].id))
    #expect(stops.value == 1)
    #expect(pane.state.playingEntryID == nil)
  }

  // MARK: Hearing it again

  /// A screenshot that only ever became text is not shown to the cleanup the second time either.
  @Test(arguments: [true, false]) func `a re-run shows cleanup the screenshot it was shown before`(
    wasShown: Bool,
  ) async {
    let shown = Locked<[Data?]>([])
    var entry = HistoryEntry.entry("Original text", audio: clip)
    entry.screenshot = ScreenshotMetadata(byteCount: 3, shownToCleanup: wasShown)
    let pane = pane([entry], cleans: true) {
      $0.date.now = entry.createdAt
      $0.historyClient.loadAudio = { _ in CanonicalRecording(samples: [0]) }
      $0.historyClient.loadScreenshot = { _ in Data("jpg".utf8) }
      $0.asrEngine.identity = { _ in "second-engine" }
      $0.asrEngine.submit = { _, _, _ in .transcript("second opinion") }
      $0.keychain.read = { _ in "sk-test" }
      $0.cleanup.clean = { request, _, _ in
        shown.withValue { $0.append(request.screenshot) }
        return .cleaned("Second opinion.", stripped: [])
      }
    }
    await pane.run(.retranscribeTapped(entry.id))
    #expect(shown.value == [wasShown ? Data("jpg".utf8) : nil])
  }

  /// A re-run is a dictation without the delivery: the same engine and cleanup, conditioned by
  /// what the entry kept and by the pane as it stands today.
  @Test(arguments: [true, false]) func `a re-run adds a second opinion and keeps the original`(
    cleans: Bool,
  ) async throws {
    let context = FocusedTextContext.field(before: "$ ")
    let date = Date(timeIntervalSince1970: 1_700_000_100)
    let requests = Locked<[CleanupRequest]>([])
    var entry = HistoryEntry.entry("Original text")
    entry = HistoryEntry(
      id: entry.id, createdAt: entry.createdAt, targetApp: DeliveryTarget.browser.app,
      original: entry.original, fieldContext: context, delivery: nil,
      audio: clip,
    )
    let pane = pane([entry], cleans: cleans) {
      $0.date.now = date
      $0.historyClient.loadAudio = { _ in CanonicalRecording(samples: [0]) }
      $0.asrEngine.identity = { _ in "second-engine" }
      $0.asrEngine.submit = { _, _, dictionary in
        #expect(dictionary.vocabulary == ["TCA"])
        return .transcript("um second opinion")
      }
      $0.keychain.read = { _ in "sk-test" }
      $0.cleanup.clean = { request, configuration, key in
        #expect(configuration.model == "gpt-oss-120b")
        #expect(key == "sk-test")
        requests.withValue { $0.append(request) }
        return .cleaned("Second opinion.", stripped: [])
      }
    }
    pane.state.$dictionary.withLock {
      $0.vocabulary = [VocabularyEntry(text: "TCA", addedAt: date)]
    }
    pane.send(.retranscribeTapped(entry.id))
    #expect(pane.state.retranscribingEntryIDs == [entry.id])
    await pane.until("the re-run lands") { $0.retranscribingEntryIDs.isEmpty }
    let rerun = pane.state.log.entries[0]
    #expect(rerun.original == entry.original)
    #expect(rerun.currentTranscription?.engine == "second-engine")
    #expect(rerun.currentTranscription?.transcribedAt == date)
    #expect(rerun.displayText == (cleans ? "Second opinion." : "um second opinion"))
    #expect(rerun.revealedText == (cleans ? "um second opinion" : nil))
    #expect(requests.count == (cleans ? 1 : 0))
    if cleans {
      let request = try #require(requests.first)
      #expect(request.transcript == "um second opinion")
      #expect(request.focusedTextContext == context)
      #expect(request.vocabulary == ["TCA"])
      #expect(request.targetBundleID == "com.example.Browser")
    }
  }

  /// History never kept the failed one, so only the success may be joined to its text on export.
  @Test func `a failed re-run claims no place in the metrics`() async throws {
    struct EngineDown: Error {}
    let lines = Locked<[DictationMetrics]>([])
    let isDown = Locked(true)
    let entry = HistoryEntry.entry("Original text", audio: clip)
    let pane = pane([entry]) {
      $0.date.now = entry.createdAt
      $0.historyClient.loadAudio = { _ in CanonicalRecording(samples: [0]) }
      $0.asrEngine.identity = { _ in "second-engine" }
      $0.asrEngine.submit = { _, _, _ in
        if isDown.value {
          throw EngineDown()
        }
        return .transcript("Second opinion")
      }
      $0.metrics.record = { line in lines.withValue { $0.append(line) } }
    }
    await pane.run(.retranscribeTapped(entry.id))
    #expect(pane.state.retranscribingEntryIDs.isEmpty)
    #expect(pane.state.log.entries == [entry])
    isDown.setValue(false)
    await pane.run(.retranscribeTapped(entry.id))
    #expect(lines.value.map(\.outcome) == [.transcriptionFailed, .transcribed])
    #expect(lines.value.map(\.pass) == [nil, 1])

    let data = try lines.value.reduce(into: Data()) { try $0.append(MetricsLog.line($1)) }
    let export = try MetricsLog.export(
      data, detail: .withTranscripts, transcripts: pane.state.log.metricsTranscripts,
    )
    let texts = try export.split(separator: 0x0A).map {
      let line = try #require(JSONSerialization.jsonObject(with: $0) as? [String: Any])
      return (line["debug_text"] as? [String: Any])?["raw"] as? String
    }
    #expect(texts == [nil, "Second opinion"])
  }

  // MARK: Keeping

  @Test func `keeping longer applies at once; keeping less asks first`() {
    let pane = pane([])
    pane.state.$retention.withLock { $0 = .defaults }
    pane.send(.retentionProposed(.audio, .oneDay))
    #expect(pane.state.pendingRetentionReduction == .init(field: .audio, value: .oneDay))
    #expect(pane.state.retention == .defaults)
    #expect(!pane.sent.contains(.delegate(.retentionChanged)))
    pane.send(.retentionReductionConfirmed)
    #expect(pane.state.pendingRetentionReduction == nil)
    #expect(pane.state.retention.audio == .oneDay)
    pane.send(.retentionProposed(.audio, .ninetyDays))
    #expect(pane.state.retention.audio == .ninetyDays)
    #expect(pane.sent.count { $0 == .delegate(.retentionChanged) } == 2)
  }

  @Test func `a kept-longer limit is swept for and saved beside the other settings`() async throws {
    let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID()).json")
    defer { try? FileManager.default.removeItem(at: url) }
    var stored = MiniWhisperSettings.defaults
    stored.soundTheme = .silent
    try SettingsCoding.encode(stored).write(to: url)
    let file = withDependencies { $0.defaultFileStorage = .fileSystem } operation: {
      Shared(
        wrappedValue: MiniWhisperSettings.defaults,
        .fileStorage(url, decode: SettingsCoding.decode, encode: SettingsCoding.encode),
      )
    }
    let sweeps = Locked(0)
    let desk = Desk(stored: file) {
      $0.defaultFileStorage = .fileSystem
      $0.historyClient.reconcile = { log in
        sweeps.withValue { $0 += 1 }
        return log
      }
    }
    desk.store.send(.settingsWindow(.history(.retentionProposed(.audio, .ninetyDays))))
    await desk.until("the archive is swept") { _ in sweeps.value == 1 }
    try await file.save()
    stored.retention.audio = .ninetyDays
    #expect(try SettingsCoding.decode(Data(contentsOf: url)) == stored)
  }

  // MARK: Private

  private let clip = AudioMetadata(durationSeconds: 4, byteCount: 100)

  private func pane(
    _ entries: [HistoryEntry], cleans: Bool = false,
    _ dependencies: @escaping (inout DependencyValues) -> Void = { _ in },
  ) -> Bench<HistoryFeature> {
    var settings = MiniWhisperSettings.active(.custom)
    settings.profiles.custom = CustomProfileSettings(
      cleanupEnabled: cleans, endpoint: URL(string: "https://gateway.example/v1")!,
      model: "gpt-oss-120b", boostsVocabulary: false,
    )
    return Bench(
      HistoryFeature(),
      .init(
        log: Shared(value: HistoryLog(entries: entries)), retention: Shared(value: .defaults),
        dictionary: Shared(value: .empty), settings: Shared(value: settings),
      ), dependencies,
    )
  }
}
