import AppSettings
import ComposableArchitecture
import CoreGraphics
import Foundation
@testable import MiniWhisper
import Testing

extension WindowTests {
  /// The settings window's frame: its sidebar, its key grammar, and the Settings pane.
  @MainActor struct Settings {
    // MARK: Internal

    @Test func `the settings pane says what it holds`() async {
      let window = await SceneWindow.settings(.settings)
      await window.expect(manifest: sidebar(selected: "Settings") + """
      CheckBox settings.launch-at-login | Open at login | 1
      StaticText settings.launch-at-login.ring | Open at login ring | Ring off
      StaticText settings.launch-at-login.state | Open at login highlight | Bar off
      Group settings.microphone | Microphone |
      StaticText settings.microphone.level | Microphone input level | 0.42
      PopUpButton settings.microphone.picker | Microphone input | System Default (MacBook Pro Microphone)
      StaticText settings.microphone.state | Microphone highlight | Bar off
      Group settings.shortcut.activate | Activate shortcut |
      StaticText settings.shortcut.activate.state | Activate shortcut highlight | Bar off
      Button settings.shortcut.binding.0 | Right ⌥ | Ring off
      Button settings.shortcut.binding.1 | Right ⌃ R | Ring off
      MenuButton settings.shortcut.menu | Shortcut actions |
      Group settings.shortcut.paste-last | Paste last transcript shortcut |
      Button settings.shortcut.paste-last.binding.0 | Left ⌥ Left ⌘ V | Ring off
      MenuButton settings.shortcut.paste-last.menu | Shortcut actions |
      StaticText settings.shortcut.paste-last.state | Paste last transcript shortcut highlight | Bar off
      Group settings.sound | Sound theme |
      PopUpButton settings.sound.picker | Sound theme | Drop (default)
      StaticText settings.sound.picker.state | Sound theme emphasis | Primary
      StaticText settings.sound.playback | Sound playback | None
      Button settings.sound.preview | Preview sound theme | Ring off
      StaticText settings.sound.state | Sound theme highlight | Bar off
      """)
    }

    @Test func `the changelog and About panes say what they hold`() async throws {
      let changelog = await SceneWindow.settings(.changelog)
      await changelog.expect(manifest: sidebar(selected: "Changelog") + """
      ScrollArea changelog.content | Changelog |
      """)

      let about = await SceneWindow.settings(.about)
      let version = try #require(about.values["miniwhisper.about.version"])
      #expect(version.wholeMatch(of: /Version [0-9]+\.[0-9]+(\.[0-9]+)? \([0-9]+\)/) != nil)
      await about.expect(manifest: sidebar(selected: "About") + """
      StaticText about.app-name | Application | \(Channel.name)
      Group about.attribution | Parakeet TDT 0.6B v2 |
      Group about.cohere-attribution | Cohere Transcribe 2 |
      Link about.cohere-link | Open the Cohere Transcribe 2 model page |
      ScrollArea about.content | About \(Channel.name) |
      Group about.fluid-audio-attribution | FluidAudio |
      Link about.fluid-audio-link | Open the FluidAudio project page |
      Image about.icon | \(Channel.name) icon |
      Group about.llama-attribution | llama.cpp |
      Link about.llama-link | Open the llama.cpp project page |
      Link about.model-link | Open the Parakeet TDT 0.6B v2 model page |
      Group about.s1-mini-attribution | S1-mini by Superwhisper |
      Link about.s1-mini-link | Open the S1-mini model page |
      Group about.transcribe-cpp-attribution | transcribe.cpp |
      Link about.transcribe-cpp-link | Open the transcribe.cpp project page |
      StaticText about.version | Version | \(version)
      """)
    }

    @Test func `entering detail paints the cursor and returning clears it`() async {
      let window = await SceneWindow.settings(.settings)
      await window.type("jkl")
      await window.expect([
        sidebarID: "Not focused", "\(pane).shortcut.activate.state": "Bar on",
        "\(pane).shortcut.binding.0": "Ring on",
      ])
      await window.type("h")
      await window.expect([
        sidebarID: "Focused", "\(pane).shortcut.activate.state": "Bar off",
        "\(pane).shortcut.binding.0": "Ring off",
      ])
    }

    /// "h" is both the grammar's "go left" and the first letter of History, which the sidebar's
    /// list would type-select if the key ever reached it.
    @Test func `grammar keys never reach the sidebar's type-select`() async {
      let window = await SceneWindow.settings(.settings)
      await window.type("lhhhh")
      await window.expect([
        sidebarID: "Focused", "\(sidebarID).settings": "Settings; Selected",
        "\(sidebarID).history": "History; Not selected",
      ])
    }

    @Test func `the keyboard walks every row and presses the last`() async throws {
      let window = await SceneWindow.settings(.settings)
      await window.type("l")
      for row in ["shortcut.activate", "shortcut.paste-last", "microphone", "sound"] {
        await window.expect(["\(pane).\(row).state": "Bar on"])
        await window.type("j")
      }
      await window.type("jjj")
      await window.expect([
        "\(pane).sound.state": "Bar off", "\(pane).launch-at-login.state": "Bar on",
        "\(pane).launch-at-login.ring": "Ring on", "\(pane).launch-at-login": "1",
      ])
      let toggle = try #require(window.find("\(pane).launch-at-login"))
      #expect(toggle.frame.width < 60, "Only the switch owns the focus ring")
      await window.press(.return)
      await window.expect(["\(pane).launch-at-login": "0"])
    }

    @Test func `Return opens the row's menu`() async {
      let window = await SceneWindow.settings(.settings)
      await window.type("ljj")
      #expect(await window.menu(openedBy: { await window.press(.return) }) == [
        "System Default (MacBook Pro Microphone)", "MacBook Pro Microphone", "Studio Microphone",
      ])
      await window.type("j")
      #expect(await window.menu(openedBy: { await window.press(.return) }) == [
        "Drop (default)", "Pluck", "Hum", "Bloom", "No audio",
      ])
    }

    @Test func `the microphone and sound rows answer the pointer`() async {
      let window = await SceneWindow.settings(.settings)
      await window.hover(sidebarID)
      await window.hover("\(pane).microphone")
      await window.expect(["\(pane).microphone.state": "Bar on"])
      await window.choose("Studio Microphone", from: "\(pane).microphone.picker")
      await window.expect(["\(pane).microphone.picker": "Studio Microphone"])
      await window.click("\(pane).sound.preview")
      await window.clock.advance(by: .milliseconds(700))
      await window.expect(["\(pane).sound.playback": "drop-complete"])
    }

    @Test func `hover and keyboard share one cursor`() async {
      let window = await SceneWindow.settings(.settings)
      await window.type("l")
      await window.hover(sidebarID)
      await window.hover("\(pane).shortcut.activate")
      await window.expect([
        "\(pane).shortcut.activate.state": "Bar on", "\(pane).shortcut.binding.0": "Ring off",
      ])
      await window.type("k")
      await window.expect([
        "\(pane).shortcut.activate.state": "Bar on", "\(pane).shortcut.binding.0": "Ring on",
      ])
      await window.hover("\(pane).sound")
      await window.expect(["\(pane).sound.state": "Bar on"])
      await window.type("k")
      await window.expect([
        "\(pane).microphone.state": "Bar on", "\(pane).sound.state": "Bar off",
      ])
    }

    @Test func `degraded rows name the problem and Return opens its fix`() async {
      let window = await SceneWindow.settings(.settingsDegraded)
      await window.expect("each repair row") { elements in
        ["accessibility": "Required to start dictation and paste text",
         "accessibility.action": "Grant Accessibility Access…",
         "model-setup-failed.action": "Retry Speech Setup"].allSatisfy { id, label in
          elements.contains { $0.id == "\(pane).repair.\(id)" && $0.label == label }
        } && elements.contains { $0.id == "\(pane).repair.microphone" }
          && !elements.contains { $0.id == "\(pane).engine-status" }
      }
      await window.type("l")
      await window.press(.return)
      await window.expect("Accessibility settings open") { _ in
        window.opened.value == [SystemSettingsPane.accessibility]
      }
    }

    @Test func `no audio is secondary and cannot be previewed`() async {
      let window = await SceneWindow.settings(.settingsSoundsNoAudio)
      await window.expect([
        "\(pane).sound.picker": "No audio", "\(pane).sound.picker.state": "Secondary",
      ])
      #expect(window.find("\(pane).sound.preview")?.isEnabled == false)
    }

    @Test func `an unplugged microphone names what is used instead`() async {
      let window = await SceneWindow.settings(.settingsMicrophoneUnavailable)
      await window.expect(["\(pane).microphone.picker": "Studio Microphone (Unavailable)"])
      await window.expect(text:
        "Studio Microphone not connected. Using system default: MacBook Pro Microphone.")
      #expect(window.find("\(pane).microphone.picker")?.isEnabled == true)
    }

    // MARK: Private

    private let pane = "miniwhisper.settings"
    private let sidebarID = AccessibilityID.settingsSidebar

    private func sidebar(selected: String) -> String {
      "Outline settings.sidebar | Settings sections | Focused\n"
        + ["Settings", "History", "Dictionary", "Profiles", "Models", "Changelog", "About"]
        .map { name in
          "StaticText settings.sidebar.\(name.lowercased()) | \(name) section | "
            + "\(name); \(name == selected ? "Selected" : "Not selected")\n"
        }
        .joined()
    }
  }
}
