import AppKit
import ComposableArchitecture
import Foundation
@testable import MiniWhisper
import Testing

// MARK: - WindowTests.Profiles

extension WindowTests {
  /// The Profiles pane. The scenes' endpoint fails on cue: port 11435 does not answer, a key with
  /// "rejected" in it is refused, and `qwen3:32b` is no model it has.
  @MainActor struct Profiles {
    // MARK: Internal

    @Test func `a saved profile is read-only and shows its key only as evidence`() async {
      let window = await SceneWindow.settings(.settingsProfiles)
      await window.expect([
        "\(pane).enabled": "1", "\(pane).endpoint.value": "https://gateway.example/v1",
        "\(pane).apiKey.value": "sk-age••••••••••••", "\(pane).model.value": "gpt-oss-120b",
      ])
      #expect(window.find("\(pane).apiKey.edit")?.label == "Edit in Models… API key")
      for absent in ["endpoint.field", "save", "endpoint.reset"] {
        #expect(window.find("\(pane).\(absent)") == nil)
      }
    }

    @Test func `the keyboard walks every row and opens the time limit`() async {
      let window = await SceneWindow.settings(.settingsProfiles)
      await window.type("l")
      for row in ["profile", "engine", "boostsVocabulary", "enabled", "endpoint", "apiKey",
                  "model", "reasoning", "expandedContext", "timeout", "instructions"]
      {
        await window.expect(["\(pane).row.\(row).state": "Bar on"])
        await window.type("j")
      }
      await window.type("k")
      await window.expect(["\(pane).row.timeout.state": "Bar on"])
      #expect(await window.menu(openedBy: { await window.press(.return) }).contains("30 seconds"))
      await window.type("kkkkkk")
      await window.expect([
        "\(pane).row.enabled.state": "Bar on", "\(pane).enabled.ring": "Ring on",
      ])
    }

    @Test func `Return on Edit opens the editor on that field and Cancel drops the draft`() async {
      let window = await SceneWindow.settings(.settingsProfiles)
      await window.type("ljjjj")
      await window.press(.return)
      await window.expect(focusOn: "\(pane).endpoint.field")
      await window.expect(["\(pane).endpoint.field": "https://gateway.example/v1"])
      await window.expect(shown: "\(pane).model")

      await window.selectAll()
      await window.type("http://localhost:11435/v1")
      await window.click("\(pane).save")
      await window.expect(["\(pane).failure": "Couldn’t reach localhost:11435."])
      await window.expect("the failure sits under the address, over the model") {
        isStacked(["\(pane).endpoint.field", "\(pane).failure", "\(pane).model"], in: $0)
      }

      await window.click("\(pane).cancel")
      await window.expect(["\(pane).endpoint.value": "https://gateway.example/v1"])
      await window.expect(gone: "\(pane).failure")
    }

    @Test func `an unknown model is blamed under the model and a known one saves`() async {
      let window = await SceneWindow.settings(.settingsProfiles)
      await window.click("\(pane).model.edit")
      await window.choose("Custom…", from: "\(pane).model")
      await window.expect(shown: "\(pane).model.custom")
      await window.click("\(pane).model.custom")
      await window.selectAll()
      await window.type("qwen3:32b")
      await window.click("\(pane).save")
      await window.expect(["\(pane).failure": "gateway.example has no model ‘qwen3:32b’."])
      await window.expect(focusOn: "\(pane).model.custom")
      await window.selectAll()
      await window.type("gpt-oss-20b")
      await window.click("\(pane).save")
      await window.expect(["\(pane).model.value": "gpt-oss-20b"])
      #expect(window.find("\(pane).save") == nil)
    }

    @Test func `Edit in Models opens that service's key`() async {
      let window = await SceneWindow.settings(.settingsProfiles)
      await window.click("\(pane).apiKey.edit")
      await window.expect(focusOn: "miniwhisper.key-editor.field")
      await window.expect(["miniwhisper.settings.sidebar.models": "Models; Selected"])
      await window.click("miniwhisper.key-editor.cancel")
      await window.expect(gone: "miniwhisper.key-editor.field")
    }

    @Test func `choosing a profile makes it the one the pane describes`() async {
      let window = await SceneWindow.settings(.settingsProfiles)
      await window.choose("Everyday", from: "\(pane).picker")
      await window.expect(shown: "\(pane).advanced")
      for custom in ["endpoint.value", "enabled", "boosts-vocabulary"] {
        await window.expect(gone: "\(pane).\(custom)")
      }
      await window.type("ljj")
      await window.expect(["\(pane).row.advanced.state": "Bar on"])
      await window.press(.return)
      await window.expect([
        "\(pane).endpoint.value": "https://generativelanguage.googleapis.com/v1beta/openai",
        "\(pane).model.value": "gemini-helium",
      ])
      await leaveAndReturn(window)
      await window.expect(shown: "\(pane).advanced")
      await window.expect(["\(pane).apiKey.value": "AIzaSy••••••••••••"])
    }

    @Test func `Shift-Return breaks a line at the caret`() async {
      let window = await SceneWindow.settings(.settingsProfiles)
      await window.click("\(pane).instructions")
      await window.edit(#selector(NSResponder.moveToBeginningOfDocument))
      await window.type("Be brief.")
      await window.press(.return, .shift)
      await window.expect([
        "\(pane).instructions": "Be brief.\nKeep my terminology. Never expand contractions.",
      ])
    }

    @Test func `Custom is set up by its first save, keyless on this Mac`() async {
      let window = await SceneWindow.settings(.settingsProfilesUnconfigured)
      await window.expect(shown: "\(pane).set-up")
      #expect(window.find("\(pane).enabled") == nil)
      await window.click("\(pane).set-up")
      await window.expect(focusOn: "\(pane).endpoint.field")
      await window.type("http://localhost:11434/v1")
      await window.click("\(pane).model.custom")
      await window.expect(focusOn: "\(pane).model.custom")
      await window.type("gpt-oss:20b")
      await window.click("\(pane).save")
      await window.expect([
        "\(pane).enabled": "1", "\(pane).endpoint.value": "http://localhost:11434/v1",
        "\(pane).apiKey.value": "None",
      ])
    }

    @Test func `speech overrides save, show across visits, and reset one by one`() async {
      let window = await SceneWindow.settings(.settingsProfilesCustomScribe)
      let address = "https://gateway.example/el/v1/speech-to-text"
      await window.expect(["\(pane).engineKey.value": "sk_el_••••••••••••"])
      await window.click("\(pane).speech-advanced")
      await window.click("\(pane).engineEndpoint.edit")
      await window.expect(focusOn: "\(pane).engineEndpoint.field")
      await window.selectAll()
      await window.type(address)
      await window.click("\(pane).engineModel.field")
      await window.expect(focusOn: "\(pane).engineModel.field")
      await window.selectAll()
      await window.type("scribe_v1")
      await window.click("\(pane).save")
      await window.expect([
        "\(pane).engineEndpoint.value": address, "\(pane).engineModel.value": "scribe_v1",
      ])
      await window.click("\(pane).engineModel.reset")
      await window.expect([
        "\(pane).engineEndpoint.value": address, "\(pane).engineModel.value": "scribe_v2",
      ])
      await leaveAndReturn(window)
      await window.click("\(pane).engineEndpoint.reset")
      await window.expect(gone: "\(pane).engineEndpoint.reset")
      await window.expect(shown: "\(pane).engineEndpoint.value")
      await leaveAndReturn(window)
      await window.expect(shown: "\(pane).speech-advanced")
      await window.expect(gone: "\(pane).engineEndpoint.value")
    }

    @Test func `Cohere has no vocabulary to boost`() async {
      let window = await SceneWindow.settings(.settingsProfilesCustomScribe)
      await window.expect(shown: "\(pane).boosts-vocabulary")
      await window.choose("Cohere Transcribe 2", from: "\(pane).engine.picker")
      await window.expect(gone: "\(pane).boosts-vocabulary")
    }

    @Test func `an overridden field resets to its factory value`() async {
      let window = await SceneWindow.settings(.settingsProfilesOverridden)
      await window.expect(["\(pane).endpoint.value": "https://aig.thurstons.house/v1"])
      #expect(window.find("\(pane).advanced") == nil)
      #expect(window.find("\(pane).model.reset") == nil)
      // Reset follows Edit, so Edit never moves when it comes and goes.
      await window.expect("Reset is after Edit") { elements in
        guard let edit = elements.first(where: { $0.id == "\(pane).endpoint.edit" }),
              let reset = elements.first(where: { $0.id == "\(pane).endpoint.reset" })
        else {
          return false
        }
        return reset.frame.minX > edit.frame.maxX
      }
      await window.click("\(pane).endpoint.reset")
      await window.expect([
        "\(pane).endpoint.value": "https://generativelanguage.googleapis.com/v1beta/openai",
      ])
      await window.expect(gone: "\(pane).endpoint.reset")
    }

    @Test func `a refused key reads invalid on the picker and on its row`() async {
      let window = await SceneWindow.settings(.settingsProfilesRejected)
      await window.expect([
        "\(pane).picker": "Everyday; Cleanup key rejected",
        "\(pane).key-rejection": "Google rejected this key.",
      ])
    }

    @Test func `Offline downloads its missing cleanup model from its own row`() async {
      let window = await SceneWindow.settings(.settingsProfilesOffline)
      await window.expect(shown: "\(pane).s1-mini.download")
      await window.type("lj")
      await window.expect(["\(pane).row.localCleanup.state": "Bar on"])
      await window.press(.return)
      await window.expect(gone: "\(pane).s1-mini.download")
      await window.expect(["\(pane).picker": "Offline"])
    }

    @Test func `keeping a retired model moves the setup to Custom`() async {
      let window = await SceneWindow.settings(.settingsProfilesHydrogenRetired)
      await window.expect("the choice is explained") { elements in
        ["update Everyday to use it?", "replaces your current Custom profile"].allSatisfy { text in
          elements.contains { $0.value.contains(text) }
        }
      }
      await window.click(button: "Keep Hydrogen in Custom")
      await window.expect([
        "\(pane).picker": "Custom", "\(pane).model.value": "gemini-4-hydrogen",
        "\(pane).reasoning": "Low",
      ])
    }

    @Test func `accepting the replacement updates the profile in place`() async {
      let window = await SceneWindow.settings(.settingsProfilesAccurateHydrogenRetired)
      await window.expect("the choice names the profile") { elements in
        elements.contains { $0.value.contains("update Most accurate to use it?") }
      }
      await window.click(button: "Switch to Helium")
      await window.expect(["\(pane).picker": "Most accurate"])
      await window.click("\(pane).advanced")
      await window.expect([
        "\(pane).model.value": "gemini-helium", "\(pane).reasoning": "Off",
      ])
    }

    // MARK: Private

    private let pane = "miniwhisper.profiles"

    private func leaveAndReturn(_ window: SceneWindow) async {
      await window.open(pane: "history")
      await window.expect(shown: AccessibilityID.historyStorage)
      await window.open(pane: "profiles")
      await window.expect(shown: "\(pane).picker")
    }
  }
}

/// Whether these elements read top to bottom without overlapping.
func isStacked(_ ids: [String], in elements: [Element]) -> Bool {
  let frames = ids.compactMap { id in elements.first { $0.id == id }?.frame }
  return frames.count == ids.count
    && zip(frames, frames.dropFirst()).allSatisfy { $0.maxY <= $1.minY }
}
