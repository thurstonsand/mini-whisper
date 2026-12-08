import AppKit
import AppSettings
import ComposableArchitecture
import Metrics

@MainActor final class MenuBarController: NSObject, NSMenuDelegate {
  // MARK: Lifecycle

  init(store: StoreOf<AppFeature>, refreshesStateOnOpen: Bool = true) {
    self.store = store
    self.refreshesStateOnOpen = refreshesStateOnOpen
    settingsWindowController = SettingsWindowController(
      store: store.scope(state: \.settingsWindow, action: \.settingsWindow),
    )
    statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    super.init()

    statusItem.button?.setAccessibilityIdentifier(AccessibilityID.menuStatusItem)
    statusItem.button?.setAccessibilityLabel(Channel.name)
    statusItem.button?.setAccessibilityHelp("Open the \(Channel.name) menu")
    menu.autoenablesItems = false
    menu.appearance = NSApp.appearance
    menu.minimumWidth = DictionaryQuickAddView.width
    menu.delegate = self
    statusItem.menu = menu
    observeIcon()
    renderIcon(store.state.health.degradations.first)
  }

  // MARK: Internal

  func menuNeedsUpdate(_ menu: NSMenu) {
    if refreshesStateOnOpen {
      store.send(.menuWillOpen)
    }
    quickAddView.usesVocabulary = store.state.settings.activeProfile.usesVocabulary
    rebuild(menu, state: store.state.menuBar)
  }

  func menuDidClose(_: NSMenu) {
    quickAddView.collapse()
  }

  func presentAbout() {
    presentSettings(destination: .about)
  }

  func presentSettings(
    destination: SettingsDestination? = nil, initialFocus: SettingsWindowFocus? = nil,
  ) {
    settingsWindowController.present(destination: destination, initialFocus: initialFocus)
  }

  // MARK: Private

  /// Tinted rather than templated: the orange is the warning, so the menu must not recolour it.
  private static let warningImage: NSImage? = {
    let image = NSImage(
      systemSymbolName: "exclamationmark.triangle.fill", accessibilityDescription: "Warning",
    )?.withSymbolConfiguration(
      NSImage.SymbolConfiguration(paletteColors: [.textBackgroundColor, .systemOrange]),
    )
    image?.isTemplate = false
    return image
  }()

  private let store: StoreOf<AppFeature>
  private let statusItem: NSStatusItem
  private let refreshesStateOnOpen: Bool
  private let menu = NSMenu()
  private let settingsWindowController: SettingsWindowController
  private var renderedIcon: MenuBarIcon.Descriptor?
  private lazy var quickAddView = makeQuickAddView()
  private lazy var quickAddItem: NSMenuItem = {
    let item = NSMenuItem(title: "Add to Dictionary…", action: nil, keyEquivalent: "")
    item.view = quickAddView
    item.setAccessibilityIdentifier(AccessibilityID.menuQuickAdd)
    item.setAccessibilityLabel("Add to Dictionary…")
    return item
  }()

  /// Only the highest-priority degradation category is watched, and `renderIcon` drops a repeat of
  /// the descriptor it already drew — a download's progress does retrigger this, but it cannot
  /// repaint anything. Reading the menu's wording here would instead rebuild every string in a
  /// closed menu.
  private func observeIcon() {
    withObservationTracking {
      _ = self.store.state.health.degradations.first
    } onChange: { [weak self] in
      Task { @MainActor [weak self] in
        guard let self else {
          return
        }
        observeIcon()
        renderIcon(store.state.health.degradations.first)
      }
    }
  }

  private func renderIcon(_ primaryDegradation: Degradation?) {
    let descriptor = MenuBarIcon.Descriptor(
      channel: Channel.kind,
      degraded: MenuBarIcon.DegradedCategory(degradation: primaryDegradation),
    )
    guard descriptor != renderedIcon else {
      return
    }
    renderedIcon = descriptor
    statusItem.button?.image = MenuBarIcon.image(for: descriptor)
  }

  private func rebuild(_ menu: NSMenu, state: MenuBarViewState) {
    menu.removeAllItems()

    let status = NSMenuItem.sectionHeader(title: state.statusText)
    status.isEnabled = false
    status.setAccessibilityIdentifier(AccessibilityID.menuStatus)
    status.setAccessibilityLabel("Status")
    status.setAccessibilityValue(state.accessibilityStatusText)
    menu.addItem(status)

    for degradation in state.degradations {
      let presentation = degradation.presentation(for: store.health.engine)
      let repair = item(
        title: presentation.title, identifier: AccessibilityID.menuRepair(degradation),
        label: presentation.title, value: presentation.reason,
        action: #selector(repairDegradation),
      )
      repair.representedObject = degradation
      repair.image = MenuBarController.warningImage
      if #available(macOS 27, *) {
        repair.preferredImageVisibility = .visible
      }
      menu.addItem(repair)
    }

    menu.addItem(.separator())
    menu.addItem(
      item(
        title: "Copy Last Transcript", identifier: AccessibilityID.menuCopyLastTranscript,
        label: "Copy Last Transcript", action: #selector(copyLastTranscript),
        isEnabled: state.canCopyLastTranscript,
      ),
    )

    menu.addItem(quickAddItem)
    menu.addItem(exportMetricsItem())

    menu.addItem(.separator())
    let settingsItem = item(
      title: "Settings…", identifier: AccessibilityID.menuSettings,
      label: "Settings", action: #selector(showSettings),
    )
    settingsItem.keyEquivalent = ","
    settingsItem.keyEquivalentModifierMask = .command
    menu.addItem(settingsItem)
    menu.addItem(
      item(
        title: "About \(Channel.name)", identifier: AccessibilityID.menuAbout,
        label: "About \(Channel.name)", action: #selector(showAbout),
      ),
    )

    let quitItem = item(
      title: "Quit", identifier: AccessibilityID.menuQuit, label: "Quit \(Channel.name)",
      action: #selector(NSApplication.terminate(_:)),
    )
    quitItem.target = nil
    quitItem.keyEquivalent = "q"
    menu.addItem(quitItem)
  }

  private func makeQuickAddView() -> DictionaryQuickAddView {
    let view = DictionaryQuickAddView(frame: .zero)
    view.refuses = { [store] in
      store.state.settingsWindow.dictionary.refusalReason
    }
    view.submit = { [store] word, misspelling in
      store.send(
        .settingsWindow(.dictionary(.quickAddSubmitted(word: word, misspelling: misspelling))),
      )
    }
    return view
  }

  private func item(
    title: String, identifier: String, label: String, value: String? = nil, action: Selector?,
    isEnabled: Bool = true,
  ) -> NSMenuItem {
    let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
    item.target = self
    item.isEnabled = isEnabled
    item.setAccessibilityIdentifier(identifier)
    item.setAccessibilityLabel(label)
    item.setAccessibilityValue(value)
    return item
  }

  @objc private func repairDegradation(_ sender: NSMenuItem) {
    guard let degradation = sender.representedObject as? Degradation else {
      preconditionFailure("A repair row was built without the failure it repairs")
    }
    // Keys live in the Models pane, so the repair opens Models.
    if degradation == .engineKeyMissing || degradation == .cleanupKeyMissing {
      presentSettings(destination: .models)
      return
    }
    // A file's repair is two choices, and both live on the Settings pane's row.
    if degradation.unreadableFile != nil {
      presentSettings(destination: .settings)
      return
    }
    store.send(.repairRequested(degradation))
  }

  @objc private func copyLastTranscript() {
    store.send(.copyLastTranscript)
  }

  /// Each export lands in the app's Exports folder and opens in Finder.
  private func exportMetricsItem() -> NSMenuItem {
    let submenu = NSMenu()
    let choices: [(MetricsLog.ExportDetail, String)] = [
      (.anonymized, "Anonymized"),
      (.identified, "With Identifiers"),
      (.withTranscripts, "With Transcripts (Debugging)"),
    ]
    for (detail, title) in choices {
      let choice = item(
        title: title, identifier: AccessibilityID.menuExportMetrics(detail), label: title,
        action: #selector(exportMetrics),
      )
      choice.representedObject = detail.rawValue
      submenu.addItem(choice)
    }
    let parent = item(
      title: "Export Metrics", identifier: AccessibilityID.menuExportMetrics,
      label: "Export Metrics", action: nil,
    )
    parent.submenu = submenu
    return parent
  }

  @objc private func exportMetrics(_ sender: NSMenuItem) {
    guard let raw = sender.representedObject as? String,
          let detail = MetricsLog.ExportDetail(rawValue: raw)
    else {
      preconditionFailure("An export row was built without its detail")
    }
    store.send(.exportMetrics(detail))
  }

  @objc private func showSettings() {
    presentSettings()
  }

  @objc private func showAbout() {
    presentAbout()
  }
}
