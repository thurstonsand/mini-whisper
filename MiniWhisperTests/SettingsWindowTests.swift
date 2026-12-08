import AppKit
import AppSettings
import ComposableArchitecture
import Foundation
import History
@testable import MiniWhisper
import SpeechDictionary
import Testing

@MainActor struct SettingsWindowTests {
  @Test func `destinations follow the settled order`() {
    #expect(
      SettingsDestination.allCases == [
        .settings,
        .history,
        .dictionary,
        .profiles,
        .models,
        .changelog,
        .about,
      ],
    )
  }

  @Test func `fine-grained store cursor queries agree with state across modes and fallbacks`(
  ) throws {
    let firstID = try #require(UUID(uuidString: "00000000-0000-0000-0000-000000000001"))
    let secondID = try #require(UUID(uuidString: "00000000-0000-0000-0000-000000000002"))
    let missingID = try #require(UUID(uuidString: "00000000-0000-0000-0000-000000000099"))
    let now = Date(timeIntervalSince1970: 1_700_000_000)
    let log = HistoryLog(entries: [
      HistoryEntry(
        id: firstID,
        createdAt: now,
        targetApp: nil,
        original: Transcription(text: "First", engine: "parakeet", transcribedAt: now),
        delivery: Delivery(text: "First", method: .pasted, detail: nil),
        audio: nil,
      ),
      HistoryEntry(
        id: secondID,
        createdAt: now.addingTimeInterval(-10),
        targetApp: nil,
        original: Transcription(text: "Second", engine: "parakeet", transcribedAt: now),
        delivery: Delivery(text: "Second", method: .pasted, detail: nil),
        audio: nil,
      ),
    ])
    let dictionary = DictionaryContents(
      vocabulary: [
        VocabularyEntry(text: "Alpha", addedAt: now),
        VocabularyEntry(text: "Beta", addedAt: now.addingTimeInterval(-10)),
      ],
      corrections: [],
    )
    let store = Store(
      initialState: SettingsWindowFeature.State(
        history: Shared(value: log),
        settings: Shared(value: .defaults),
        dictionary: Shared(value: dictionary),
        health: Shared(value: .healthy),
      ),
    ) {
      SettingsWindowFeature()
    }

    // Sidebar focus hides all detail cursors.
    store.send(.focusChanged(.sidebar))
    store.send(.keyboardModeEntered)
    #expect(!store.showsHistoryKeyboardCursor(firstID))
    #expect(!store.showsDictionaryKeyboardCursor(.vocabulary("Alpha")))
    #expect(!store.showsSettingsBar(.shortcut(.activate)))

    // Detail + keyboard falls back to the first entry when cursor is unset or stale.
    store.send(.focusChanged(.detail))
    #expect(store.showsHistoryKeyboardCursor(firstID))
    #expect(!store.showsHistoryKeyboardCursor(secondID))
    #expect(store.showsDictionaryKeyboardCursor(.vocabulary("Alpha")))
    #expect(!store.showsDictionaryKeyboardCursor(.vocabulary("Beta")))

    store.send(.history(.cursorMoved(.next)))
    #expect(!store.showsHistoryKeyboardCursor(firstID))
    #expect(store.showsHistoryKeyboardCursor(secondID))

    // Stale cursor (filtered out by search) falls back to the first matching row.
    store.send(.history(.searchChanged("First")))
    #expect(store.showsHistoryKeyboardCursor(firstID))
    #expect(!store.showsHistoryKeyboardCursor(secondID))
    #expect(!store.showsHistoryKeyboardCursor(missingID))

    // Mouse mode keeps bars on Settings but hides keyboard cursor rings/highlights.
    store.send(.pointerMoved)
    #expect(!store.showsHistoryKeyboardCursor(firstID))
    #expect(!store.showsDictionaryKeyboardCursor(.vocabulary("Alpha")))
    #expect(store.showsSettingsBar(.shortcut(.activate)))
    #expect(!store.showsSettingsRing(.shortcut(.activate), target: .binding(.activate, 0)))
  }

  @Test func `bundled RELEASE markdown parses into changelog releases`() {
    let changelog = Channel.bundledChangelog
    let stableReleases = changelog.visibleReleases(includeUnreleased: false)

    #expect(!stableReleases.isEmpty)
    #expect(stableReleases.contains { $0.id == "0.4.0" })
    #expect(stableReleases.contains { $0.id == "0.1.0" })
    #expect(!stableReleases.contains { $0.isUnreleased })
  }

  @Test func `changelog section headers match each channel`() {
    let unreleased = Changelog.Release(kind: .unreleased)
    let version = Changelog.Release(kind: .version("0.4.0"))

    #expect(ChangelogPane.sectionTitle(for: unreleased, channelKind: .nightly) == "Nightly")
    #expect(
      ChangelogPane.badge(for: unreleased, channelKind: .nightly, installedVersion: "0.4.1")
        == "Installed",
    )
    #expect(ChangelogPane.sectionTitle(for: unreleased, channelKind: .dev) == "Dev")
    #expect(
      ChangelogPane.badge(for: unreleased, channelKind: .dev, installedVersion: "1.0")
        == "Installed",
    )
    #expect(ChangelogPane.sectionTitle(for: version, channelKind: .release) == "0.4.0")
    #expect(
      ChangelogPane.badge(for: version, channelKind: .release, installedVersion: "0.4.0")
        == "Installed",
    )
    #expect(
      ChangelogPane.badge(for: version, channelKind: .nightly, installedVersion: "0.4.1") == nil,
    )
  }

  @Test func `pointer tracker blocks movement while a modal or inactive window is up and reseeds on resume`() {
    let tracker = WindowPointerTracker()
    #expect(!tracker.allowsHover)
    #expect(!tracker.recordMovement(to: CGPoint(x: 10, y: 10)))

    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 400, height: 300),
      styleMask: [.titled],
      backing: .buffered,
      defer: false,
    )
    tracker.window = window
    // An unshown window is never key, so hover stays closed.
    #expect(!tracker.allowsHover)
    #expect(!tracker.recordMovement(to: CGPoint(x: 20, y: 10)))

    var state = WindowPointerState()
    func move(
      _ x: CGFloat,
      isKeyWindow: Bool = true,
      hasAttachedSheet: Bool = false,
      hasModalWindow: Bool = false,
    ) -> Bool {
      state.recordMovement(
        to: CGPoint(x: x, y: 10),
        isKeyWindow: isKeyWindow,
        hasAttachedSheet: hasAttachedSheet,
        hasModalWindow: hasModalWindow,
      )
    }

    // First sample seeds the parked pointer; a second distinct sample moves.
    #expect(!move(10))
    #expect(!move(10))
    #expect(move(24))

    // Each blocking condition suppresses movement and clears the seeded point.
    #expect(!move(40, hasAttachedSheet: true))
    #expect(state.location == nil)
    #expect(!move(50, hasModalWindow: true))
    #expect(!move(60, isKeyWindow: false))

    // Resuming seeds the post-modal position without jumping, then responds to the next real move.
    #expect(!move(60))
    #expect(move(72))

    // Resetting on window activation suppresses even a distinct post-activation sample until the
    // pointer moves again.
    state.reset()
    #expect(!move(96))
    #expect(move(108))
  }

  @Test func `Edit in Models carries the stored key prefix on first visit`() async {
    let settings = Shared(value: MiniWhisperSettings.defaults)
    let health = Shared(value: AppHealth())
    var state = SettingsWindowFeature.State(
      selection: .profiles,
      history: Shared(value: HistoryLog()),
      settings: settings,
      dictionary: Shared(value: .init()),
      health: health,
    )
    state.profiles.storedKeys = [Credential(.google): "AIzaSy"]
    let store = TestStore(initialState: state) { SettingsWindowFeature() }
    store.exhaustivity = .off(showSkippedAssertions: false)

    await store.send(.profiles(.keyTapped(Credential(.google))))
    await store.receive(.models(.editKeyTapped(Credential(.google))))

    #expect(store.state.selection == .models)
    #expect(store.state.models.keyEditor?.credential == Credential(.google))
    #expect(store.state.models.keyEditor?.storedPrefix == "AIzaSy")
    #expect(store.state.models.keyEditor?.hasStoredKey == true)
  }
}
