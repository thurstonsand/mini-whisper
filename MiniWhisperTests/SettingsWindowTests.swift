import AppKit
import AppSettings
@testable import MiniWhisper
import Testing

@MainActor struct SettingsWindowTests {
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
}
