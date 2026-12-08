@testable import ASREngine
import Foundation
import ModelLibrary
import Testing

// MARK: - LocalCohereEngineTests

struct LocalCohereEngineTests {
  @Test func `without installed models Cohere reads missing`() async {
    let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    let engine = LocalCohereEngine(library: ModelLibrary(root: root))
    var updates: [EngineReadiness] = []
    for await readiness in engine.prepareInstalled() {
      updates.append(readiness)
    }
    #expect(updates == [.modelMissing])
  }

  /// Opt-in real-asset test proving LocalCohereEngine loads the pinned Q4_K_M GGUF on Metal and
  /// transcribes a real dictation WAV. Set MINIWHISPER_REAL_ASSET_ROOT (with silero-vad +
  /// cohere-transcribe-2) and MINIWHISPER_REAL_AUDIO to run.
  @Test(.enabled(if: RealAssetFixture.cohereIsAvailable))
  func `installed Cohere Q4_K_M transcribes a real corpus WAV`() async throws {
    let fixture = try #require(RealAssetFixture.resolve())
    let library = ModelLibrary(root: fixture.modelRoot)
    let engine = LocalCohereEngine(library: library)
    var states: [EngineReadiness] = []
    for await readiness in engine.prepareInstalled() {
      states.append(readiness)
    }
    #expect(states == [.prewarming, .ready])

    let samples = try pcm16Samples(from: fixture.audio)
    let started = ContinuousClock.now
    let outcome = try await engine.submit(
      samples, sampleRate: 16000, dictionary: .empty,
    )
    let elapsed = ContinuousClock.now - started
    guard case let .transcript(text) = outcome else {
      Issue.record("Cohere produced no transcript: \(outcome)")
      return
    }
    print("COHERE \(elapsed): \(text)")
    #expect(!text.isEmpty)

    await engine.unload()
  }
}

private extension RealAssetFixture {
  static var cohereIsAvailable: Bool {
    guard let fixture = resolve() else {
      return false
    }
    return (try? ModelLibrary(root: fixture.modelRoot).validate(.cohere)) != nil
  }
}
