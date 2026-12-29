import AppKit
import AppSettings
import ASREngine
import ComposableArchitecture
import HotkeyListener
@testable import MiniWhisper
import Testing

extension WindowTests {
  /// Onboarding's pages: what each says, where Tab goes, and what Return does there.
  @MainActor struct Onboarding {
    // MARK: Internal

    @Test func `welcome offers every profile and sizes its download`() async {
      let window = await SceneWindow.onboarding(.onboardingWelcome)
      await window.expect(manifest: """
      Button onboarding.download-model | Download & Continue |
      Group onboarding.welcome | Welcome to \(Channel.name) |
      StaticText onboarding.welcome.model-info | Model download information | 568.3 MB downloads while you finish setup.
      StaticText onboarding.welcome.title | Application name | \(Channel.name)
      Button profiles.card.accurate | Most accurate | Not selected
      Button profiles.card.cerebras | Fastest cleanup | Not selected
      Button profiles.card.custom | Custom | Not selected
      Button profiles.card.everyday | Everyday · Recommended | Selected
      Button profiles.card.offline | Offline | Not selected
      """)
      await window.click("miniwhisper.profiles.card.offline")
      await window.expect(["miniwhisper.profiles.card.offline": "Selected"])
      await window.press(.down)
      await window.expect([
        "miniwhisper.profiles.card.accurate": "Selected",
        "\(page).welcome.model-info": "1.41 GB downloads while you finish setup.",
      ])
      await window.press(.return)
      await window.expect(shown: "\(page).keys.google")
      #expect(window.find("\(page).keys.elevenlabs") == nil)
    }

    @Test(arguments: [
      (AgentDriveabilityScene.onboardingPermissionsMicrophone, "Required", "microphone"),
      (.onboardingPermissionsAccessibility, "Granted", "accessibility"),
    ]) func `permissions asks for one grant at a time`(
      scene: AgentDriveabilityScene, microphone: String, asking: String,
    ) async {
      let window = await SceneWindow.onboarding(scene)
      await window.expect(manifest: rail(
        "Current", "Available", "Available; Downloading Parakeet TDT v2 42%", "Available",
      ) + """
      StaticText onboarding.permission.accessibility | Accessibility | Watches for your shortcut and pastes where you're typing
      StaticText onboarding.permission.accessibility.status | Accessibility status | Required
      StaticText onboarding.permission.microphone | Microphone | Records your voice while you dictate
      StaticText onboarding.permission.microphone.status | Microphone status | \(microphone)
      StaticText onboarding.permission.screen-recording | Screen Recording | Lets cleanup read the current window to pick up context for spelling
      Button onboarding.permission.screen-recording.action | Grant Screen Recording |
      StaticText onboarding.permission.screen-recording.status | Screen Recording status | Optional
      Button onboarding.permission.\(asking).action | Grant \(asking.capitalized) |
      Group onboarding.permissions | Permissions setup |
      StaticText onboarding.permissions.guidance | Permissions guidance | Grant the required permissions to continue
      StaticText onboarding.permissions.title | Permissions heading | Allow dictation access
      """)
    }

    @Test func `the shortcut page says what it holds`() async {
      let window = await SceneWindow.onboarding(.onboardingShortcut)
      await window.expect(manifest: rail(
        "Complete", "Current", "Available; Downloading Parakeet TDT v2 42%", "Available",
      ) + """
      Group onboarding.shortcut | Activation shortcut setup |
      Button onboarding.shortcut.binding | Dictation shortcut | Right ⌥
      StaticText onboarding.shortcut.binding.state | Dictation shortcut ring | Ring off
      Button onboarding.shortcut.continue | Continue |
      Button onboarding.shortcut.preset.0 | Right ⌥ | Selected
      Button onboarding.shortcut.preset.1 | Right ⌘ | Not selected
      Button onboarding.shortcut.preset.2 | 🌐 | Not selected
      Button onboarding.shortcut.preset.3 | Left ⌃ Left ⌥ Space | Not selected
      StaticText onboarding.shortcut.summary | Shortcut information | Every dictation starts here.
      StaticText onboarding.shortcut.title | Shortcut heading | Choose your shortcut
      """)
    }

    @Test func `the model page says what it holds`() async {
      let window = await SceneWindow.onboarding(.onboardingModel)
      await window.expect(manifest: rail(
        "Complete", "Complete", "Current; Downloading Parakeet TDT v2 42%", "Available",
      ) + """
      Group onboarding.model | Speech model setup |
      StaticText onboarding.model.status | Model status | Parakeet TDT v2
      StaticText onboarding.model.summary | Model setup information | Downloads once, then runs on this Mac.
      StaticText onboarding.model.title | Model setup heading | Prepare Parakeet TDT v2
      ProgressIndicator onboarding.model-progress | Model download | 0.42
      """)
    }

    @Test func `try it waits for a first dictation and ready offers to start`() async {
      let waiting = await SceneWindow.onboarding(.onboardingTryIt)
      let shared = """
      StaticText onboarding.gesture.Double-tap | Double-tap | Idle
      StaticText onboarding.gesture.Hold | Hold | Idle
      Group onboarding.try-it | Try \(Channel.name) |
      StaticText onboarding.try-it.key | Dictation shortcut | Right ⌥
      StaticText onboarding.try-it.title | Try it heading | Give it a try

      """
      await waiting
        .expect(manifest: rail("Complete", "Complete", "Complete", "Current") + shared + """
        Button onboarding.ready.finish disabled | Start Dictating |
        Button onboarding.try-it.skip | Skip test dictation |
        StaticText onboarding.try-it.skip.state | Skip ring | Ring off
        TextField onboarding.try-it.text | Try dictation |
        """)

      let ready = await SceneWindow.onboarding(.onboardingReady)
      await ready
        .expect(manifest: rail("Complete", "Complete", "Complete", "Complete") + shared + """
        Button onboarding.ready.finish | Start Dictating |
        TextField onboarding.try-it.text | Try dictation | MiniWhisper is ready.
        """)
      await ready.expect(focusOn: "\(page).try-it.text")
      await ready.press(.tab)
      await ready.expect(focusOn: "\(page).ready.finish")
      await ready.press(.return)
      await ready.expect("onboarding is over") { _ in !ready.store.onboarding.isPresented }
    }

    @Test func `holding the shortcut dictates into the page, as often as it is held`() async {
      let host = await SceneWindow.onboarding(.onboardingPractice)
      await host.expect("Start Dictating waits") { _ in
        host.find("\(page).ready.finish")?.isEnabled == false
      }
      for start in [10, 20] {
        host.store.send(.hotkeyListenerEvent(.gestureInput(.activation(at: .seconds(start)))))
        await host.expect(["\(page).gesture.Hold": "Active"])
        host.store.send(.hotkeyListenerEvent(.gestureInput(.release(at: .seconds(start + 1)))))
        await host.expect(["\(page).try-it.text": "A future is not given to you."])
        await host.expect("Start Dictating is offered") { _ in
          host.find("\(page).ready.finish")?.isEnabled == true
        }
        await host.type("")
      }
    }

    @Test func `the rail reports every model a profile is waiting for`() async {
      let window = await SceneWindow.onboarding(.onboardingModelOffline)
      await window.expect(["\(page).rail.model": "Current; Downloading models 30%"])
      for (key, step) in [("1", "permissions"), ("2", "shortcut"), ("3", "model"), (
        "4",
        "try-it",
      )] {
        await window.command(key)
        await window.expect(shown: "\(page).\(step)")
      }
      window.store.send(.engineReadinessUpdated(.parakeet, .ready))
      await window.expect(["\(page).rail.model": "Available; Downloading models 62%"])
    }

    /// Each of these pages has one thing to do: Tab parks on it either way, and Return does it.
    @Test(arguments: [
      (AgentDriveabilityScene.onboardingWelcome, "download-model", "keys"),
      (.onboardingPermissionsMicrophone, "permission.microphone.action",
       "permission.accessibility.action"),
      (.onboardingPermissionsAccessibility, "permission.accessibility.action",
       "permissions.continue"),
      (.onboardingPermissionsAccessibilitySettings, "permission.accessibility.action", "failure"),
    ]) func `one action owns Tab and Return`(
      scene: AgentDriveabilityScene, action: String, leadsTo: String,
    ) async {
      let window = await SceneWindow.onboarding(scene)
      for flags in [[], [], .shift, .shift] as [NSEvent.ModifierFlags] {
        await window.press(.tab, flags)
        await window.expect(focusOn: "\(page).\(action)")
      }
      await window.press(.return)
      await window.expect(shown: "\(page).\(leadsTo)")
    }

    @Test(arguments: [
      (AgentDriveabilityScene.onboardingModelActionable, "Model setup failed"),
      (.onboardingModelDownloadFailed, "The network connection was lost. Check your connection."),
    ]) func `a failed model says why and Return retries it`(
      scene: AgentDriveabilityScene, reason: String,
    ) async {
      let window = await SceneWindow.onboarding(scene)
      await window.expect([
        "\(page).model.status": reason, "\(page).rail.model": "Current; Setup failed",
      ])
      await window.press(.tab)
      await window.expect(focusOn: "\(page).model.retry")
      await window.press(.return)
      await window.expect(["\(page).model.status": "Parakeet TDT v2"])
    }

    @Test func `Screen Recording is optional and Continue moves on`() async {
      let window = await SceneWindow.onboarding(.onboardingPermissionsScreenRecording)
      await window.press(.return)
      await window.expect(shown: "\(page).shortcut")
    }

    /// macOS lists an app under Privacy & Security > Microphone only once the app has asked, so
    /// taking Grant away before it was pressed would strand the user in front of an empty list.
    @Test func `leaving and returning keeps the Grant button`() async {
      let window = await SceneWindow.onboarding(.onboardingPermissionsMicrophone)
      await window.click("\(page).rail.try-it")
      await window.expect(gone: "\(page).permission.microphone.action")
      await window.click("\(page).rail.permissions")
      await window.expect(["\(page).permission.microphone.status": "Required"])
      #expect(window.find("\(page).permission.microphone.action")?.label == "Grant Microphone")
    }

    @Test func `the way to Settings replaces the status without reflowing the row`() async throws {
      let explanation = "\(page).permission.accessibility"
      let granting = await SceneWindow.onboarding(.onboardingPermissionsAccessibility)
      let opening = await SceneWindow.onboarding(.onboardingPermissionsAccessibilitySettings)
      await opening.expect(shown: "\(explanation).action")
      #expect(opening.find("\(explanation).action")?.label == "Open Accessibility Settings")
      #expect(opening.find("\(explanation).status") == nil)
      #expect(try #require(opening.find(explanation)).frame.height
        == #require(granting.find(explanation)).frame.height)
    }

    @Test func `a download in progress has no Tab stop and can be left`() async {
      let window = await SceneWindow.onboarding(.onboardingModel)
      await window.expect("every rail label is one line") { elements in
        let rail = elements.filter { $0.id.hasPrefix("\(page).rail.") && $0.role == "AXButton" }
        return rail.count == 5 && rail.allSatisfy { $0.frame.height < 20 }
      }
      for flags in [[], .shift] as [NSEvent.ModifierFlags] {
        await window.press(.tab, flags)
        #expect(!window.elements.contains { $0.isFocused && $0.id.hasPrefix(page) })
      }
      await window.click("\(page).rail.try-it")
      await window.expect(shown: "\(page).try-it.skip")
      #expect(window.find("\(page).try-it.text") == nil)
      await window.click("\(page).try-it.skip")
      await window.expect("onboarding is over") { _ in !window.store.onboarding.isPresented }
    }

    @Test func `a model that becomes ready offers Continue to the keyboard`() async {
      let window = await SceneWindow.onboarding(.onboardingModel)
      #expect(window.find("\(page).model.continue") == nil)
      window.store.send(.engineReadinessUpdated(.parakeet, .ready))
      await window.expect(shown: "\(page).model.continue")
      await window.press(.tab)
      await window.expect(focusOn: "\(page).model.continue")
      await window.press(.return)
      await window.expect(focusOn: "\(page).try-it.text")
    }

    /// The model finishing behind the user swaps the page under them, and the caret has to land
    /// in the editor there too.
    @Test func `try it takes focus when the model finishes behind it`() async {
      let window = await SceneWindow.onboarding(.onboardingShortcut)
      await window.press(.return)
      await window.expect(shown: "\(page).model")
      window.store.send(.engineReadinessUpdated(.parakeet, .ready))
      await window.expect(focusOn: "\(page).try-it.text")
      await window.expect(["\(page).try-it.skip.state": "Ring off"])
    }

    @Test func `Tab picks presets, then the recorder, then Continue`() async {
      let window = await SceneWindow.onboarding(.onboardingShortcut)
      let binding = "\(page).shortcut.binding"
      for (index, name) in ["Right ⌥", "Right ⌘", "🌐", "Left ⌃ Left ⌥ Space"].enumerated() {
        await window.press(.tab)
        await window.press(.space)
        await window.expect([
          binding: name, "\(page).shortcut.preset.\(index)": "Selected",
          "\(binding).state": "Ring off",
        ])
      }
      await window.press(.tab)
      await window.expect(["\(binding).state": "Ring on"])
      await window.press(.tab)
      await window.expect(focusOn: "\(page).shortcut.continue")
      await window.expect(["\(binding).state": "Ring off"])
      await window.press(.tab, .shift)
      await window.expect(["\(binding).state": "Ring on"])
      await window.click("\(page).rail.permissions")
      await window.expect(shown: "\(page).permissions")
      await window.click("\(page).rail.shortcut")
      await window.expect(["\(binding).state": "Ring off"])
    }

    @Test(arguments: [SceneWindow.Key.return, .space])
    func `recording a shortcut owns the keyboard until Escape`(key: SceneWindow.Key) async {
      let window = await SceneWindow.onboarding(.onboardingShortcut)
      let binding = "\(page).shortcut.binding"
      for _ in 0 ..< 5 {
        await window.press(.tab)
      }
      await window.expect(["\(binding).state": "Ring on"])
      await window.press(key)
      await window.expect([binding: "Recording…", "\(binding).state": "Ring off"])
      #expect(window.find("\(page).rail.permissions")?.isEnabled == false)
      #expect(window.find("\(page).shortcut.continue")?.isEnabled == false)
      await window.press(.escape)
      await window.expect([binding: "Right ⌥"])
      #expect(window.find("\(page).rail.permissions")?.isEnabled == true)
      #expect(window.find("\(page).shortcut.continue")?.isEnabled == true)
    }

    @Test func `Command-number steps through the rail, even from a field`() async {
      let window = await SceneWindow.onboarding(.onboardingShortcut)
      await window.command("2")
      await window.expect(shown: "\(page).permissions")
      await window.command("1")
      await window.expect(shown: "\(page).keys")
      let keys = await SceneWindow.onboarding(.onboardingKeys)
      await keys.click("\(page).keys.google")
      await keys.expect(focusOn: "\(page).keys.google")
      await keys.command("3")
      await keys.expect(shown: "\(page).shortcut.binding")
    }

    @Test func `Tab cycles the editor and Skip, and a rail trip restores the editor`() async {
      let window = await SceneWindow.onboarding(.onboardingTryIt)
      let editor = "\(page).try-it.text"
      let skip = "\(page).try-it.skip"
      await window.expect(focusOn: editor)
      #expect(window.find(editor)?.placeholder
        == "“A future is not given to you. It is something you must take for yourself.” — Pod 042")
      await window.type("Test words")
      await window.expect([editor: "Test words", "\(skip).state": "Ring off"])
      for flags in [[], .shift] as [NSEvent.ModifierFlags] {
        await window.press(.tab, flags)
        await window.expect(focusOn: skip)
        await window.expect(["\(skip).state": "Ring on"])
        await window.press(.tab, flags)
        await window.expect(focusOn: editor)
        await window.expect(["\(skip).state": "Ring off"])
      }
      await window.press(.tab)
      await window.click("\(page).rail.permissions")
      await window.expect(shown: "\(page).permissions")
      await window.click("\(page).rail.try-it")
      await window.expect(focusOn: editor)
      await window.expect(["\(skip).state": "Ring off"])
    }

    @Test func `Tab walks the key field and its help link both ways`() async {
      let window = await SceneWindow.onboarding(.onboardingKeys)
      let field = "\(page).keys.google"
      await window.click(field)
      await window.expect(focusOn: field)
      await window.press(.tab)
      await window.expect(focusOn: "\(field).link")
      await window.press(.tab, .shift)
      await window.expect(focusOn: field)
      #expect(window.find("\(page).keys.use-custom")?.label == "Skip cleanup")
    }

    @Test func `a refused key is blamed under its field and can be walked past`() async {
      let window = await SceneWindow.onboarding(.onboardingKeysAccurate)
      let field = "\(page).keys.google"
      let proceed = "\(page).keys.continue"
      await window.click(field)
      await window.expect(focusOn: field)
      await window.type("sk-rejected-scene")
      await window.click(proceed)
      await window.expect("the failure sits between the field and its link") {
        isStacked([field, "\(page).failure", "\(field).link"], in: $0)
          && isStacked(["\(page).failure", proceed], in: $0)
      }
      await window.expect(focusOn: field)
      await window.expect("Continue keeps its margin") { elements in
        guard let action = elements.first(where: { $0.id == proceed }), let page = elements.first
        else {
          return false
        }
        return page.frame.maxY - action.frame.maxY >= 24
      }
      await window.expect(shown: "\(page).keys.use-offline")
      // Skipping cleanup keeps the engine already downloading.
      await window.click("\(page).keys.use-custom")
      await window.expect(shown: "\(page).permissions")
      await window.click("\(page).rail.model")
      await window.expect(["\(page).model.title": "Prepare Cohere Transcribe 2"])
    }

    @Test func `a skipped key is asked for again where dictation would be`() async {
      let window = await SceneWindow.onboarding(.onboardingTryItKeySkipped)
      await window.expect([
        "\(page).try-it.title": "Give it a try", "\(page).rail.keys": "Incomplete; Needs a key",
      ])
      #expect(window.find("\(page).try-it.text") == nil)
      #expect(window.find("\(page).try-it.skip")?.label == "Set Up Later")
      await window.expect(text: "Add Google Key…")
      await window.press(.return)
      await window.expect(shown: "\(page).keys.google")
      #expect(window.find("\(page).keys.skip") == nil)
      await window.click("\(page).keys.google")
      await window.expect(focusOn: "\(page).keys.google")
      await window.type("sk-accepted")
      await window.click("\(page).keys.continue")
      await window.expect(focusOn: "\(page).try-it.text")
      await window.expect(["\(page).rail.keys": "Complete"])
      #expect(window.find("\(page).try-it.skip")?.label == "Skip test dictation")
    }

    @Test(arguments: ["use-custom", "use-offline"])
    func `a keyless choice takes the key off the rail`(choice: String) async {
      let window = await SceneWindow.onboarding(.onboardingTryItKeySkipped)
      await window.click("\(page).keys.\(choice)")
      await window.expect(shown: "\(page).try-it.text")
      await window.expect(gone: "\(page).rail.keys")
    }

    // MARK: Private

    private let page = "miniwhisper.onboarding"

    /// Every scene here runs the default profile with its key already stored.
    private func rail(
      _ permissions: String, _ shortcut: String, _ model: String, _ tryIt: String,
    ) -> String {
      """
      Group onboarding.rail | Setup steps |
      StaticText onboarding.rail.brand | Application name | \(Channel.name)
      Button onboarding.rail.keys | API Key | Complete
      Button onboarding.rail.model | Speech Model | \(model)
      Button onboarding.rail.permissions | Permissions | \(permissions)
      Button onboarding.rail.shortcut | Shortcut | \(shortcut)
      StaticText onboarding.rail.tagline | Application description | fast and accurate dictation
      Button onboarding.rail.try-it | Try It | \(tryIt)

      """
    }
  }
}
