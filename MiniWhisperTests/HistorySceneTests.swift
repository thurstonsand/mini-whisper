import AppKit
import ComposableArchitecture
import Foundation
import History
@testable import MiniWhisper
import Testing

// MARK: - WindowTests.HistoryPane

extension WindowTests {
  /// The history pane, where the cursor is the subject of nearly every claim.
  @MainActor struct HistoryPane {
    // MARK: Internal

    @Test func `the cursor moves alone, by letters and by arrows`() async {
      let window = await SceneWindow.settings(.settingsHistory)
      await window.type("h")
      await window.expect([sidebarID: "Focused"])
      await window.type("l")
      await window.expect([sidebarID: "Not focused"])
      await expectCursor(on: 1, in: window)
      await window.type("j")
      await expectCursor(on: 2, in: window)
      await window.type("k")
      await expectCursor(on: 1, in: window)
      await window.press(.down)
      await expectCursor(on: 2, in: window)
      await window.press(.up)
      await expectCursor(on: 1, in: window)
    }

    /// Right enters the column the way l does, and only from inside it means copy.
    @Test func `l and Right copy, keeping the cursor`() async {
      let window = await SceneWindow.settings(.settingsHistory)
      await window.type("jk")
      await window.press(.left)
      await window.expect([sidebarID: "Focused"])
      await window.press(.right)
      await window.expect([sidebarID: "Not focused"])
      #expect(window.copied.value.isEmpty)
      await window.press(.right)
      await window.expect(shown: copied(1))
      await window.type("jl")
      await window.expect(["\(row(2)).state": "Grey off; Cursor on; Copied on"])
      #expect(window.copied.value == [
        "The history pane keeps every transcript close at hand.",
        "A second deterministic transcript for search and deletion.",
      ])
    }

    @Test func `the cursor waits where it was while the sidebar walks away and back`() async {
      let window = await SceneWindow.settings(.settingsHistory)
      await window.type("lj")
      await expectCursor(on: 2, in: window)
      await window.type("h")
      await window.expect("no row is grey while the sidebar has the keys", isGrey([]))
      await window.type("j")
      await window.expect(shown: "miniwhisper.dictionary.add")
      await window.type("kl")
      await expectCursor(on: 2, in: window)
    }

    @Test func `a parked pointer cannot take the cursor from the keyboard`() async {
      let window = await SceneWindow.settings(.settingsHistory)
      await window.type("jk")
      await window.hover(row(1))
      await window.type("jj")
      await expectCursor(on: 3, in: window)
    }

    @Test func `Return keeps the search and Escape abandons it`() async {
      let window = await SceneWindow.settings(.settingsHistory)
      await window.type("jj/")
      await window.type("keyboard")
      await window.expect(gone: row(1))
      await window.expect("no row is grey while the search has the keys", isGrey([]))
      await window.press(.return)
      await expectCursor(on: 3, in: window)
      #expect(window.find(row(1)) == nil)

      await window.type("/")
      await window.type("xyzzy")
      await window.expect(gone: row(3))
      await window.press(.escape)
      await window.expect(shown: row(1))
      await expectCursor(on: 3, in: window)
      await window.type("k")
      await expectCursor(on: 2, in: window)
    }

    @Test func `the cursor stays in view on a long walk and after the sidebar`() async {
      let window = await SceneWindow.settings(.settingsHistory)
      await window.type("l" + String(repeating: "j", count: 27))
      await expectCursor(on: 28, in: window)
      await window.expect("row 28 is in view", isInView(28, of: window))
      await window.type("hkjl")
      await expectCursor(on: 28, in: window)
      await window.expect("row 28 is still in view", isInView(28, of: window))
    }

    @Test func `holding Option shows and copies the raw transcript of every row`() async {
      let window = await SceneWindow.settings(.settingsHistory)
      let cleaned = [
        1: "The history pane keeps every transcript close at hand.",
        2: "A second deterministic transcript for search and deletion.",
      ]
      let raw = [
        1: "um the history pane keeps every transcript close at hand",
        2: "a second deterministic transcript for search and deletion",
      ]
      await window.expect("cleaned text", says(cleaned))
      #expect(window.find("miniwhisper.history.cleaned.\(id(1))")?.label == "Cleaned up")
      await window.option(isHeld: true)
      await window.expect("raw text", says(raw))
      await window.tap(1)
      await window.expect("the raw text was copied") { _ in window.copied.value == [raw[1]] }
      await window.option(isHeld: false)
      await window.expect("cleaned text again", says(cleaned))
      await window.tap(1)
      #expect(window.copied.value == [raw[1], cleaned[1]])
    }

    @Test func `the storage popover sets both limits, and Escape dismisses it`() async {
      let window = await SceneWindow.settings(.settingsHistory)
      await window.click(AccessibilityID.historyStorage)
      await window.expect("the popover is up") { _ in window.popover != nil }
      await window.expect(text: "Keep transcripts for")
      await window.expect(text: "Keep audio for")
      await window.press(.escape)
      await window.expect("the popover is gone") { _ in window.popover == nil }
    }

    @Test func `first rows keep their height when they arrive in an open pane`() async {
      let window = await SceneWindow.settings(.settingsHistoryEmpty)
      await window.expect(text: "No History")
      let now = Date(timeIntervalSince1970: 1_754_352_000)
      let entries = (1 ... 2).map { index in
        HistoryEntry(
          id: UUID(uuidString: id(index))!, createdAt: now.addingTimeInterval(-Double(index)),
          targetApp: nil,
          original: Transcription(text: "Entry \(index)", engine: "test", transcribedAt: now),
          delivery: nil, audio: nil,
        )
      }
      window.store.send(.agentHistoryReplaced(HistoryLog(entries: entries)))
      await window.expectRowPitch(row(1), row(2))
    }

    // MARK: Private

    private let sidebarID = AccessibilityID.settingsSidebar

    private func id(_ index: Int) -> String {
      // The scene's first two entries repeat one digit through the whole UUID.
      index < 3
        ? [8, 4, 4, 4, 12].map { String(repeating: "\(index)", count: $0) }.joined(separator: "-")
        : String(format: "00000000-0000-0000-0000-%012d", index)
    }

    private func row(_ index: Int) -> String {
      "miniwhisper.history.row.\(id(index))"
    }

    private func copied(_ index: Int) -> String {
      "miniwhisper.history.copied.\(id(index))"
    }

    private func isGrey(_ rows: [Int]) -> ([Element]) -> Bool {
      { elements in
        elements
          .filter { $0.id.hasPrefix("miniwhisper.history.row.") && $0.value.contains("Grey on") }
          .map(\.id) == rows.map { "\(row($0)).state" }
      }
    }

    private func expectCursor(
      on index: Int, in window: SceneWindow, sourceLocation: SourceLocation = #_sourceLocation,
    ) async {
      await window.expect("the cursor is on row \(index) alone", sourceLocation: sourceLocation) {
        isGrey([index])($0)
          && $0.contains { $0.id == "\(row(index)).state" && $0.value.contains("Cursor on") }
      }
    }

    private func says(_ texts: [Int: String]) -> ([Element]) -> Bool {
      { elements in
        texts.allSatisfy { index, text in
          elements.contains { $0.id == row(index) && $0.label == text }
        }
      }
    }

    private func isInView(_ index: Int, of _: SceneWindow) -> ([Element]) -> Bool {
      { elements in
        let list = elements.first { $0.role == "AXScrollArea" && $0.frame.width > 400 }
        let row = elements.first { $0.id == row(index) }
        return list.flatMap { list in row.map { list.frame.contains($0.frame) } } == true
      }
    }
  }
}

private extension SceneWindow {
  /// A row answers a tap gesture, which only the window server's own clicks can perform.
  func tap(_ index: Int) async {
    let entry = store.history.entries[index - 1]
    store.settingsWindowStore.send(.history(.rowTapped(entry.id)))
    await settle()
  }
}
