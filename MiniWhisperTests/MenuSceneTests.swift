import AppKit
import ComposableArchitecture
@testable import MiniWhisper
import Testing

// MARK: - WindowTests.Menu

extension WindowTests {
  /// The status menu as built, and the Quick Add form it hosts. Tracking, hover, and typing in an
  /// open menu belong to the window server, so MiniWhisperUITests drives those.
  @MainActor struct Menu {
    // MARK: Internal

    @Test func `a healthy menu offers everything`() {
      #expect(menu(.menuHealthy) == """
      miniwhisper.menu.status disabled | Status | Ready; Parakeet v2; Test Microphone
      miniwhisper.menu.copy-last-transcript | Copy Last Transcript |
      miniwhisper.menu.quick-add | Add to Dictionary… |
      miniwhisper.menu.export-metrics | Export Metrics |
      miniwhisper.menu.export-metrics.anonymized | Anonymized |
      miniwhisper.menu.export-metrics.identified | With Identifiers |
      miniwhisper.menu.export-metrics.with-transcripts | With Transcripts (Debugging) |
      miniwhisper.menu.settings | Settings |
      miniwhisper.menu.about | About \(Channel.name) |
      miniwhisper.menu.quit | Quit \(Channel.name) |
      """)
    }

    @Test func `a degraded menu leads with its repairs`() {
      #expect(menu(.menuDegraded).hasPrefix("""
      miniwhisper.menu.status disabled | Status | Not ready; Test Microphone
      miniwhisper.menu.repair.accessibility | Grant Accessibility Access… | Required to start dictation and paste text
      miniwhisper.menu.repair.microphone | Grant Microphone Access… | Required to record audio
      miniwhisper.menu.copy-last-transcript disabled | Copy Last Transcript |
      """))
    }

    @Test func `Quick Add opens in two steps and folds away empty`() {
      let form = QuickAddForm()
      #expect(form.shown == ["header"])
      form.press("header")
      #expect(form.shown == ["disclosure", "header", "submit", "word"])
      #expect(form.control("header")?.isEnabled == false)
      form.fill("word", "AcmeOS")
      form.press("disclosure")
      #expect(form.shown == ["disclosure", "header", "misspelling", "submit", "word"])
      #expect(form.control("disclosure")?.isEnabled == false)
      #expect(form.control("word")?.accessibilityLabel() == "Correct spelling")
      #expect((form.control("word") as? NSTextField)?.placeholderString == "Correct spelling")
      form.view.collapse()
      #expect(form.shown == ["header"])
      form.press("header")
      #expect(form.control("word")?.stringValue.isEmpty == true)
      #expect(form.submitted.value.isEmpty)
    }

    @Test func `Quick Add submits a word or a correction, and nothing empty`() {
      let form = QuickAddForm()
      form.press("header")
      form.press("submit")
      #expect(form.submitted.value.isEmpty)
      form.fill("word", "AcmeOS")
      form.press("submit")
      form.press("disclosure")
      form.fill("misspelling", "acne O S")
      form.press("submit")
      #expect(form.submitted.value == ["AcmeOS|", "AcmeOS|acne O S"])
    }

    @Test func `Quick Add says why the dictionary refuses a word`() {
      let form = QuickAddForm()
      form.view.refuses = { "dictionary.json couldn’t be read." }
      form.press("header")
      form.fill("word", "AcmeOS")
      form.press("submit")
      #expect(form.control("failure")?.stringValue == "dictionary.json couldn’t be read.")
      #expect(form.shown.contains("failure"))
      #expect(form.submitted.value.isEmpty)
    }

    @Test func `Quick Add marks recognition off, collapsed and expanded`() {
      let form = QuickAddForm()
      form.view.usesVocabulary = false
      #expect(form.shown == ["header", "recognition-off"])
      form.press("header")
      #expect(form.shown.contains("recognition-off"))
    }

    // MARK: Private

    private func menu(_ scene: AgentDriveabilityScene) -> String {
      SceneWindow.prepareProcess
      let store = Store(initialState: scene.initialState) { AppFeature() } withDependencies: {
        scene.configure(&$0)
      }
      let controller = MenuBarController(store: store, refreshesStateOnOpen: false)
      let menu = NSMenu()
      controller.menuNeedsUpdate(menu)
      func lines(_ menu: NSMenu) -> [String] {
        menu.items.filter { !$0.isSeparatorItem }.flatMap { item in
          let value = (item.accessibilityValue() as? String) ?? ""
          let line = "\(item.accessibilityIdentifier())\(item.isEnabled ? "" : " disabled")"
            + " | \(item.accessibilityLabel() ?? "") | \(value)"
          return [line.trimmingCharacters(in: .whitespaces)] + (item.submenu.map(lines) ?? [])
        }
      }
      return lines(menu).joined(separator: "\n")
    }
  }
}

// MARK: - QuickAddForm

@MainActor private struct QuickAddForm {
  // MARK: Lifecycle

  init() {
    view.submit = { [submitted] word, misspelling in
      submitted.withValue { $0.append("\(word)|\(misspelling)") }
    }
  }

  // MARK: Internal

  let view = DictionaryQuickAddView(frame: NSRect(x: 0, y: 0, width: 330, height: 24))
  let submitted = Locked<[String]>([])

  /// The parts a user can see, by the last component of their identifier.
  var shown: [String] {
    controls.filter { !$0.isHiddenOrHasHiddenAncestor }.map(name).sorted()
  }

  func control(_ part: String) -> NSControl? {
    controls.first { name($0) == part }
  }

  func press(_ part: String) {
    (control(part) as? NSButton)?.performClick(nil)
  }

  func fill(_ part: String, _ text: String) {
    control(part)?.stringValue = text
  }

  // MARK: Private

  private var controls: [NSControl] {
    func walk(_ view: NSView) -> [NSControl] {
      ((view as? NSControl).map { [$0] } ?? []) + view.subviews.flatMap(walk)
    }
    return walk(view).filter { name($0) != "" }
  }

  private func name(_ control: NSControl) -> String {
    let id = control.accessibilityIdentifier()
    return id.hasPrefix("miniwhisper.menu.quick-add.")
      ? String(id.dropFirst("miniwhisper.menu.quick-add.".count)) : ""
  }
}
