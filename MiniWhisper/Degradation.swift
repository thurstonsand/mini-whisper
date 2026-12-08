import AppSettings
import ASREngine
import AudioCapture
import Foundation
import ModelLibrary

// MARK: - HotkeyTapStatus

enum HotkeyTapStatus: Equatable {
  /// Not listening, and not wrong: nothing has started yet, no shortcut is bound, or the grant
  /// the tap needs is missing. `AppHealth` is what says which.
  case idle
  case starting
  case active
  case dead
}

// MARK: - AppHealth

struct AppHealth: Equatable {
  // MARK: Lifecycle

  init(
    hotkeyTap: HotkeyTapStatus = .idle, micStatus: MicPermissionStatus = .undetermined,
    accessibilityGranted: Bool = false, engine: SpeechEngine = .parakeet,
    engineReadiness: EngineReadiness = .modelMissing,
  ) {
    self.hotkeyTap = hotkeyTap
    self.micStatus = micStatus
    self.accessibilityGranted = accessibilityGranted
    self.engine = engine
    readinessByEngine = [engine: engineReadiness]
  }

  // MARK: Internal

  var hotkeyTap: HotkeyTapStatus
  var micStatus: MicPermissionStatus
  var accessibilityGranted: Bool
  /// The active profile's engine: the one a dictation would reach, and the only one whose
  /// readiness can degrade the app.
  var engine: SpeechEngine
  /// Every engine's last known readiness. A download keeps reporting after its profile is
  /// switched away from, and that report belongs to its own engine, not to whichever is active.
  var readinessByEngine: [SpeechEngine: EngineReadiness]
  /// The cleanup key a factory profile was chosen without. A factory profile promises its
  /// cleanup, so it does not dictate raw in the meantime.
  var missingCleanupKey: CredentialProvider?
  /// Files that failed to load at launch and have been left as they are, waiting on the user.
  var unreadableFiles: Set<StoredFile> = []
  /// Keys an endpoint refused on a real request. Said beside the key, not as a degradation: the
  /// dictation still delivered, just uncleaned.
  var rejectedKeys: Set<Credential> = []

  var engineReadiness: EngineReadiness {
    get { readinessByEngine[engine] ?? .modelMissing }
    set { readinessByEngine[engine] = newValue }
  }

  var engineStatusText: String {
    engineReadiness.statusText(engine)
  }

  var degradations: [Degradation] {
    var degradations: [Degradation] = []
    if !accessibilityGranted {
      degradations.append(.accessibilityDenied)
    }
    switch micStatus {
    // `.undetermined` is not a failure, because nothing has asked yet. Capture asks on its way to
    // the microphone, so a dictation attempted without the grant raises the prompt rather than
    // finding a dead end — which is what makes leaving onboarding early survivable.
    case .denied,
         .restricted,
         .unknown:
      degradations.append(.microphoneAccessDenied)
    case .granted,
         .undetermined:
      break
    }
    // One Accessibility grant runs the hotkey tap and the paste, so a revoked grant is already
    // reported above, and it outranks the dead tap it caused: restarting a listener that macOS
    // will not let hear anything is a repair that can only fail.
    if accessibilityGranted, hotkeyTap == .dead {
      degradations.insert(.hotkeyTapDead, at: 0)
    }
    switch engineReadiness {
    case .modelMissing:
      degradations.append(!engine.isHosted ? .modelMissing : .gateMissing)
    case .failed:
      degradations.append(.modelSetupFailed)
    case .credentialMissing:
      degradations.append(.engineKeyMissing)
    case .downloading,
         .compiling,
         .prewarming,
         .ready:
      break
    }
    if missingCleanupKey != nil {
      degradations.append(.cleanupKeyMissing)
    }
    if unreadableFiles.contains(.settings) {
      degradations.append(.settingsFileUnreadable)
    }
    if unreadableFiles.contains(.history) {
      degradations.append(.historyFileUnreadable)
    }
    return degradations
  }

  var isDegraded: Bool {
    !degradations.isEmpty
  }
}

// MARK: - Degradation

/// The raw value is the identifier fragment both surfaces address a row by, so a failure is named
/// once rather than once per screen it can appear on.
enum Degradation: String, Hashable {
  case hotkeyTapDead = "hotkey-listening"
  case microphoneAccessDenied = "microphone"
  case accessibilityDenied = "accessibility"
  case modelMissing = "model-missing"
  case gateMissing = "gate-missing"
  case modelSetupFailed = "model-setup-failed"
  case engineKeyMissing = "engine-key"
  case cleanupKeyMissing = "cleanup-key"
  case settingsFileUnreadable = "settings-file"
  case historyFileUnreadable = "history-file"

  // MARK: Internal

  struct Presentation: Equatable {
    let title: String
    let reason: String
  }

  /// The file a degradation is about, when the repair is the user's call on it rather than a fix.
  var unreadableFile: StoredFile? {
    switch self {
    case .settingsFileUnreadable:
      .settings
    case .historyFileUnreadable:
      .history
    default:
      nil
    }
  }

  func presentation(for engine: SpeechEngine) -> Presentation {
    switch self {
    case .hotkeyTapDead:
      Presentation(
        title: "Restart Hotkey Listening",
        reason: "Required to listen for your shortcut",
      )
    case .microphoneAccessDenied:
      Presentation(title: "Grant Microphone Access…", reason: "Required to record audio")
    case .accessibilityDenied:
      Presentation(
        title: "Grant Accessibility Access…",
        reason: "Required to start dictation and paste text",
      )
    case .modelMissing:
      Presentation(
        title: engine == .parakeet
          ? "Download & Prepare Parakeet v2"
          : "Download \(engine.assets.first(where: { $0 != .gate })?.name ?? engine.name)",
        reason: "Required to transcribe speech",
      )
    case .gateMissing:
      Presentation(
        title: "Download the Speech Gate", reason: "Required to check for speech on this Mac",
      )
    case .modelSetupFailed:
      Presentation(
        title: "Retry Speech Setup", reason: "Required to transcribe speech",
      )
    case .engineKeyMissing:
      Presentation(
        title: "Add an ElevenLabs Key…", reason: "Required to transcribe speech",
      )
    case .cleanupKeyMissing:
      Presentation(
        title: "Add Your API Key…", reason: "Required to clean up dictation",
      )
    case .settingsFileUnreadable:
      Presentation(
        title: "Review settings.json…", reason: "Settings file couldn’t be read",
      )
    case .historyFileUnreadable:
      Presentation(
        title: "Review history.json…", reason: "History file couldn’t be read",
      )
    }
  }
}

// MARK: - StoredFile

/// A file that holds user data and can fail to load. One that does is left exactly as it is: the
/// user decides whether to repair it by hand or start over.
enum StoredFile: String, Hashable {
  case settings
  case history

  // MARK: Internal

  var url: URL {
    switch self {
    case .settings:
      Channel.settingsFile
    case .history:
      Channel.historyFile
    }
  }

  var name: String {
    url.lastPathComponent
  }

  var resetConsequence: String {
    switch self {
    case .settings:
      "Every setting returns to its default."
    case .history:
      "History starts over, empty."
    }
  }
}

// MARK: - EngineReadiness Presentation

extension EngineReadiness {
  func statusText(_ engine: SpeechEngine) -> String {
    let name = engine.shortName
    return switch self {
    case .ready:
      "Ready · \(name)"
    case let .downloading(fraction):
      "Downloading \(!engine.isHosted ? name : "speech gate") · \(DownloadProgress.percentage(fraction))"
    case .compiling:
      "Compiling \(name)"
    case .prewarming:
      "Prewarming \(name)"
    case .modelMissing:
      "Speech model not installed"
    case .credentialMissing:
      "\(name) needs a key"
    case .failed:
      "Speech model setup failed"
    }
  }

  var isInstallable: Bool {
    switch self {
    case .modelMissing,
         .failed:
      true
    case .downloading,
         .compiling,
         .prewarming,
         .credentialMissing,
         .ready:
      false
    }
  }
}

// MARK: - SystemSettingsPane

enum SystemSettingsPane {
  static let microphone = URL(
    string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone",
  )!
  static let accessibility = URL(
    string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility",
  )!
  static let screenRecording = URL(
    string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture",
  )!
}

extension SpeechEngine {
  /// The name a one-line status has room for.
  var shortName: String {
    switch self {
    case .parakeet:
      "Parakeet v2"
    case .cohere:
      "Cohere Transcribe"
    case .scribe:
      "Scribe v2"
    }
  }
}
