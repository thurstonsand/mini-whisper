import AppSettings
import ASREngine
import ComposableArchitecture
import FieldContext
import Foundation
import History
import Metrics
@testable import MiniWhisper
import Sharing
import Testing

// MARK: - ArchiveTests

/// What History keeps of a dictation, and the maintenance that ages it out.
@MainActor struct ArchiveTests {
  // MARK: Internal

  @Test func `a kept dictation and its audio survive on disk`() async throws {
    let folder = try TemporaryFolder()
    let vault = AudioVault(directoryURL: folder.url.appending(path: "audio"))
    let file = folder.url.appending(path: "history.json")
    let desk = Desk(settings: { $0.retention.audio = .forever }, history: onDisk(file)) {
      $0.historyClient.writeAudio = { try vault.write($0, id: $1) }
      $0.historyClient.deleteAudio = { try vault.delete($0) }
    }
    await desk.dictate("persist me")
    await desk.until("the entry is kept") { $0.entries.count == 1 }
    await desk.until("the file is written") { _ in saved(file)?.entries.count == 1 }
    let entry = try #require(saved(file)?.entries.first)
    #expect(entry == desk.entries.first)
    #expect(entry.original?.text == "persist me")
    #expect(entry.audio != nil && FileManager.default
      .fileExists(atPath: vault.url(id: entry.id).path))
  }

  @Test func `a history that cannot be read is never written over`() async throws {
    let folder = try TemporaryFolder()
    let file = folder.url.appending(path: "history.json")
    let corrupt = Data("not history".utf8)
    try corrupt.write(to: file)
    let deleted = Locked<[UUID]>([])
    let desk = Desk(settings: { $0.retention.audio = .forever }, history: onDisk(file)) {
      $0.historyClient.writeAudio = { _, _ in AudioMetadata(durationSeconds: 1, byteCount: 1) }
      $0.historyClient.deleteAudio = { ids in deleted.withValue { $0 += ids } }
    }
    await desk.dictate("spoken anyway")
    await desk.until("its orphaned audio is deleted") { _ in deleted.value.count == 1 }
    #expect(desk.pasted == ["spoken anyway"])
    #expect(desk.entries.isEmpty)
    #expect(try Data(contentsOf: file) == corrupt)
  }

  @Test(arguments: [
    (RetentionPolicy(transcripts: .never, audio: .forever), 0),
    (RetentionPolicy(transcripts: .forever, audio: .never), 1),
  ]) func `nothing the user declined touches the disk`(policy: RetentionPolicy, kept: Int) async {
    let desk = Desk(settings: { $0.retention = policy }) {
      $0.historyClient.writeAudio = { _, _ in
        Issue.record("Audio was written that nobody asked to keep")
        return AudioMetadata(durationSeconds: 1, byteCount: 1)
      }
    }
    await desk.dictate("words")
    await desk.until("the dictation is counted") { $0.world.metrics.count == 1 }
    await desk.until("it is over") { !$0.store.dictationInFlight }
    #expect(desk.entries.count == kept)
    #expect(desk.entries.allSatisfy { $0.audio == nil })
    #expect(desk.store.lastTranscript == "words")
  }

  @Test func `maintenance reconciles, then ages out what retention no longer keeps`() async {
    let audio = AudioMetadata(durationSeconds: 1, byteCount: 64044)
    let old = HistoryEntry.entry("old", at: 86400, audio: audio)
    let new = HistoryEntry.entry("new", at: 2.5 * 86400, audio: audio)
    let vanished = HistoryEntry.entry("vanished", at: 2.6 * 86400, audio: audio)
    let deleted = Locked<[UUID]>([])
    let desk = Desk(
      settings: { $0.retention = RetentionPolicy(transcripts: .forever, audio: .oneDay) },
      history: Shared(value: HistoryLog(entries: [vanished, new, old])),
    ) {
      $0.historyClient.reconcile = { log in
        var log = log
        log.entries[0].audio = nil
        return log
      }
      $0.historyClient.deleteAudio = { ids in deleted.withValue { $0 += ids } }
    }
    desk.world.withValue { $0.time = Date(timeIntervalSince1970: 3 * 86400) }
    desk.store.send(.historyMaintenanceRequested)
    await desk.until("maintenance is over") {
      $0.store.historyMaintenance == .idle && $0.entries.map(\.audio) == [nil, audio, nil]
    }
    #expect(deleted.value == [old.id])
    #expect(desk.entries.map(\.original?.text) == ["vanished", "new", "old"])
  }

  /// Maintenance rewrites the whole log, so it waits for every dictation still owed an entry.
  @Test func `maintenance waits for the dictation in flight`() async {
    let reconciled = Locked(0)
    let desk = Desk {
      $0.historyClient.reconcile = { log in
        reconciled.withValue { $0 += 1 }
        return log
      }
    }
    await desk.hold()
    desk.store.send(.historyMaintenanceRequested)
    await desk.settle()
    #expect(reconciled.value == 0)
    desk.world.withValue { $0.heard = .transcript("kept") }
    desk.release()
    await desk.until("maintenance ran after the entry") {
      reconciled.value == 1 && $0.store.historyMaintenance == .idle
    }
    #expect(desk.entries.map(\.original?.text) == ["kept"])
  }

  /// Two strings reach a metrics line from outside the app's own vocabulary: the role a target
  /// app reports for a non-text element, and a custom speech endpoint's host.
  @Test func `a metrics line leaks neither a role nor a host`() async throws {
    let desk = Desk(settings: {
      $0.profiles.custom.engine = .scribe
      $0.profiles.custom.speech = .init(
        endpoint: URL(string: "https://asr.corp.invalid/v1")!, model: "scribe_v2",
      )
    }, health: .healthy(but: {
      $0.engine = .scribe
      $0.engineReadiness = .ready
    })) { $0.asrEngine.identity = { _ in "asr.corp.invalid/scribe_v2" } }
    desk.world.withValue { $0.field = .unavailable(.nonTextElement(role: "AXzqxjROLE")) }
    await desk.dictate("zqxjSENTINEL")
    await desk.until("the entry is kept") { $0.entries.count == 1 }
    #expect(desk.entries.first?.delivery?.detail?.contains("AXzqxjROLE") == true)
    let metrics = try #require(desk.world.metrics.first)
    #expect(metrics.engine == "scribe_v2" && metrics.engineHost == "asr.corp.invalid")
    #expect(metrics.delivery?.detail == "nonTextElement")
    let line = try MetricsLog.line(metrics)
    #expect(!String(decoding: line, as: UTF8.self).contains("zqxj"))
    let anonymized = try MetricsLog.export(line, detail: .anonymized, transcripts: [:])
    #expect(!String(decoding: anonymized, as: UTF8.self).contains("asr.corp.invalid"))
  }

  @Test func `a metrics line times every stage from the release`() async throws {
    let engine = Turnstile()
    let desk = Desk {
      $0.asrEngine.submit = { _, _, _ in
        await engine.wait()
        return .transcript("words")
      }
    }
    await desk.hold()
    desk.release()
    await desk.until("the recording is over") { $0.store.pendingDictation != nil }
    desk.world.withValue { $0.time += 2 }
    engine.open()
    await desk.until("the dictation is counted") { $0.world.metrics.count == 1 }
    let line = try #require(desk.world.metrics.first)
    #expect(line.ms.stop == 0 && line.ms.transcribe == 2000 && line.ms.total == 2000)
    #expect(line.gesture?.mode == .hold && line.gesture?.detached == false)
  }

  // MARK: Private

  private func onDisk(_ file: URL) -> Shared<HistoryLog> {
    withDependencies { $0.defaultFileStorage = .fileSystem } operation: {
      Shared(wrappedValue: HistoryLog(), .fileStorage(file))
    }
  }

  private func saved(_ file: URL) -> HistoryLog? {
    (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(HistoryLog.self, from: $0) }
  }
}

// MARK: - TemporaryFolder

/// A folder that goes when the test does.
final class TemporaryFolder {
  // MARK: Lifecycle

  init() throws {
    url = FileManager.default
      .temporaryDirectory
      .appending(path: "MiniWhisperTests-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
  }

  deinit {
    try? FileManager.default.removeItem(at: url)
  }

  // MARK: Internal

  let url: URL
}
