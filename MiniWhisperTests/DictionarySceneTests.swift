import AppKit
import ComposableArchitecture
import Foundation
@testable import MiniWhisper
import SpeechDictionary
import Testing

// MARK: - WindowTests.Dictionary

extension WindowTests {
  /// The dictionary's two doors: the settings pane and the menu's Quick Add form.
  @MainActor struct Dictionary {
    // MARK: Internal

    @Test func `vocabulary the profile ignores folds away and fades`() async {
      let window = await SceneWindow.settings(.settingsDictionary)
      await window.expect([
        "\(correction).state": "Grey off; Cursor off; Emphasis normal",
      ])
      #expect(window.find(vocabulary) == nil)
      await window.store
        .settingsWindowStore
        .send(.dictionary(.vocabularyExpansionChanged(true)))
        .finish()
      await window.expect(["\(vocabulary).state": "Grey off; Cursor off; Emphasis reduced"])
      await window.type("hl")
      await window.expect(["\(correction).state": "Grey on; Cursor on; Emphasis normal"])
      await window.expect(shown: "\(correction).delete")
    }

    @Test func `Return edits the entry under the cursor`() async {
      let window = await SceneWindow.settings(.settingsDictionary)
      await window.type("l")
      await window.press(.return)
      await window.expect(text: "Edit Entry")
      await window.expect(["\(pane).misspelling": "mini whisperer", "\(pane).text": "MiniWhisper"])
      await window.expect(focusOn: "\(pane).misspelling")
      for (flags, field) in [([], "text"), ([], "misspelling"), (.shift, "text")]
        as [(NSEvent.ModifierFlags, String)]
      {
        await window.press(.tab, flags)
        await window.expect(focusOn: "\(pane).\(field)")
      }
      await window.press(.escape)
      await window.expect(gone: "\(pane).text")
      await window.expect(shown: correction)
    }

    @Test func `rows behind the edit sheet ignore the pointer`() async {
      let window = await SceneWindow.settings(.settingsDictionary)
      await window.store
        .settingsWindowStore
        .send(.dictionary(.vocabularyExpansionChanged(true)))
        .finish()
      await window.type("l")
      await window.press(.return)
      await window.expect(shown: "\(pane).text")
      await window.hover(vocabulary, at: CGPoint(x: 0.05, y: 0.5))
      await window.hover(vocabulary, at: CGPoint(x: 0.95, y: 0.5))
      await window.expect([
        "\(vocabulary).state": "Grey off; Cursor off; Emphasis reduced",
        "\(correction).state": "Grey on; Cursor on; Emphasis normal",
      ])
    }

    @Test func `a new entry keeps its word across kinds and saves only when complete`() async {
      let window = await SceneWindow.settings(.settingsDictionary)
      await window.click("\(pane).add")
      await window.expect(text: "Add Entry")
      await window.expect(focusOn: "\(pane).text")
      #expect(window.find("\(pane).save")?.isEnabled == false)
      await window.type("TCA")
      await window.expect("the word can be saved", canSave(true, text: "TCA"))
      await window.command("2")
      await window.expect(focusOn: "\(pane).misspelling")
      await window.expect("half a correction cannot be saved", canSave(false, text: "TCA"))
      await window.command("1")
      await window.expect("the word can be saved again", canSave(true, text: "TCA"))
      await window.press(.return)
      await window.expect(gone: "\(pane).text")
      #expect(window.store.dictionary.vocabulary.map(\.text).sorted()
        == ["MiniWhisper", "TCA"])
    }

    @Test func `n adds and Delete removes from the keyboard`() async {
      let window = await SceneWindow.settings(.settingsDictionary)
      await window.type("ln")
      await window.expect(text: "Add Entry")
      await window.press(.escape)
      await window.expect(gone: "\(pane).text")
      await window.press(.delete)
      await window.expect(gone: correction)
    }

    @Test func `Boost opens the active profile's vocabulary switch`() async {
      let window = await SceneWindow.settings(.settingsDictionary)
      await window.click("\(pane).vocabulary-settings")
      await window.expect(["miniwhisper.profiles.boosts-vocabulary": "0"])
      await window.click("miniwhisper.profiles.boosts-vocabulary")
      await window.expect(["miniwhisper.profiles.boosts-vocabulary": "1"])
      await window.open(pane: "dictionary")
      await window.expect(shown: correction)
      await window.expect(gone: "\(pane).vocabulary-settings")
    }

    @Test func `a failed save refuses edits until the dictionary is reloaded`() async {
      let window = await SceneWindow.settings(.settingsDictionary)
      window.store.settingsWindowStore.send(.dictionary(.persistenceFailed(.pane, "disk full")))
      await window.expect(text: "Dictionary entry not saved")
      await window.expect(text: "disk full")
      #expect(window.find("\(pane).add")?.isEnabled == false)
      await window.click(button: "Try Again")
      await window.expect(shown: correction)
      #expect(window.find("\(pane).add")?.isEnabled == true)
    }

    @Test func `an unreadable dictionary refuses editing until it is repaired`() async throws {
      let window = await SceneWindow.settings(.settingsDictionaryUnreadable)
      await window.expect(text: "Dictionary Unavailable")
      await window.expect(text: "Show in Finder")
      await window.click(button: "Try Again")
      await window.expect(text: "Dictionary Unavailable")
      #expect(window.find("\(pane).add")?.isEnabled == false)
      try Data(#"{"vocabulary":[],"corrections":[]}"#.utf8)
        .write(to: SceneWindow.dictionaryFile)
      await window.click(button: "Try Again")
      await window.expect(text: "No Dictionary Entries")
      #expect(window.find("\(pane).add")?.isEnabled == true)
    }

    /// The list once kept its first rows at AppKit's estimated height, collapsed into each other,
    /// depending on whether they arrived before or after the pane was first drawn.
    @Test(arguments: [true, false]) func `first rows keep their height`(
      paneOpensFirst: Bool,
    ) async {
      let entries = DictionaryContents(
        vocabulary: [VocabularyEntry(text: "asdf", addedAt: Date(timeIntervalSince1970: 2))],
        corrections: [
          CorrectionEntry(
            misspelling: "example", text: "asdf", addedAt: Date(timeIntervalSince1970: 1),
          ),
        ],
      )
      let window = await SceneWindow.settings(
        .settingsDictionaryEmpty, dictionary: paneOpensFirst ? nil : entries,
      )
      if paneOpensFirst {
        await window.expect(text: "No Dictionary Entries")
        for (word, misspelling) in [("asdf", ""), ("asdf", "example")] {
          window.store.settingsWindowStore.send(
            .dictionary(.quickAddSubmitted(word: word, misspelling: misspelling)),
          )
        }
      }
      await window.expectRowPitch("\(pane).row.vocabulary.asdf", "\(pane).row.correction.example")
    }

    // MARK: Private

    private let pane = "miniwhisper.dictionary"
    private let vocabulary = "miniwhisper.dictionary.row.vocabulary.miniwhisper"
    private let correction = "miniwhisper.dictionary.row.correction.mini-whisperer"

    private func canSave(_ canSave: Bool, text: String) -> ([Element]) -> Bool {
      { elements in
        elements.contains { $0.id == "\(pane).save" && $0.isEnabled == canSave }
          && elements.contains { $0.id == "\(pane).text" && $0.value == text }
      }
    }
  }
}

extension SceneWindow {
  func expectRowPitch(
    _ first: String, _ second: String, sourceLocation: SourceLocation = #_sourceLocation,
  ) async {
    await expect("\(first) and \(second) are full rows", sourceLocation: sourceLocation) {
      guard let first = $0.first(where: { $0.id == first }),
            let second = $0.first(where: { $0.id == second })
      else {
        return false
      }
      return abs(first.frame.midY - second.frame.midY) >= 30
    }
  }
}
