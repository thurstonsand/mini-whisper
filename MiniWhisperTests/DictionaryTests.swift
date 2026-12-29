import AppSettings
import ComposableArchitecture
import Foundation
@testable import MiniWhisper
import SpeechDictionary
import Testing

/// Teaching the dictionary words, and never losing the ones it has.
@MainActor struct DictionaryTests {
  // MARK: Internal

  @Test func `one list holds words and corrections, newest first or by name`() {
    let pane = pane(vocabulary: ["Zebra"], corrections: ["alpha": "Alpha"])
    #expect(pane.state.entries.map(\.text) == ["Zebra", "Alpha"])
    pane.send(.sortChanged(.alphabetical))
    #expect(pane.state.entries.map(\.text) == ["Alpha", "Zebra"])
  }

  /// Corrections apply after any engine, so only words can go unread.
  @Test func `a profile that reads no vocabulary fades its words alone`() {
    var custom = ProfileSettings.defaults
    custom.active = .custom
    custom.custom.boostsVocabulary = false
    for (profiles, fades) in [(custom, true), (.defaults, false)] {
      let pane = pane(vocabulary: ["Zebra"], corrections: ["alpha": "Alpha"], profiles: profiles)
      #expect(pane.state.entries.map(pane.state.usesReducedEmphasis) == [fades, false])
    }
  }

  // MARK: Quick Add

  @Test func `Quick Add tidies, never duplicates, and corrects in place`() {
    let pane = pane(vocabulary: ["TCA"], corrections: ["mini whisper": "Miniwhisper"])
    let before = pane.state.dictionary
    pane.send(.quickAddSubmitted(word: " tca ", misspelling: ""))
    #expect(pane.state.dictionary == before)
    pane.send(.quickAddSubmitted(word: "MiniWhisper", misspelling: " MINI WHISPER "))
    #expect(pane.state.dictionary.corrections == [CorrectionEntry(
      misspelling: "MINI WHISPER", text: "MiniWhisper", addedAt: before.corrections[0].addedAt,
    )])
    pane.send(.quickAddSubmitted(word: " AcmeOS ", misspelling: " \n "))
    #expect(pane.state.dictionary.vocabulary.contains(
      VocabularyEntry(text: "AcmeOS", addedAt: now),
    ))
    #expect(pane.state.dictionary.corrections.count == 1)
  }

  // MARK: The sheet

  @Test func `the sheet saves nothing blank`() {
    let pane = pane()
    pane.send(.addRequested, .draftTextChanged("   "), .draftSaveRequested)
    pane.send(
      .draftCorrectionChanged(true), .draftTextChanged("MiniWhisper"),
      .draftMisspellingChanged("\n"), .draftSaveRequested,
    )
    #expect(pane.state.dictionary == .empty)
    #expect(pane.state.draft != nil)
  }

  @Test func `an edit can change an entry's kind and keeps its date`() async {
    let pane = pane(vocabulary: ["Miniwhisper", "Other"])
    let date = pane.state.dictionary.vocabulary[0].addedAt
    pane.send(.editRequested(.vocabulary("Miniwhisper")))
    #expect(pane.state.draft?.text == "Miniwhisper")
    pane.send(
      .draftCorrectionChanged(true), .draftTextChanged("MiniWhisper"),
      .draftMisspellingChanged("mini whisperer"), .draftSaveRequested,
    )
    await pane.until("the sheet closes") { $0.draft == nil }
    #expect(pane.state.dictionary.vocabulary.map(\.text) == ["Other"])
    #expect(pane.state.dictionary.corrections == [
      CorrectionEntry(misspelling: "mini whisperer", text: "MiniWhisper", addedAt: date),
    ])
  }

  @Test func `deleting moves the cursor to the row that takes its place`() {
    let pane = pane(vocabulary: ["Alpha", "Beta", "Gamma"])
    pane.send(.cursorHovered(.vocabulary("Beta")), .cursorDeleteShortcutPressed)
    #expect(pane.state.entries.map(\.text) == ["Alpha", "Gamma"])
    #expect(pane.state.cursor == .vocabulary("Gamma"))
    pane.send(.editRequested(.vocabulary("Alpha")), .draftDeleteRequested)
    #expect(pane.state.draft == nil)
    #expect(pane.state.entries.map(\.text) == ["Gamma"])
  }

  // MARK: Failures

  @Test func `a failed save shuts editing until a reload`() async {
    let pane = pane(vocabulary: ["AcmeOS"])
    pane.send(.persistenceFailed(.quickAdd, "disk full"), .addRequested)
    #expect(pane.state.draft == nil)
    #expect(pane.state.persistenceFailure == "disk full")
    #expect(pane.sent.contains(.delegate(.quickAddPersistenceFailed("disk full"))))
    await pane.run(.reloadRequested)
    #expect(pane.state.entries.map(\.text) == ["AcmeOS"])
    pane.send(.addRequested)
    #expect(pane.state.draft != nil)
  }

  /// Quick Add's popover is gone by the time a save fails, so the pill has to say it.
  @Test func `a Quick Add that is not saved is said on the pill`() async {
    let desk = Desk()
    desk.store.send(.settingsWindow(.dictionary(.persistenceFailed(.quickAdd, "disk full"))))
    await desk.until("the pill says so") { $0.notice == .dictionarySaveFailed }
  }

  @Test func `a file that cannot be read is never written over`() async throws {
    let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID()).json")
    defer { try? FileManager.default.removeItem(at: url) }
    let malformed = Data("{ definitely not json".utf8)
    try malformed.write(to: url)
    let file = withDependencies { $0.defaultFileStorage = .fileSystem } operation: {
      Shared(
        wrappedValue: DictionaryContents.empty,
        .fileStorage(url, decode: DictionaryCoding.decode, encode: DictionaryCoding.encode),
      )
    }
    let pane = Bench(
      DictionaryFeature(), .init(dictionary: file, profiles: Shared(value: .defaults)),
    ) { $0.defaultFileStorage = .fileSystem }
    let refusal = try #require(pane.state.refusalReason)
    await pane.run(.quickAddSubmitted(word: "TCA", misspelling: ""))
    #expect(pane.sent.contains(.delegate(.quickAddPersistenceFailed(refusal))))
    #expect(pane.state.persistenceFailure == nil)
    pane.send(.addRequested)
    #expect(pane.state.draft == nil)
    #expect(pane.state.persistenceFailure == refusal)
    await pane.run(.reloadRequested)
    #expect(pane.state.loadFailure != nil)
    #expect(pane.state.dictionary == .empty)
    #expect(try Data(contentsOf: url) == malformed)

    try Data(#"{"version":1,"vocabulary":[],"corrections":[]}"#.utf8).write(to: url)
    await pane.run(.reloadRequested)
    #expect(pane.state.loadFailure == nil)
    pane.send(.addRequested)
    #expect(pane.state.draft != nil)
  }

  // MARK: Private

  private let now = Date(timeIntervalSince1970: 400)

  /// Words first, each a second older than the one before.
  private func pane(
    vocabulary: [String] = [], corrections: KeyValuePairs<String, String> = [:],
    profiles: ProfileSettings = .defaults,
  ) -> Bench<DictionaryFeature> {
    var time = 300.0
    func next() -> Date {
      time -= 1
      return Date(timeIntervalSince1970: time)
    }
    let contents = DictionaryContents(
      vocabulary: vocabulary.map { VocabularyEntry(text: $0, addedAt: next()) },
      corrections: corrections.map {
        CorrectionEntry(misspelling: $0.key, text: $0.value, addedAt: next())
      },
    )
    return Bench(
      DictionaryFeature(),
      .init(dictionary: Shared(value: contents), profiles: Shared(value: profiles)),
    ) { [now] in $0.date.now = now }
  }
}
