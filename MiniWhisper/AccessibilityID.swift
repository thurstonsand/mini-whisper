import AppSettings
import Foundation
import Metrics
import ModelLibrary

private extension String {
  var accessibilitySlug: String {
    lowercased().map { $0.isLetter || $0.isNumber ? $0 : "-" }.reduce(into: "") {
      if $1 != "-" || !$0.hasSuffix("-") {
        $0.append($1)
      }
    }
  }
}

private extension Credential {
  var accessibilitySlug: String {
    switch service {
    case let .provider(provider):
      provider.rawValue
    case let .host(host):
      host.accessibilitySlug
    }
  }
}

// MARK: - AccessibilityID

enum AccessibilityID {
  // MARK: Internal

  static let menuStatusItem = "miniwhisper.menu.status-item"
  static let menuStatus = "miniwhisper.menu.status"
  static let menuCopyLastTranscript = "miniwhisper.menu.copy-last-transcript"
  static let menuExportMetrics = "miniwhisper.menu.export-metrics"
  static let menuQuickAdd = "miniwhisper.menu.quick-add"
  static let menuQuickAddHeader = "miniwhisper.menu.quick-add.header"
  static let menuQuickAddWord = "miniwhisper.menu.quick-add.word"
  static let menuQuickAddDisclosure = "miniwhisper.menu.quick-add.disclosure"
  static let menuQuickAddMisspelling = "miniwhisper.menu.quick-add.misspelling"
  static let menuQuickAddSubmit = "miniwhisper.menu.quick-add.submit"
  static let menuQuickAddRecognitionOff = "miniwhisper.menu.quick-add.recognition-off"
  static let menuQuickAddFailure = "miniwhisper.menu.quick-add.failure"
  static let menuSettings = "miniwhisper.menu.settings"
  static let menuAbout = "miniwhisper.menu.about"
  static let menuQuit = "miniwhisper.menu.quit"

  static let settingsWindow = "miniwhisper.settings.window"
  static let settingsSidebar = "miniwhisper.settings.sidebar"
  static let settingsSidebarSettings = "miniwhisper.settings.sidebar.settings"
  static let settingsSidebarHistory = "miniwhisper.settings.sidebar.history"
  static let settingsSidebarDictionary = "miniwhisper.settings.sidebar.dictionary"
  static let settingsSidebarProfiles = "miniwhisper.settings.sidebar.profiles"
  static let settingsSidebarModels = "miniwhisper.settings.sidebar.models"
  static let settingsSidebarChangelog = "miniwhisper.settings.sidebar.changelog"
  static let settingsSidebarAbout = "miniwhisper.settings.sidebar.about"
  static let settingsShortcutRow = "miniwhisper.settings.shortcut.activate"
  static let settingsShortcutRowState = "miniwhisper.settings.shortcut.activate.state"
  static let settingsPasteLastShortcutRow = "miniwhisper.settings.shortcut.paste-last"
  static let settingsPasteLastShortcutRowState = "miniwhisper.settings.shortcut.paste-last.state"
  static let settingsShortcutSet = "miniwhisper.settings.shortcut.set"
  static let settingsShortcutMenu = "miniwhisper.settings.shortcut.menu"
  static let settingsShortcutRecording = "miniwhisper.settings.shortcut.recording"
  static let settingsShortcutRecordingError = "miniwhisper.settings.shortcut.recording.error"
  static let settingsPasteLastShortcutSet = "miniwhisper.settings.shortcut.paste-last.set"
  static let settingsPasteLastShortcutMenu = "miniwhisper.settings.shortcut.paste-last.menu"
  static let settingsPasteLastShortcutRecording = "miniwhisper.settings.shortcut.paste-last.recording"
  static let settingsPasteLastShortcutRecordingError =
    "miniwhisper.settings.shortcut.paste-last.recording.error"
  static let settingsMicrophoneRow = "miniwhisper.settings.microphone"
  static let settingsMicrophoneRowState = "miniwhisper.settings.microphone.state"
  static let settingsMicrophonePicker = "miniwhisper.settings.microphone.picker"
  static let settingsMicrophoneLevel = "miniwhisper.settings.microphone.level"
  static let settingsMicrophoneUnavailable = "miniwhisper.settings.microphone.unavailable"
  static let settingsSoundPlayback = "miniwhisper.settings.sound.playback"
  static let settingsSoundRow = "miniwhisper.settings.sound"
  static let settingsSoundRowState = "miniwhisper.settings.sound.state"
  static let settingsSoundPicker = "miniwhisper.settings.sound.picker"
  static let settingsSoundPickerState = "miniwhisper.settings.sound.picker.state"
  static let settingsSoundPreview = "miniwhisper.settings.sound.preview"
  static let settingsLaunchAtLogin = "miniwhisper.settings.launch-at-login"
  static let settingsLaunchAtLoginState = "miniwhisper.settings.launch-at-login.state"
  /// A switch spends its own accessibility value on being on or off, so the one row whose ring
  /// does not hug its control has to report the ring somewhere else.
  static let settingsLaunchAtLoginRing = "miniwhisper.settings.launch-at-login.ring"
  static let historyStorage = "miniwhisper.history.storage"
  static let historyStoragePopover = "miniwhisper.history.storage.popover"
  static let profilesPicker = "miniwhisper.profiles.picker"
  static let profilesAdvanced = "miniwhisper.profiles.advanced"
  static let profilesEngine = "miniwhisper.profiles.engine"
  static let profilesEnginePicker = "miniwhisper.profiles.engine.picker"
  static let profilesEngineKeyValue = "miniwhisper.profiles.engineKey.value"
  static let profilesEngineKeyEdit = "miniwhisper.profiles.engineKey.edit"
  static let profilesApiKeyValue = "miniwhisper.profiles.apiKey.value"
  static let profilesApiKeyEdit = "miniwhisper.profiles.apiKey.edit"
  static let profilesKeyRejection = "miniwhisper.profiles.key-rejection"
  static let profilesLocalCleanup = "miniwhisper.profiles.local-cleanup"
  static let profilesEnabled = "miniwhisper.profiles.enabled"
  static let profilesEnabledRing = "miniwhisper.profiles.enabled.ring"
  static let profilesBoostsVocabulary = "miniwhisper.profiles.boosts-vocabulary"
  static let profilesBoostWarning = "miniwhisper.profiles.boosts-vocabulary.warning"
  static let profilesTimeout = "miniwhisper.profiles.timeout"
  static let profilesReasoning = "miniwhisper.profiles.reasoning"
  static let profilesModel = "miniwhisper.profiles.model"
  static let profilesModelListing = "miniwhisper.profiles.model.listing"
  static let profilesLoadModels = "miniwhisper.profiles.model.load"
  static let profilesCustomModel = "miniwhisper.profiles.model.custom"
  static let profilesSetUp = "miniwhisper.profiles.set-up"
  static let profilesCancel = "miniwhisper.profiles.cancel"
  static let profilesSave = "miniwhisper.profiles.save"
  static let profilesChecking = "miniwhisper.profiles.checking"
  static let profilesFailure = "miniwhisper.profiles.failure"
  static let profilesInstructions = "miniwhisper.profiles.instructions"
  static let profilesExpandedContext = "miniwhisper.profiles.expanded-context"
  static let profilesExpandedContextInfo = "miniwhisper.profiles.expanded-context.info"
  static let profilesGrantScreenRecording = "miniwhisper.profiles.expanded-context.grant"
  static let profilesEditing = "miniwhisper.profiles.editing"
  static let modelsFailure = "miniwhisper.models.failure"
  static let keyEditorField = "miniwhisper.key-editor.field"
  static let keyEditorFailure = "miniwhisper.key-editor.failure"
  static let keyEditorChecking = "miniwhisper.key-editor.checking"
  static let keyEditorSave = "miniwhisper.key-editor.save"
  static let keyEditorCancel = "miniwhisper.key-editor.cancel"
  static let keyEditorRemove = "miniwhisper.key-editor.remove"
  static let dictionaryAdd = "miniwhisper.dictionary.add"
  static let dictionaryEntryType = "miniwhisper.dictionary.entry-type"
  static let dictionaryText = "miniwhisper.dictionary.text"
  static let dictionaryMisspelling = "miniwhisper.dictionary.misspelling"
  static let dictionarySave = "miniwhisper.dictionary.save"

  static let changelogContent = "miniwhisper.changelog.content"
  static let aboutContent = "miniwhisper.about.content"
  static let aboutIcon = "miniwhisper.about.icon"
  static let aboutAppName = "miniwhisper.about.app-name"
  static let aboutVersion = "miniwhisper.about.version"
  static let aboutAttribution = "miniwhisper.about.attribution"
  static let aboutModelLink = "miniwhisper.about.model-link"
  static let aboutFluidAudioAttribution = "miniwhisper.about.fluid-audio-attribution"
  static let aboutFluidAudioLink = "miniwhisper.about.fluid-audio-link"
  static let aboutCohereAttribution = "miniwhisper.about.cohere-attribution"
  static let aboutCohereLink = "miniwhisper.about.cohere-link"
  static let aboutTranscribeCppAttribution = "miniwhisper.about.transcribe-cpp-attribution"
  static let aboutTranscribeCppLink = "miniwhisper.about.transcribe-cpp-link"
  static let aboutS1MiniAttribution = "miniwhisper.about.s1-mini-attribution"
  static let aboutS1MiniLink = "miniwhisper.about.s1-mini-link"
  static let aboutLlamaAttribution = "miniwhisper.about.llama-attribution"
  static let aboutLlamaLink = "miniwhisper.about.llama-link"

  static let onboardingWindow = "miniwhisper.onboarding.window"
  static let onboardingWelcome = "miniwhisper.onboarding.welcome"
  static let onboardingWelcomeTitle = "miniwhisper.onboarding.welcome.title"
  static let onboardingWelcomeSummary = "miniwhisper.onboarding.welcome.summary"
  static let onboardingWelcomeModelInfo = "miniwhisper.onboarding.welcome.model-info"
  static let onboardingDownloadModel = "miniwhisper.onboarding.download-model"
  static let onboardingWelcomeFailure = "miniwhisper.onboarding.welcome.failure"

  static let onboardingRail = "miniwhisper.onboarding.rail"
  static let onboardingRailBrand = "miniwhisper.onboarding.rail.brand"
  static let onboardingRailTagline = "miniwhisper.onboarding.rail.tagline"
  static let onboardingRailKeys = "miniwhisper.onboarding.rail.keys"
  static let onboardingRailPermissions = "miniwhisper.onboarding.rail.permissions"
  static let onboardingRailShortcut = "miniwhisper.onboarding.rail.shortcut"
  static let onboardingRailModel = "miniwhisper.onboarding.rail.model"
  static let onboardingRailTryIt = "miniwhisper.onboarding.rail.try-it"

  static let onboardingKeys = "miniwhisper.onboarding.keys"
  static let onboardingKeysTitle = "miniwhisper.onboarding.keys.title"
  static let onboardingKeysSummary = "miniwhisper.onboarding.keys.summary"
  static let onboardingKeysUseCustom = "miniwhisper.onboarding.keys.use-custom"
  static let onboardingKeysContinue = "miniwhisper.onboarding.keys.continue"

  static let onboardingPermissions = "miniwhisper.onboarding.permissions"
  static let onboardingPermissionsTitle = "miniwhisper.onboarding.permissions.title"
  static let onboardingPermissionsSummary = "miniwhisper.onboarding.permissions.summary"
  static let onboardingPermissionMicrophone = "miniwhisper.onboarding.permission.microphone"
  static let onboardingPermissionMicrophoneStatus =
    "miniwhisper.onboarding.permission.microphone.status"
  static let onboardingPermissionMicrophoneAction =
    "miniwhisper.onboarding.permission.microphone.action"
  static let onboardingPermissionAccessibility = "miniwhisper.onboarding.permission.accessibility"
  static let onboardingPermissionAccessibilityStatus =
    "miniwhisper.onboarding.permission.accessibility.status"
  static let onboardingPermissionAccessibilityAction =
    "miniwhisper.onboarding.permission.accessibility.action"
  static let onboardingPermissionScreenRecording =
    "miniwhisper.onboarding.permission.screen-recording"
  static let onboardingPermissionScreenRecordingStatus =
    "miniwhisper.onboarding.permission.screen-recording.status"
  static let onboardingPermissionScreenRecordingAction =
    "miniwhisper.onboarding.permission.screen-recording.action"
  static let onboardingPermissionsGuidance = "miniwhisper.onboarding.permissions.guidance"
  static let onboardingPermissionsContinue = "miniwhisper.onboarding.permissions.continue"

  static let onboardingShortcut = "miniwhisper.onboarding.shortcut"
  static let onboardingShortcutTitle = "miniwhisper.onboarding.shortcut.title"
  static let onboardingShortcutSummary = "miniwhisper.onboarding.shortcut.summary"
  static let onboardingShortcutBinding = "miniwhisper.onboarding.shortcut.binding"
  static let onboardingShortcutBindingRing = "miniwhisper.onboarding.shortcut.binding.state"
  static let onboardingShortcutCaption = "miniwhisper.onboarding.shortcut.caption"
  static let onboardingShortcutError = "miniwhisper.onboarding.shortcut.error"
  static let onboardingShortcutContinue = "miniwhisper.onboarding.shortcut.continue"

  static let onboardingModel = "miniwhisper.onboarding.model"
  static let onboardingModelTitle = "miniwhisper.onboarding.model.title"
  static let onboardingModelSummary = "miniwhisper.onboarding.model.summary"
  static let onboardingModelStatus = "miniwhisper.onboarding.model.status"
  static let onboardingModelProgress = "miniwhisper.onboarding.model-progress"
  static let onboardingModelRetry = "miniwhisper.onboarding.model.retry"
  static let onboardingModelContinue = "miniwhisper.onboarding.model.continue"

  static let onboardingTryIt = "miniwhisper.onboarding.try-it"
  static let onboardingTryItTitle = "miniwhisper.onboarding.try-it.title"
  static let onboardingTryItInstructions = "miniwhisper.onboarding.try-it.instructions"
  static let onboardingTryItAvailability = "miniwhisper.onboarding.try-it.availability"
  static let onboardingTryItText = "miniwhisper.onboarding.try-it.text"
  static let onboardingTryItQuote = "miniwhisper.onboarding.try-it.quote"
  static let onboardingTryItCompletion = "miniwhisper.onboarding.try-it.completion"
  static let onboardingTryItCompletionSummary = "miniwhisper.onboarding.try-it.completion-summary"
  static let onboardingTryItGuidance = "miniwhisper.onboarding.try-it.guidance"
  static let onboardingTryItSkip = "miniwhisper.onboarding.try-it.skip"
  static let onboardingTryItSkipRing = "miniwhisper.onboarding.try-it.skip.state"

  static let onboardingReady = "miniwhisper.onboarding.ready"
  static let onboardingReadyTitle = "miniwhisper.onboarding.ready.title"
  static let onboardingReadySummary = "miniwhisper.onboarding.ready.summary"
  static let onboardingReadyTranscript = "miniwhisper.onboarding.ready.transcript"
  static let onboardingReadyFinish = "miniwhisper.onboarding.ready.finish"
  static let onboardingFailure = "miniwhisper.onboarding.failure"

  static let pill = "miniwhisper.pill"
  static let pillPhase = "miniwhisper.pill.phase"
  static let pillCaptureStatus = "miniwhisper.pill.capture-status"
  static let pillInputDevice = "miniwhisper.pill.input-device"
  static let pillAudioLevel = "miniwhisper.pill.audio-level"
  static let pillNotice = "miniwhisper.pill.notice"
  static let pillSkipAffordance = "miniwhisper.pill.skip-affordance"
  static let pillDestination = "miniwhisper.pill.destination"
  static let pillSubmits = "miniwhisper.pill.submits"

  static let settingsEngineStatus = "miniwhisper.settings.engine-status"

  static func menuExportMetrics(_ detail: MetricsLog.ExportDetail) -> String {
    "miniwhisper.menu.export-metrics.\(detail.rawValue)"
  }

  static func onboardingKeyField(_ credential: Credential) -> String {
    "miniwhisper.onboarding.keys.\(credential.accessibilitySlug)"
  }

  static func onboardingKeyLink(_ credential: Credential) -> String {
    "miniwhisper.onboarding.keys.\(credential.accessibilitySlug).link"
  }

  static func onboardingModelPart(_ asset: ModelAsset) -> String {
    "miniwhisper.onboarding.model.part.\(asset.rawValue)"
  }

  static func menuRepair(_ degradation: Degradation) -> String {
    "miniwhisper.menu.repair.\(degradation.rawValue)"
  }

  static func profilesRowState(_ row: ProfilesFeature.Row) -> String {
    "miniwhisper.profiles.row.\(row).state"
  }

  /// A field's resting value, Edit button, reset icon, or text field in edit mode, by kind.
  static func profilesValue(_ field: ProfilesFeature.Field) -> String {
    "miniwhisper.profiles.\(field).value"
  }

  static func profilesEdit(_ field: ProfilesFeature.Field) -> String {
    "miniwhisper.profiles.\(field).edit"
  }

  static func profilesReset(_ field: ProfilesFeature.Field) -> String {
    "miniwhisper.profiles.\(field).reset"
  }

  static func profilesField(_ field: ProfilesFeature.Field) -> String {
    "miniwhisper.profiles.\(field).field"
  }

  static func modelsCard(_ id: ProfileID) -> String {
    "miniwhisper.models.card.\(id.rawValue)"
  }

  static func modelsComponent(_ component: ModelsFeature.Component) -> String {
    switch component {
    case let .asset(asset):
      "miniwhisper.models.component.\(asset.rawValue)"
    case let .service(credential):
      "miniwhisper.models.component.service.\(credential.accessibilitySlug)"
    }
  }

  static func modelsServiceKey(_ credential: Credential) -> String {
    "miniwhisper.models.service.\(credential.accessibilitySlug).key"
  }

  static func modelsServiceValue(_ credential: Credential) -> String {
    "miniwhisper.models.service.\(credential.accessibilitySlug).value"
  }

  static func modelsServiceRejection(_ credential: Credential) -> String {
    "miniwhisper.models.service.\(credential.accessibilitySlug).rejection"
  }

  static func modelsAssetState(_ asset: ModelAsset) -> String {
    "miniwhisper.models.asset.\(asset.rawValue).state"
  }

  static func modelsAssetDownload(_ asset: ModelAsset) -> String {
    "miniwhisper.models.asset.\(asset.rawValue).download"
  }

  static func modelsAssetDelete(_ asset: ModelAsset) -> String {
    "miniwhisper.models.asset.\(asset.rawValue).delete"
  }

  static func profilesCard(_ id: ProfileID) -> String {
    "miniwhisper.profiles.card.\(id.rawValue)"
  }

  static func settingsRepairRow(_ degradation: Degradation) -> String {
    "miniwhisper.settings.repair.\(degradation.rawValue)"
  }

  static func settingsRepairAction(_ degradation: Degradation) -> String {
    "\(settingsRepairRow(degradation)).action"
  }

  static func settingsRepairReveal(_ degradation: Degradation) -> String {
    "\(settingsRepairRow(degradation)).reveal"
  }

  static func settingsRepairReset(_ degradation: Degradation) -> String {
    "\(settingsRepairRow(degradation)).reset"
  }

  static func settingsShortcutBinding(_ index: Int) -> String {
    "miniwhisper.settings.shortcut.binding.\(index)"
  }

  static func settingsPasteLastShortcutBinding(_ index: Int) -> String {
    "miniwhisper.settings.shortcut.paste-last.binding.\(index)"
  }

  static func historyRow(_ id: UUID) -> String {
    "miniwhisper.history.row.\(id.uuidString)"
  }

  static func historyRowState(_ id: UUID) -> String {
    "miniwhisper.history.row.\(id.uuidString).state"
  }

  static func historyCopied(_ id: UUID) -> String {
    "miniwhisper.history.copied.\(id.uuidString)"
  }

  static func historyCleaned(_ id: UUID) -> String {
    "miniwhisper.history.cleaned.\(id.uuidString)"
  }

  static func dictionaryRow(_ id: DictionaryFeature.EntryID) -> String {
    "miniwhisper.dictionary.row.\(dictionaryEntryComponent(id))"
  }

  static func dictionaryRowState(_ id: DictionaryFeature.EntryID) -> String {
    "\(dictionaryRow(id)).state"
  }

  static func dictionaryDelete(_ id: DictionaryFeature.EntryID) -> String {
    "\(dictionaryRow(id)).delete"
  }

  // MARK: Private

  private static func dictionaryEntryComponent(_ id: DictionaryFeature.EntryID) -> String {
    switch id {
    case let .vocabulary(text):
      "vocabulary.\(text.accessibilitySlug)"
    case let .correction(misspelling):
      "correction.\(misspelling.accessibilitySlug)"
    }
  }
}
