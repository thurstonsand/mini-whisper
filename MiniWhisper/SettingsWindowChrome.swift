import AppKit
import ComposableArchitecture
import SwiftUI

// MARK: - WindowKeyActions

/// What the settings window's keys mean on one surface. Recognition and last-input ownership stay
/// with the window; this is the only shape that says what a press does, so every surface's whole
/// keymap is one value rather than a switch per key.
struct WindowKeyActions {
  var left: (() -> Void)?
  var down: (() -> Void)?
  var up: (() -> Void)?
  var right: (() -> Void)?
  var press: (() -> Void)?
  var add: (() -> Void)?
  var delete: (() -> Void)?
  var search: (() -> Void)?
  var escape: (() -> Void)?
  /// The grammar's one held meaning: ⌥ down and ⌥ up, for a surface that has something to show
  /// only while the key is down.
  var reveal: ((Bool) -> Void)?
}

// MARK: - WindowKeys

private struct WindowKeys: ViewModifier {
  // MARK: Internal

  let store: StoreOf<SettingsWindowFeature>
  let actions: WindowKeyActions
  let isActive: () -> Bool

  func body(content: Content) -> some View {
    content
      .onKeyPress(.escape) {
        guard let escape = actions.escape else {
          return .ignored
        }
        escape()
        return .handled
      }
      .onKeyPress(.return) {
        // Return belongs to a sheet while one is up: the key window is either the sheet or its
        // parent, and consuming it here would also activate the row behind the sheet.
        guard NSApp.keyWindow?.attachedSheet == nil, NSApp.keyWindow?.sheetParent == nil else {
          return .ignored
        }
        return press(actions.press) ? .handled : .ignored
      }
      .onKeyPress(.tab) {
        if store.interaction.mode != .keyboard {
          store.send(.keyboardModeEntered)
        }
        return .ignored
      }
      .background {
        WindowCharacterKeys { characters in
          guard isActive() else {
            return false
          }
          // The arrows say the same things the letters do. A surface that suppresses the
          // grammar suppresses both at once, so a field being edited keeps its own arrows.
          switch characters {
          case "h",
               FunctionKey.leftArrow:
            return press(actions.left)
          case "j",
               FunctionKey.downArrow:
            return press(actions.down)
          case "k",
               FunctionKey.upArrow:
            return press(actions.up)
          case "l",
               FunctionKey.rightArrow:
            return press(actions.right)
          case "n":
            return press(actions.add)
          case "\u{7f}",
               FunctionKey.forwardDelete:
            return press(actions.delete)
          case "/":
            guard let search = actions.search else {
              return false
            }
            search()
            return true
          default:
            return false
          }
        }
      }
      .background {
        // A peek is not navigation, so it never claims keyboard mode: it shows what the row the
        // user is already on is hiding, whichever way they got there.
        WindowModifierHold(modifier: .option) { isHeld in
          guard let reveal = actions.reveal else {
            return
          }
          reveal(isHeld && isActive())
        }
      }
  }

  // MARK: Private

  /// A surface declines a key by leaving its action nil: the press stays an ordinary character,
  /// which is how `/` reaches a focused search field and how Escape reaches whatever else wants it.
  private func press(_ action: (() -> Void)?) -> Bool {
    guard let action else {
      return false
    }
    if store.interaction.mode != .keyboard {
      store.send(.keyboardModeEntered)
    }
    action()
    return true
  }
}

// MARK: - WindowPointerState

/// Pure hover-gate state machine shared by `WindowPointerTracker` and unit tests: hover is valid
/// only while the host window is key with no attached sheet or app-modal window blocking it, and
/// any block or reset clears the seeded pointer so a parked cursor cannot claim hover on resume.
struct WindowPointerState: Equatable {
  var location: CGPoint?

  mutating func recordMovement(
    to location: CGPoint,
    isKeyWindow: Bool,
    hasAttachedSheet: Bool,
    hasModalWindow: Bool,
  ) -> Bool {
    guard isKeyWindow, !hasAttachedSheet, !hasModalWindow else {
      self.location = nil
      return false
    }
    defer { self.location = location }
    guard let pointerLocation = self.location, pointerLocation != location else {
      return false
    }
    return true
  }

  mutating func reset() {
    location = nil
  }
}

// MARK: - WindowPointerTracker

/// Owns the settings window's hover gate. Hover is active only while the host window is key with
/// no attached sheet or app-modal dialog blocking it, so modals presented by any pane cannot leak
/// pointer movement or exit events to background rows.
@MainActor @Observable final class WindowPointerTracker {
  // MARK: Internal

  @ObservationIgnored weak var window: NSWindow?

  var allowsHover: Bool {
    guard let window else {
      return false
    }
    return window.isKeyWindow && window.attachedSheet == nil && NSApp.modalWindow == nil
  }

  func recordMovement(to location: CGPoint) -> Bool {
    guard let window else {
      state.reset()
      return false
    }
    return state.recordMovement(
      to: location,
      isKeyWindow: window.isKeyWindow,
      hasAttachedSheet: window.attachedSheet != nil,
      hasModalWindow: NSApp.modalWindow != nil,
    )
  }

  func reset() {
    state.reset()
  }

  // MARK: Private

  @ObservationIgnored private var state = WindowPointerState()
}

// MARK: - WindowPointerMovement

/// `onContinuousHover` reports global coordinates. Comparing them prevents a parked pointer from
/// stealing keyboard mode when content moves underneath it — the same law in every pane.
private struct WindowPointerMovement: ViewModifier {
  // MARK: Internal

  let store: StoreOf<SettingsWindowFeature>
  let onMove: () -> Void

  func body(content: Content) -> some View {
    content.onContinuousHover(coordinateSpace: .global) { phase in
      guard case let .active(location) = phase, pointerTracker.recordMovement(to: location) else {
        return
      }
      if store.interaction.mode != .mouse {
        store.send(.pointerMoved)
      }
      onMove()
    }
  }

  // MARK: Private

  @Environment(WindowPointerTracker.self) private var pointerTracker
}

// MARK: - WindowPointerExit

private struct WindowPointerExit: ViewModifier {
  // MARK: Internal

  let onExit: () -> Void

  func body(content: Content) -> some View {
    content.onHover { inside in
      guard !inside, pointerTracker.allowsHover else {
        return
      }
      onExit()
    }
  }

  // MARK: Private

  @Environment(WindowPointerTracker.self) private var pointerTracker
}

// MARK: - KeyboardCursorScroll

private struct KeyboardCursorScroll<Cursor: Hashable>: ViewModifier {
  // MARK: Internal

  let store: StoreOf<SettingsWindowFeature>
  let destination: SettingsDestination
  let cursor: Cursor?

  func body(content: Content) -> some View {
    ScrollViewReader { proxy in
      content
        // Only the keyboard moves the viewport. A hover already happened somewhere visible, and
        // scrolling under the pointer would move the row out from under it.
        .onChange(of: cursor) { _, cursor in
          guard store.selection == destination, store.interaction.mode == .keyboard else {
            return
          }
          scroll(proxy, to: cursor)
        }
        .onChange(of: store.interaction.focus) { _, focus in
          guard store.selection == destination, focus == .detail,
                store.interaction.mode == .keyboard
          else {
            return
          }
          scroll(proxy, to: cursor)
        }
        .onAppear { Task { @MainActor in scroll(proxy, to: cursor) } }
    }
  }

  // MARK: Private

  private func scroll(_ proxy: ScrollViewProxy, to cursor: Cursor?) {
    guard let cursor else {
      return
    }
    proxy.scrollTo(cursor, anchor: .center)
  }
}

// MARK: - SettingsListRowMetrics

private enum SettingsListRowMetrics {
  static let contentHeight: CGFloat = 22
  static let verticalPadding: CGFloat = 3
  /// Live insertion otherwise caches AppKit's 24pt estimate; settled hosted content plus native
  /// table chrome has a 33pt pitch in both History and Dictionary.
  static let listPitch: CGFloat = 33
}

// MARK: - SettingsListRowHeight

private struct SettingsListRowHeight: ViewModifier {
  /// A row that wraps its content owns its height; the metric becomes the floor it shares with
  /// every single-line row, so short rows in a growing list still match the rest of the window.
  let grows: Bool

  func body(content: Content) -> some View {
    content
      .frame(
        minHeight: SettingsListRowMetrics.contentHeight,
        maxHeight: grows ? nil : SettingsListRowMetrics.contentHeight,
        alignment: grows ? .top : .center,
      )
      .padding(.vertical, SettingsListRowMetrics.verticalPadding)
  }
}

// MARK: - SettingsRowHighlight

/// The hover and keyboard-cursor paint every list row in the window shares. `outset` lets a row
/// whose container already insets its content — a grouped `Form` — paint into that inset, so the
/// highlight fills the row without moving the text off the container's alignment.
private struct SettingsRowHighlight: ViewModifier {
  let isVisible: Bool
  let outset: EdgeInsets

  func body(content: Content) -> some View {
    content.background {
      RoundedRectangle(cornerRadius: 8)
        .fill(.quaternary)
        .padding(EdgeInsets(
          top: -outset.top, leading: -outset.leading, bottom: -outset.bottom,
          trailing: -outset.trailing,
        ))
        .opacity(isVisible ? 1 : 0)
    }
  }
}

extension EdgeInsets {
  /// A grouped `Form` row's own inset — about 7.5pt beside the content and 5.5pt above and below
  /// it at the window's row height — less a 2.5pt gutter that keeps the highlight off the card
  /// edge and the separators.
  static let groupedFormRowHighlight = EdgeInsets(top: 3, leading: 5, bottom: 3, trailing: 5)
}

extension View {
  func settingsRowHighlight(_ isVisible: Bool, outset: EdgeInsets = EdgeInsets()) -> some View {
    modifier(SettingsRowHighlight(isVisible: isVisible, outset: outset))
  }

  func windowKeys(
    store: StoreOf<SettingsWindowFeature>, _ actions: WindowKeyActions,
    isActive: @escaping () -> Bool,
  ) -> some View {
    modifier(WindowKeys(store: store, actions: actions, isActive: isActive))
  }

  func settingsListRowHeight(grows: Bool = false) -> some View {
    modifier(SettingsListRowHeight(grows: grows))
  }

  func stableSettingsListRowHeight() -> some View {
    environment(\.defaultMinListRowHeight, SettingsListRowMetrics.listPitch)
  }

  /// Apply to the scrolling container itself; every row it holds must carry `.id(cursor)`.
  func keyboardCursorScroll(
    store: StoreOf<SettingsWindowFeature>, destination: SettingsDestination,
    cursor: some Hashable?,
  ) -> some View {
    modifier(KeyboardCursorScroll(store: store, destination: destination, cursor: cursor))
  }

  func windowPointerMovement(
    store: StoreOf<SettingsWindowFeature>, onMove: @escaping () -> Void = {},
  ) -> some View {
    modifier(WindowPointerMovement(store: store, onMove: onMove))
  }

  func windowPointerExit(onExit: @escaping () -> Void) -> some View {
    modifier(WindowPointerExit(onExit: onExit))
  }

  /// The window paints its own ring — every focusable control in it has `focusEffectDisabled` —
  /// so this is the one place its shape is decided.
  func focusRing(_ isVisible: Bool) -> some View {
    overlay {
      RoundedRectangle(cornerRadius: 6)
        .strokeBorder(Color(nsColor: .keyboardFocusIndicatorColor), lineWidth: 2)
        .padding(-1)
        .opacity(isVisible ? 1 : 0)
    }
  }
}

// MARK: - SettingsSwitch

/// A native switch keeps its AXSwitch subrole while the row label stays outside its focus ring.
struct SettingsSwitch: NSViewRepresentable {
  @MainActor final class Coordinator: NSObject {
    // MARK: Lifecycle

    init(onChange: @escaping (Bool) -> Void) {
      self.onChange = onChange
    }

    // MARK: Internal

    var onChange: (Bool) -> Void

    @objc func changed(_ sender: NSSwitch) {
      onChange(sender.state == .on)
    }
  }

  let isOn: Bool
  let label: String
  let identifier: String
  let onChange: (Bool) -> Void

  func makeCoordinator() -> Coordinator {
    Coordinator(onChange: onChange)
  }

  func makeNSView(context: Context) -> NSSwitch {
    let control = NSSwitch()
    control.focusRingType = .none
    control.setAccessibilityRole(.checkBox)
    control.setAccessibilitySubrole(.switch)
    control.target = context.coordinator
    control.action = #selector(Coordinator.changed(_:))
    return control
  }

  func updateNSView(_ control: NSSwitch, context: Context) {
    control.state = isOn ? .on : .off
    control.isEnabled = context.environment.isEnabled
    control.setAccessibilityValue(isOn ? 1 : 0)
    control.setAccessibilityLabel(label)
    control.setAccessibilityIdentifier(identifier)
    context.coordinator.onChange = onChange
  }

  func sizeThatFits(_: ProposedViewSize, nsView: NSSwitch, context _: Context) -> CGSize? {
    nsView.intrinsicContentSize
  }
}
