import ComposableArchitecture
import SwiftUI

// MARK: - SettingsWindowView

struct SettingsWindowView: View {
  // MARK: Internal

  let store: StoreOf<SettingsWindowFeature>

  var initialFocus: SettingsWindowFocus?

  var body: some View {
    NavigationSplitView {
      List(selection: selection) {
        destinationRow(.settings)
        Section {
          destinationRow(.history)
          destinationRow(.dictionary)
          destinationRow(.profiles)
          destinationRow(.models)
        }
        Section {
          destinationRow(.changelog)
          destinationRow(.about)
        }
      }
      .navigationSplitViewColumnWidth(min: 160, ideal: 176, max: 220)
      .scrollBounceBehavior(.basedOnSize)
      .focused($focusedColumn, equals: .sidebar)
      .windowKeys(store: store, sidebarKeys) {
        store.interaction.focus == .sidebar
      }
      .windowPointerMovement(store: store)
      .toolbar(removing: .sidebarToggle)
      .accessibilityIdentifier(AccessibilityID.settingsSidebar)
      .accessibilityLabel("Settings sections")
      .accessibilityValue(focusedColumn == .sidebar ? "Focused" : "Not focused")
    } detail: {
      DeckLayout {
        ForEach(SettingsDestination.allCases) { destination in
          if destination == store.selection || visitedDestinations.contains(destination) {
            let isSelected = destination == store.selection
            StablePane(destination: destination, store: store)
              .equatable()
              .opacity(isSelected ? 1 : 0)
              .allowsHitTesting(isSelected)
              .accessibilityHidden(!isSelected)
              .zIndex(isSelected ? 1 : 0)
          }
        }
      }
      .background {
        if store.selection == .history {
          HistorySearchBridge(store: store, searchFocus: $isHistorySearchFocused)
        }
      }
      .navigationTitle(store.selection.rawValue)
      .toolbar {
        if store.selection == .history {
          ToolbarItem {
            HistoryStorageToolbarButton(store: store)
          }
        }
        if store.selection == .dictionary {
          DictionaryToolbarItems(store: store)
        }
      }
      .focusable()
      .focusEffectDisabled()
      .focused($focusedColumn, equals: .detail)
      .windowKeys(store: store, detailKeys) {
        store.interaction.focus == .detail
      }
      .modifier(
        HistorySearchFocus(
          store: store, isSearchFocused: $isHistorySearchFocused,
          focusedColumn: $focusedColumn,
        ),
      )
    }
    .ignoresSafeArea(.container, edges: .top)
    .toolbarVisibility(.visible, for: .windowToolbar)
    // The keeper item that holds the toolbar alive must not share the trailing glass capsule
    // with a pane's real buttons — a zero-size sibling still widens the capsule and pushes the
    // neighbouring glyph off-centre. `.navigation` keeps it in the leading group, alone.
    .toolbar {
      ToolbarItem(placement: .navigation) {
        Color.clear.frame(width: 0, height: 0)
      }
    }
    .background {
      WindowKeyFocus(
        onWindowChanged: { pointerTracker.window = $0 },
        onWindowKey: {
          pointerTracker.reset()
          applyInitialFocus()
        },
      )
      .frame(width: 0, height: 0)
    }
    .environment(pointerTracker)
    .onAppear {
      visitedDestinations.insert(store.selection)
      activatePane(store.selection)
    }
    .onChange(of: store.selection) { previous, current in
      visitedDestinations.insert(current)
      deactivatePane(previous)
      activatePane(current)
    }
    .onDisappear { deactivatePane(store.selection) }
    .onChange(of: focusedColumn) { _, focus in synchronizeFocus(focus) }
    // The other half of the mirror: a hover moves focus in the store, and @FocusState is the only
    // thing that can make it real. Assigning a value it already holds ends the round trip.
    .onChange(of: store.interaction.focus) { _, focus in focusedColumn = focus }
    // A field the user has left hands the column back, or the pane's grammar has nothing
    // listening for the next key.
    .onChange(of: isEditingText) { _, isEditing in
      guard !isEditing else {
        return
      }
      focusedColumn = store.interaction.focus ?? .detail
    }
  }

  // MARK: Private

  @FocusState private var focusedColumn: SettingsWindowFocus?
  @FocusState private var isHistorySearchFocused: Bool
  @State private var hasAppliedInitialFocus = false
  @State private var pointerTracker = WindowPointerTracker()
  @State private var visitedDestinations: Set<SettingsDestination> = []

  /// `List` selection is optional and the window's never is, so this is the only place the two
  /// shapes meet: a deselection is simply not a destination change.
  private var selection: Binding<SettingsDestination?> {
    Binding(
      get: { store.selection },
      set: { destination in
        guard let destination else {
          return
        }
        store.send(.selectionChanged(destination))
      },
    )
  }

  private var sidebarKeys: WindowKeyActions {
    WindowKeyActions(
      // The sidebar is the leftmost column, so "left" has nowhere to go — but it must still be
      // claimed. An unclaimed letter falls through to the List, which type-selects on it, and
      // "h" is the first letter of History: the grammar's own move for "go left" would jump the
      // user to a different pane. Every key the grammar names is consumed wherever the grammar
      // is active, including where the answer is to do nothing.
      left: {},
      down: { moveDestination(by: 1) },
      up: { moveDestination(by: -1) },
      right: { setFocus(.detail) },
      press: { setFocus(.detail) },
    )
  }

  /// The detail column's whole keymap, one destination per arm. Panes own meaning; the window owns
  /// recognition, so a new pane is a new arm here rather than an edit in five key handlers.
  private var detailKeys: WindowKeyActions {
    switch store.selection {
    case .settings:
      WindowKeyActions(
        left: {
          // Ascending is the window's move: focus may only be driven by @FocusState, so the edge
          // is read here before the pane is told to step off it.
          let ascends = store.settingsPane.cursor.target == 0
          store.send(.settingsPane(.leftPressed))
          if ascends {
            setFocus(.sidebar)
          }
        },
        down: { store.send(.settingsPane(.rowMoved(.next))) },
        up: { store.send(.settingsPane(.rowMoved(.previous))) },
        right: { store.send(.settingsPane(.rightPressed)) },
        press: { store.send(.settingsPane(.pressRequested)) },
        escape: cancelSettingsRecording,
      )
    case .history:
      WindowKeyActions(
        left: { setFocus(.sidebar) },
        down: { store.send(.history(.cursorMoved(.next))) },
        up: { store.send(.history(.cursorMoved(.previous))) },
        right: { store.send(.history(.copyRequested)) },
        press: { store.send(.history(.copyRequested)) },
        search: isHistorySearchFocused ? nil : { isHistorySearchFocused = true },
        escape: dismissStoragePopover,
        reveal: { isHeld in store.send(.history(.revealChanged(isHeld))) },
      )
    case .dictionary:
      WindowKeyActions(
        left: { setFocus(.sidebar) },
        down: { store.send(.dictionary(.cursorMoved(.next))) },
        up: { store.send(.dictionary(.cursorMoved(.previous))) },
        right: { editDictionaryCursor() },
        press: { editDictionaryCursor() },
        add: { store.send(.dictionary(.addShortcutPressed)) },
        delete: { store.send(.dictionary(.cursorDeleteShortcutPressed)) },
      )
    case .profiles:
      isEditingText ? WindowKeyActions() : WindowKeyActions(
        left: {
          let ascends = store.profiles.cursor.target == 0
          store.send(.profiles(.leftPressed))
          if ascends {
            setFocus(.sidebar)
          }
        },
        down: { store.send(.profiles(.rowMoved(.next))) },
        up: { store.send(.profiles(.rowMoved(.previous))) },
        right: { store.send(.profiles(.rightPressed)) },
        press: { store.send(.profiles(.pressRequested)) },
      )
    case .models:
      WindowKeyActions(
        left: { setFocus(.sidebar) },
        down: { store.send(.models(.rowMoved(.next))) },
        up: { store.send(.models(.rowMoved(.previous))) },
        right: { store.send(.models(.pressRequested)) },
        press: { store.send(.models(.pressRequested)) },
        escape: { store.send(.models(.previewCleared)) },
      )
    case .changelog,
         .about:
      WindowKeyActions(left: { setFocus(.sidebar) })
    }
  }

  private var dismissStoragePopover: (() -> Void)? {
    guard store.history.isStoragePresented else {
      return nil
    }
    return { store.send(.history(.storagePresentationChanged(false))) }
  }

  private var cancelSettingsRecording: (() -> Void)? {
    let recordingCommands = store.settingsPane
      .bindingEditors
      .filter(\.isRecording)
      .map(\.command)
    guard !recordingCommands.isEmpty else {
      return nil
    }
    return {
      for command in recordingCommands {
        store.send(
          .settingsPane(.bindingEditors(.element(id: command, action: .cancelRecording))),
        )
      }
    }
  }

  /// A text field owns the keys: while one is being typed in, the window claims no letters and
  /// every key falls through to the editor. Two panes have such a field — History's search and
  /// the Profiles pane's — and the window only ever needs to know that one of them does.
  private var isEditingText: Bool {
    isHistorySearchFocused || store.profiles.isEditingField || store.models.keyEditor != nil
  }

  private func destinationRow(_ destination: SettingsDestination) -> some View {
    Label {
      Text(destination.rawValue)
        .accessibilityIdentifier(destination.accessibilityIdentifier)
        .accessibilityLabel("\(destination.rawValue) section")
        .accessibilityValue(
          destination == store.selection
            ? "\(destination.rawValue); Selected"
            : "\(destination.rawValue); Not selected",
        )
    } icon: {
      Image(systemName: destination.symbolName)
    }
    .tag(destination)
  }

  private func activatePane(_ destination: SettingsDestination) {
    switch destination {
    case .settings:
      store.send(.settingsPane(.task))
    case .profiles:
      store.send(.profiles(.task))
    case .models:
      store.send(.models(.task))
    case .history,
         .dictionary,
         .changelog,
         .about:
      break
    }
  }

  private func deactivatePane(_ destination: SettingsDestination) {
    switch destination {
    case .settings:
      store.send(.settingsPane(.paneClosed))
    case .profiles:
      store.send(.profiles(.paneDisappeared))
    case .models:
      store.send(.models(.paneDisappeared))
    case .history,
         .dictionary,
         .changelog,
         .about:
      break
    }
  }

  private func editDictionaryCursor() {
    guard let entry = store.dictionary.cursorEntry else {
      return
    }
    store.send(.dictionary(.editRequested(entry.id)))
  }

  private func applyInitialFocus() {
    guard !hasAppliedInitialFocus else {
      return
    }
    hasAppliedInitialFocus = true
    focusedColumn = initialFocus ?? (store.selection == .history ? .detail : .sidebar)
  }

  private func setFocus(_ focus: SettingsWindowFocus) {
    store.send(.focusChanged(focus))
    focusedColumn = focus
  }

  private func synchronizeFocus(_ focus: SettingsWindowFocus?) {
    guard focus == nil, !isEditingText, let retainedFocus = store.interaction.focus
    else {
      store.send(.focusChanged(focus))
      return
    }
    Task { @MainActor in
      guard focusedColumn == nil, !isEditingText else {
        return
      }
      focusedColumn = retainedFocus
    }
  }

  private func moveDestination(by offset: Int) {
    let destinations = SettingsDestination.allCases
    guard let current = destinations.firstIndex(of: store.selection) else {
      return
    }
    let next = min(max(current + offset, 0), destinations.count - 1)
    guard destinations[next] != store.selection else {
      return
    }
    store.send(.selectionChanged(destinations[next]))
  }
}

// MARK: - DeckLayout

/// Stacks mounted panes to fill the detail column without asking inactive siblings for
/// `sizeThatFits` on every selection change (which `ZStack` does across all children).
private struct DeckLayout: Layout {
  func sizeThatFits(
    proposal: ProposedViewSize, subviews _: Subviews, cache _: inout (),
  ) -> CGSize {
    proposal.replacingUnspecifiedDimensions()
  }

  func placeSubviews(
    in bounds: CGRect, proposal _: ProposedViewSize, subviews: Subviews, cache _: inout (),
  ) {
    let size = ProposedViewSize(bounds.size)
    for subview in subviews {
      subview.place(at: bounds.origin, anchor: .topLeading, proposal: size)
    }
  }
}

// MARK: - StablePane

/// Shields a mounted pane from re-evaluating its body whenever `SettingsWindowView` re-renders for
/// a sidebar selection change. Each pane's own `@ObservableState` reads still invalidate it
/// directly
/// when its state changes.
private struct StablePane: View, Equatable {
  let destination: SettingsDestination
  let store: StoreOf<SettingsWindowFeature>

  var body: some View {
    switch destination {
    case .settings:
      SettingsPane(store: store)
    case .history:
      HistoryPane(store: store)
    case .dictionary:
      DictionaryPane(store: store)
    case .profiles:
      ProfilesPane(store: store)
    case .models:
      ModelsPane(store: store)
    case .changelog:
      ChangelogPane()
    case .about:
      AboutPane()
    }
  }

  static func == (lhs: Self, rhs: Self) -> Bool {
    lhs.destination == rhs.destination && lhs.store === rhs.store
  }
}

// MARK: - HistorySearchBridge

private struct HistorySearchBridge: View {
  let store: StoreOf<SettingsWindowFeature>
  var searchFocus: FocusState<Bool>.Binding

  var body: some View {
    @Bindable var store = store
    Color.clear
      .frame(width: 0, height: 0)
      .allowsHitTesting(false)
      .accessibilityHidden(true)
      .searchable(
        text: $store.history.search.sending(\.history.searchChanged),
        prompt: "Search transcripts",
      )
      .searchFocused(searchFocus)
  }
}
