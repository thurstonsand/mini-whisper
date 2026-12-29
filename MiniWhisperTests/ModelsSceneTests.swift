import AppKit
import ComposableArchitecture
import Foundation
@testable import MiniWhisper
import Testing

extension WindowTests {
  /// The Models pane: what each profile runs on, what each model weighs, and the service keys.
  @MainActor struct Models {
    // MARK: Internal

    @Test func `the active profile is lit and every model says what it weighs`() async {
      let window = await SceneWindow.settings(.settingsModels)
      await window.expect([
        card("everyday"): "Active", card("offline"): "", "\(pane).asset.parakeet.state": "567.2 MB",
      ])
      await window.expect(text: "Active")
      // Only losing what the active profile runs on promises a question.
      #expect(window.find("\(pane).asset.parakeet.delete")?.label == "Delete…")
      #expect(window.find("\(pane).asset.s1-mini.delete")?.label == "Delete")
    }

    @Test func `a narrow pane lists each model with the profiles that run on it`() async {
      let window = await SceneWindow.settings(.settingsModels)
      window.window.setContentSize(NSSize(width: 680, height: 900))
      let expected = [
        "parakeet": ["Everyday · Active", "Offline", "Fastest cleanup", "Custom"],
        "cohere": ["Most accurate"], "s1-mini": ["Offline"],
        "service.google": ["Everyday · Active", "Most accurate"],
        "service.cerebras": ["Fastest cleanup"],
      ]
      let names = Set(expected.values.joined())
      await window.expect("each model names its profiles") { elements in
        expected.allSatisfy { component, profiles in
          let row = elements.first { $0.id == "\(pane).component.\(component)" }
          return profiles == elements
            .filter { names.contains($0.value) || names.contains($0.label) }
            .filter { row?.frame.contains($0.frame) == true }
            .map { names.contains($0.label) ? $0.label : $0.value }
        }
      }
    }

    @Test func `pointing previews a profile until the pointer leaves the pane`() async {
      let window = await SceneWindow.settings(.settingsModels)
      await window.hover(AccessibilityID.settingsSidebar)
      await window.hover(card("offline"))
      await window.expect([card("offline"): "Preview", card("everyday"): "Active"])
      await window.hover("\(pane).asset.s1-mini.delete")
      await window.expect([card("offline"): "Preview"])
      await window.hover("miniwhisper.settings.sidebar.history")
      await window.expect([card("offline"): ""])
    }

    @Test func `a keyboard preview survives the models below it until Escape`() async {
      let window = await SceneWindow.settings(.settingsModels)
      await window.hover(AccessibilityID.settingsSidebar)
      await window.hover(card("offline"))
      await window.type("jjjj")
      await window.expect([card("custom"): "Preview"])
      await window.press(.escape)
      await window.expect([card("custom"): "", card("everyday"): "Active"])
    }

    @Test func `deleting what the active profile runs on asks first`() async {
      let window = await SceneWindow.settings(.settingsModels)
      await window.hover(AccessibilityID.settingsSidebar)
      await window.hover(card("offline"))
      await window.expect([card("offline"): "Preview"])
      await window.click("\(pane).asset.parakeet.delete")
      await window.expect(text: "Everyday can’t transcribe until it’s downloaded again.")
      await window.hover(card("custom"), at: CGPoint(x: 0.1, y: 0.5))
      await window.hover("miniwhisper.settings.sidebar.history")
      await window.expect([card("offline"): "Preview", card("custom"): ""])
      await window.click(button: "Cancel")
      await window.expect("the question is gone") { _ in window.window.attachedSheet == nil }
      await window.expect(["\(pane).asset.parakeet.state": "567.2 MB"])
    }

    @Test func `deleting Offline's cleanup warns of raw delivery`() async {
      let window = await SceneWindow.settings(.settingsProfilesFactory)
      await window.choose("Offline", from: "miniwhisper.profiles.picker")
      await window.open(pane: "models")
      await window.click("\(pane).asset.s1-mini.delete")
      await window.expect(
        text: "\(Channel.name) will deliver transcripts without cleanup.",
      )
      await window.click(button: "Cancel")
      await window.expect("the question is gone") { _ in window.window.attachedSheet == nil }
    }

    @Test func `downloads and failures say so`() async {
      let window = await SceneWindow.settings(.settingsModelsStates)
      await window.expect([
        "\(pane).asset.parakeet.state": "42%", "\(pane).asset.s1-mini.state": "Failed",
      ])
      #expect(window.find("\(pane).asset.s1-mini.download")?.label == "Retry")
    }

    @Test func `a service key is verified, saved masked, and removed`() async {
      let window = await SceneWindow.settings(.settingsModelsKeyMissing)
      let service = "\(pane).service.elevenlabs"
      await window.click("\(service).key")
      await window.expect(focusOn: "\(editor).field")
      await window.type("sk_rejected_key")
      await window.click("\(editor).save")
      await window.expect(["\(editor).failure": "Invalid key."])

      await window.click("\(editor).field")
      await window.selectAll()
      await window.type("sk_speech_scene")
      await window.click("\(editor).save")
      await window.expect(gone: "\(editor).field")
      await window.expect(["\(service).value": "sk_spe••••••••••••"])

      await window.click("\(service).key")
      await window.click("\(editor).remove")
      await window.expect(gone: "\(editor).remove")
      await window.expect(gone: "\(service).value")
    }

    // MARK: Private

    private let pane = "miniwhisper.models"
    private let editor = "miniwhisper.key-editor"

    private func card(_ profile: String) -> String {
      "\(pane).card.\(profile)"
    }
  }
}
