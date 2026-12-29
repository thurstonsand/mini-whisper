import AppKit
import ComposableArchitecture
import Foundation
@testable import MiniWhisper
import Testing

extension WindowTests {
  /// The pill: what each phase of a dictation says, and that it stays inside its own capsule.
  @MainActor struct Pill {
    // MARK: Internal

    @Test func `recording reports its microphone and level, naming only a chosen one`(
    ) async throws {
      let window = await SceneWindow.pill(.pillRecording)
      await window.expect(manifest: """
      StaticText pill.audio-level | Input level | 70%
      StaticText pill.capture-status | Capture status | Live
      StaticText pill.input-device | Input device | Test Microphone
      StaticText pill.phase | Dictation phase | Recording
      """)
      #expect(try #require(window.find("\(pill).input-device")).frame.width <= 1)
      window.store.pillStore.send(.levelUpdated(0.23))
      await window.expect(["\(pill).audio-level": "20%"])

      let chosen = await SceneWindow.pill(.pillRecordingSelectedInput)
      await chosen.expect(["\(pill).input-device": "Studio Microphone"])
      #expect(try #require(chosen.find("\(pill).input-device")).frame.width > 50)
    }

    @Test(arguments: [
      (AgentDriveabilityScene.pillNoSpeech, "No speech detected", "No speech detected"),
      (.pillCopied, "Copied", "Copied — ⌘V to paste"),
      (.pillNowhereToPaste, "Nowhere to paste", "Copied — ⌘V to paste"),
      (.pillModelUnavailable, "Downloading Parakeet v2 · 42%",
       "Dictation not available\nDownloading Parakeet v2 · 42%"),
    ]) func `a notice says one thing`(
      scene: AgentDriveabilityScene, phase: String, notice: String,
    ) async {
      let window = await SceneWindow.pill(scene)
      await window.expect(["\(pill).phase": phase, "\(pill).notice": notice])
      #expect(window.values.count == 2)
    }

    @Test func `transcribing says only that`() async {
      let window = await SceneWindow.pill(.pillTranscribing)
      await window.expect(manifest: """
      StaticText pill.phase | Dictation phase | Transcribing
      """)
    }

    @Test(arguments: [
      AgentDriveabilityScene.pillPolishingSkip, .pillPolishingLongShortcut,
    ]) func `a slow cleanup offers its skip above the destination`(
      scene: AgentDriveabilityScene,
    ) async {
      let window = await SceneWindow.pill(scene)
      await window.expect("skip beside the phase, above the destination") { elements in
        func frame(_ name: String) -> CGRect? {
          elements.first { $0.id == "\(pill).\(name)" }?.frame
        }
        guard let phase = frame("phase"), let skip = frame("skip-affordance"),
              let destination = frame("destination")
        else {
          return false
        }
        return abs(phase.midY - skip.midY) < 2 && phase.maxX <= skip.minX
          && skip.maxY < destination.minY
      }
    }

    @Test func `a submitting dictation makes Return the skip`() async {
      let window = await SceneWindow.pill(.pillPolishingSkip)
      await window.expect([
        "\(pill).phase": "Cleaning up", "\(pill).skip-affordance": "Return to submit now",
      ])
      await window.expect("the return mark sits beside the destination") { elements in
        guard let mark = elements.first(where: { $0.id == "\(pill).submits" }),
              let destination = elements.first(where: { $0.id == "\(pill).destination" })
        else {
          return false
        }
        return abs(mark.frame.midY - destination.frame.midY) < 2
      }
    }

    /// The panel is only as wide as what it says, so a long shortcut has to widen it.
    @Test func `the capsule grows to hold a long shortcut`() async throws {
      let short = await SceneWindow.pill(.pillPolishingSkip)
      let long = await SceneWindow.pill(.pillPolishingLongShortcut)
      #expect(try #require(long.pillWidth) > #require(short.pillWidth))
    }

    // MARK: Private

    private let pill = "miniwhisper.pill"
  }
}
