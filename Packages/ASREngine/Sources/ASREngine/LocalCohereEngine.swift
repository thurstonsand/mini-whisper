import CTranscribe
import Foundation
import ModelLibrary
import OSLog

private let cohereLogger = Logger(subsystem: "com.thurstonsand.MiniWhisper", category: "engine")

// MARK: - LocalCohereError

public enum LocalCohereError: Error, Equatable, LocalizedError, Sendable {
  case loadFailed(String)
  case sessionFailed(String)
  case transcriptionFailed(String)

  // MARK: Public

  public var errorDescription: String? {
    switch self {
    case let .loadFailed(detail):
      "Cohere Transcribe 2 could not be loaded: \(detail)"
    case let .sessionFailed(detail):
      "Cohere Transcribe 2 could not start a session: \(detail)"
    case let .transcriptionFailed(detail):
      "Cohere Transcribe 2 failed to transcribe: \(detail)"
    }
  }
}

// MARK: - LocalCohereEngine

/// Cohere Transcribe 2.0 (2B) Q4_K_M GGUF via transcribe.cpp on Metal, behind the same speech
/// gate as Parakeet and Scribe. Serialized in an actor to satisfy transcribe.cpp's single
/// in-flight compute contract per loaded model.
public actor LocalCohereEngine {
  // MARK: Lifecycle

  public init(
    library: ModelLibrary,
    gateConfiguration: GateConfiguration = .calibrated,
  ) {
    self.library = library
    modelURL = library.directory(.cohereTranscribe2)
      .appending(path: "cohere-transcribe-2.0-Q4_K_M.gguf")
    gate = SpeechGate(library: library, configuration: gateConfiguration)
  }

  isolated deinit {
    freeHandles()
  }

  // MARK: Public

  public nonisolated static let identity =
    "\(PinnedRepository.cohereTranscribe2.repository)@\(PinnedRepository.cohereTranscribe2.revision)"
  public nonisolated static let assets: [ModelAsset] = [.gate, .cohere]

  public nonisolated func prepareInstalled() -> AsyncStream<EngineReadiness> {
    AsyncStream { continuation in
      let task = Task { await self.prepareInstalled(continuation: continuation) }
      continuation.onTermination = { _ in task.cancel() }
    }
  }

  public nonisolated func installAndPrepare() -> AsyncStream<EngineReadiness> {
    AsyncStream { continuation in
      let task = Task { await self.installAndPrepare(continuation: continuation) }
      continuation.onTermination = { _ in task.cancel() }
    }
  }

  /// Releases the session and model handles so the GGUF file can be deleted.
  public func unload() {
    guard !readiness.isSetupInProgress else {
      return
    }
    gate.unload()
    freeHandles()
    readiness = .modelMissing
  }

  public func submit(
    _ samples: [Float], sampleRate: Double, dictionary: TranscriptionDictionary,
  ) async throws -> TranscriptionOutcome {
    if let refusal = try await gate.refusal(of: samples, sampleRate: sampleRate) {
      return refusal
    }
    return try decode(samples, dictionary: dictionary)
  }

  public func transcribeIgnoringGate(
    _ samples: [Float], sampleRate: Double, dictionary: TranscriptionDictionary,
  ) throws -> TranscriptionOutcome {
    precondition(sampleRate > 0)
    return try decode(samples, dictionary: dictionary)
  }

  // MARK: Private

  private static let logging: Void = {
    transcribe_log_set({ level, message, _ in
      guard level == TRANSCRIBE_LOG_LEVEL_ERROR || level == TRANSCRIBE_LOG_LEVEL_WARN,
            let message
      else {
        return
      }
      let text = String(cString: message).trimmingCharacters(in: .whitespacesAndNewlines)
      guard !text.isEmpty else {
        return
      }
      if level == TRANSCRIBE_LOG_LEVEL_ERROR {
        cohereLogger.error("transcribe.cpp: \(text, privacy: .public)")
      } else {
        cohereLogger.notice("transcribe.cpp: \(text, privacy: .public)")
      }
    }, nil)
  }()

  private let library: ModelLibrary
  private let modelURL: URL
  private let gate: SpeechGate
  private var readiness: EngineReadiness = .modelMissing
  private var model: OpaquePointer?
  private var session: OpaquePointer?

  private static func statusString(_ status: transcribe_status) -> String {
    String(cString: transcribe_status_string(Int32(status.rawValue)))
  }

  private func freeHandles() {
    if let session {
      transcribe_session_free(session)
    }
    if let model {
      transcribe_model_free(model)
    }
    session = nil
    model = nil
  }

  private func prepareInstalled(continuation: AsyncStream<EngineReadiness>.Continuation) async {
    defer { continuation.finish() }
    if readiness == .ready {
      continuation.yield(.ready)
      return
    }
    if readiness.isSetupInProgress {
      continuation.yield(readiness)
      return
    }
    do {
      for asset in Self.assets {
        _ = try library.validate(asset)
      }
      try await loadAndPrewarm { continuation.yield($0) }
    } catch ModelLibraryError.missing {
      updateReadiness(.modelMissing) { continuation.yield($0) }
    } catch {
      updateReadiness(.failed(error.localizedDescription)) { continuation.yield($0) }
    }
  }

  private func installAndPrepare(continuation: AsyncStream<EngineReadiness>.Continuation) async {
    defer { continuation.finish() }
    guard !readiness.isSetupInProgress else {
      continuation.yield(.failed(ASREngineError.setupInProgress.localizedDescription))
      return
    }
    do {
      updateReadiness(.downloading(0)) { continuation.yield($0) }
      let missing = Self.assets.filter { (try? library.validate($0)) == nil }
      try await library.install(missing.isEmpty ? Self.assets : missing) { fraction in
        continuation.yield(.downloading(fraction))
      }
      try await loadAndPrewarm { continuation.yield($0) }
    } catch {
      updateReadiness(.failed(error.localizedDescription)) { continuation.yield($0) }
    }
  }

  private func loadAndPrewarm(
    progress: @escaping @Sendable (EngineReadiness) -> Void,
  ) async throws {
    Self.logging
    updateReadiness(.prewarming, progress: progress)
    freeHandles()

    var loadParams = transcribe_model_load_params()
    transcribe_model_load_params_init(&loadParams)
    loadParams.backend = TRANSCRIBE_BACKEND_AUTO
    var modelPtr: OpaquePointer?
    let loadStatus = transcribe_model_load_file(modelURL.path, &loadParams, &modelPtr)
    guard loadStatus == TRANSCRIBE_OK, let modelPtr else {
      throw LocalCohereError.loadFailed(Self.statusString(loadStatus))
    }

    var sessionParams = transcribe_session_params()
    transcribe_session_params_init(&sessionParams)
    var sessionPtr: OpaquePointer?
    let sessionStatus = transcribe_session_init(modelPtr, &sessionParams, &sessionPtr)
    guard sessionStatus == TRANSCRIBE_OK, let sessionPtr else {
      transcribe_model_free(modelPtr)
      throw LocalCohereError.sessionFailed(Self.statusString(sessionStatus))
    }

    let backend = String(cString: transcribe_model_backend(modelPtr))
    cohereLogger.notice(
      "Cohere Transcribe 2 loaded from \(self.modelURL.lastPathComponent, privacy: .public) on \(backend, privacy: .public)",
    )

    try await gate.load()

    // Prewarm the Metal graph with 1 second of silence so the first dictation stays fast.
    model = modelPtr
    session = sessionPtr
    _ = try? runTranscription(Array(repeating: 0, count: 16000), on: sessionPtr)
    updateReadiness(.ready, progress: progress)
  }

  private func decode(
    _ samples: [Float], dictionary: TranscriptionDictionary,
  ) throws -> TranscriptionOutcome {
    guard readiness == .ready, let session else {
      throw ASREngineError.notReady
    }
    let started = ContinuousClock.now
    let text = try runTranscription(samples, on: session)
    cohereLogger.notice(
      "Cohere transcribed \(samples.count) samples in \((ContinuousClock.now - started).formatted(.units(allowed: [.milliseconds])), privacy: .public)",
    )
    return TranscriptionOutcomeFinisher.finish(transcript: text, dictionary: dictionary)
  }

  private func runTranscription(
    _ samples: [Float], on session: OpaquePointer,
  ) throws -> String {
    var params = transcribe_run_params()
    transcribe_run_params_init(&params)
    params.task = TRANSCRIBE_TASK_TRANSCRIBE
    params.timestamps = TRANSCRIBE_TIMESTAMPS_NONE
    params.transcript_style = TRANSCRIBE_TRANSCRIPT_STYLE_VERBATIM
    let status: transcribe_status = "en".withCString { language in
      params.language = language
      return samples.withUnsafeBufferPointer { buffer in
        transcribe_run(session, buffer.baseAddress, Int32(buffer.count), &params)
      }
    }
    switch status {
    case TRANSCRIBE_OK:
      return String(cString: transcribe_full_text(session))
    case TRANSCRIBE_ERR_OUTPUT_TRUNCATED,
         TRANSCRIBE_ERR_OUTPUT_REPETITION:
      cohereLogger.notice(
        "Cohere stopped early (\(Self.statusString(status), privacy: .public)); keeping partial transcript",
      )
      return String(cString: transcribe_full_text(session))
    default:
      throw LocalCohereError.transcriptionFailed(Self.statusString(status))
    }
  }

  private func updateReadiness(
    _ readiness: EngineReadiness, progress: @escaping @Sendable (EngineReadiness) -> Void,
  ) {
    self.readiness = readiness
    progress(readiness)
  }
}
