import AppSettings
import ASREngine
import AudioCapture
import ComposableArchitecture
import Foundation
import History
import HotkeyListener
@testable import MiniWhisper
import ServiceManagement
import Testing

/// What the menu bar says about the app, and what it does about it.
@MainActor struct MenuTests {
  // MARK: The status line

  @Test func `the status line says what the app is doing, a download before any failure`() {
    let downloading = EngineReadiness.downloading(0.42)
    for (health, device, visible, spoken) in [
      (.healthy, "Shure MV7", "Ready · Parakeet v2 · Shure MV7", "Ready; Parakeet v2; Shure MV7"),
      (.healthy, nil, "Ready · Parakeet v2 · No input device",
       "Ready; Parakeet v2; No input device"),
      (.healthy { $0.micStatus = .denied }, "Mic", "Not ready · Mic", "Not ready; Mic"),
      (
        .healthy {
          $0.micStatus = .denied
          $0.engineReadiness = downloading
        }, "Mic", "Downloading Parakeet v2 · 42% · Mic", "Downloading Parakeet v2; 42%; Mic",
      ),
    ] as [(AppHealth, String?, String, String)] {
      let desk = Desk(health: health) {
        $0.audioCapture.currentInputDeviceName = { _ in device }
        $0.microphonePermission.status = { health.micStatus }
        $0.accessibilityPermission.hasPermission = { true }
      }
      desk.store.send(.menuWillOpen)
      #expect(desk.store.menuBar.statusText == visible)
      #expect(desk.store.menuBar.accessibilityStatusText == spoken)
    }
  }

  // MARK: Opening it

  /// The menu is built on the line after this action returns, so nothing may arrive later.
  @Test func `opening the menu notices a changed permission at once`() {
    let desk = Desk {
      $0.accessibilityPermission.hasPermission = { true }
      $0.microphonePermission.status = { .denied }
    }
    #expect(desk.store.menuBar.degradations.isEmpty)
    desk.store.send(.menuWillOpen)
    #expect(desk.store.menuBar.degradations == [.microphoneAccessDenied])
  }

  @Test(arguments: [AppFeature.Action.menuWillOpen, .applicationBecameActive])
  func `a grant made while the app ran starts the listener`(noticing: AppFeature.Action) async {
    let desk = Desk(health: .healthy {
      $0.hotkeyTap = .idle
      $0.accessibilityGranted = false
    }) {
      $0.accessibilityPermission.hasPermission = { true }
      $0.microphonePermission.status = { .granted }
      $0.launchAtLogin.isRegistered = { false }
      $0.hotkeyListener.events = { _ in
        AsyncStream { $0.yield(.monitoringStarted) }
      }
    }
    #expect(desk.store.health.degradations == [.accessibilityDenied])
    desk.store.send(noticing)
    await desk.until("the listener runs") { $0.store.health.hotkeyTap == .active }
    #expect(desk.store.health.degradations.isEmpty)
  }

  @Test func `a tap lost with its grant asks for the grant`() {
    let desk = Desk { $0.accessibilityPermission.hasPermission = { false } }
    desk.store.send(.hotkeyListenerEvent(.monitoringInterrupted(.invalidated)))
    #expect(desk.store.health.hotkeyTap == .idle)
    #expect(desk.store.health.degradations == [.accessibilityDenied])
    desk.store.send(.hotkeyListenerFinished)
    #expect(desk.store.health.degradations == [.accessibilityDenied])
  }

  // MARK: Repairs

  @Test(arguments: [
    (Degradation.accessibilityDenied, SystemSettingsPane.accessibility),
    (.microphoneAccessDenied, SystemSettingsPane.microphone),
  ]) func `a missing grant is repaired in System Settings`(
    problem: Degradation, pane: URL,
  ) async {
    let opened = Locked<[URL]>([])
    let desk = Desk(health: .healthy {
      $0.micStatus = .denied
      $0.accessibilityGranted = false
    }) {
      $0.workspace.open = { url in
        opened.withValue { $0.append(url) }
        throw WorkspaceError.openFailed(url)
      }
    }
    await desk.store.send(.repairRequested(problem)).finish()
    #expect(opened.value == [pane])
    #expect(desk.store.health.degradations == [.accessibilityDenied, .microphoneAccessDenied])
  }

  // MARK: The last transcript

  @Test func `Copy Last reaches this session's words, then History's newest, past the silent`(
  ) async {
    let silent = HistoryEntry(
      id: UUID(), createdAt: Date(timeIntervalSince1970: 40), targetApp: nil, original: nil,
      delivery: nil, audio: AudioMetadata(durationSeconds: 0.5, byteCount: 32044),
    )
    let desk = Desk(history: Shared(value: HistoryLog(entries: [silent, .entry("last launch")])))
    #expect(desk.store.menuBar.canCopyLastTranscript)
    await desk.store.send(.copyLastTranscript).finish()
    await desk.dictate("just now")
    await desk.until("it lands") { $0.pasted == ["just now"] }
    await desk.store.send(.copyLastTranscript).finish()
    #expect(desk.world.copied == ["last launch", "just now"])

    let empty = Desk()
    #expect(!empty.store.menuBar.canCopyLastTranscript)
    await empty.store.send(.copyLastTranscript).finish()
    #expect(empty.world.copied.isEmpty)
  }

  @Test func `a login item waiting for approval counts as on`() {
    let on = [SMAppService.Status.notRegistered, .enabled, .requiresApproval, .notFound]
      .filter(LaunchAtLoginClient.isRegistered)
    #expect(on == [.enabled, .requiresApproval])
  }
}
