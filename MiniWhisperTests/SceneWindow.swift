import AppKit
import AppSettings
import AudioCapture
import Carbon.HIToolbox
import ComposableArchitecture
import FieldContext
@testable import MiniWhisper
import SpeechDictionary
import SwiftUI
import Testing

// MARK: - WindowTests

/// Every test that puts a window up. They share one main thread and one accessibility tree, so
/// they take turns.
@Suite(.serialized) @MainActor struct WindowTests {}

// MARK: - SceneWindow

/// A real window of the app, on one of its driveability scenes, inside the test process: the same
/// views, focus, key monitors, sheets, and accessibility tree XCUITest reads, without a launch or
/// a process boundary between the test and any of it.
///
/// The window sits off every screen and only believes it is key, so a run takes nothing from
/// whoever is using the Mac, and nothing on their screen can cover it. What this cannot show —
/// the menu bar, activation, the window server's own focus paint — is what MiniWhisperUITests
/// is for.
@MainActor final class SceneWindow {
  // MARK: Lifecycle

  private init(
    store: StoreOf<AppFeature>, window: NSWindow, clock: TestClock<Duration>,
    copied: Locked<[String]>, opened: Locked<[URL]>,
  ) {
    self.store = store
    self.window = window
    self.clock = clock
    self.copied = copied
    self.opened = opened
  }

  isolated deinit {
    close()
  }

  // MARK: Internal

  /// The dictionary the unreadable scene failed to read.
  static let dictionaryFile = FileManager.default.temporaryDirectory.appending(
    path: "scene-window-dictionary-\(getpid()).json",
  )

  /// The scenes read their files from the environment, as they do when XCUITest launches them,
  /// and SwiftUI builds its accessibility tree only once something has asked for one.
  static let prepareProcess: Void = {
    let command = FileManager.default.temporaryDirectory.appending(path: "scene-window-\(getpid())")
    setenv("MINIWHISPER_AGENT_COMMAND_FILE", command.path, 1)
    setenv("MINIWHISPER_AGENT_DICTIONARY_FILE", dictionaryFile.path, 1)
    setenv("MINIWHISPER_AGENT_SCENE", AgentDriveabilityScene.settings.rawValue, 1)
    var windows: CFTypeRef?
    AXUIElementCopyAttributeValue(
      AXUIElementCreateApplication(getpid()), kAXWindowsAttribute as CFString, &windows,
    )
    let isActive: @convention(block) (NSApplication) -> Bool = { _ in OffscreenWindow.front != nil }
    let front: @convention(block) (NSApplication) -> NSWindow? = { _ in OffscreenWindow.front }
    pretend(#selector(getter: NSApplication.isActive), isActive)
    pretend(#selector(getter: NSApplication.keyWindow), front)
    pretend(#selector(getter: NSApplication.mainWindow), front)
    KeyMonitors.collect()
  }()

  let store: StoreOf<AppFeature>
  let window: NSWindow
  let clock: TestClock<Duration>
  /// What was copied and which URLs were opened, neither of which leaves the test.
  let copied: Locked<[String]>
  let opened: Locked<[URL]>
  var hoveredAreas: [NSTrackingArea] = []

  /// The width the pill asks its panel for.
  var pillWidth: CGFloat? {
    reportedPillWidth.value
  }

  var popover: NSWindow? {
    window.childWindows?.first { $0.isVisible && $0 !== window.attachedSheet }
  }

  /// Where keys go: the sheet while one is up.
  var keyWindow: NSWindow {
    window.attachedSheet ?? window
  }

  static func settings(
    _ scene: AgentDriveabilityScene, dictionary: DictionaryContents? = nil,
  ) async -> SceneWindow {
    guard case let .settings(destination, _) = scene.presentedWindow else {
      preconditionFailure("\(scene) presents no settings window")
    }
    let host = SceneWindow.make(scene, size: NSSize(width: 860, height: 680)) { store in
      if let dictionary {
        store.state.settingsWindow.dictionary.$dictionary.withLock { $0 = dictionary }
      }
      store.settingsWindowStore.send(.selectionChanged(destination))
      return NSHostingView(rootView: SettingsWindowView(store: store.settingsWindowStore))
    }
    host.window.toolbarStyle = .unified
    await host.show()
    return host
  }

  static func onboarding(_ scene: AgentDriveabilityScene) async -> SceneWindow {
    let host = SceneWindow.make(scene, size: NSSize(width: 720, height: 500)) { store in
      NSHostingView(rootView: OnboardingView(store: store.onboardingStore))
    }
    await host.show()
    // With full keyboard navigation on, AppKit gives a window that opens unfocused its first
    // button. Every page but Try It is written to open with nothing focused.
    if !(host.window.firstResponder is NSTextView) {
      host.window.makeFirstResponder(nil)
      await host.settle()
    }
    return host
  }

  static func pill(_ scene: AgentDriveabilityScene) async -> SceneWindow {
    let width = Locked<CGFloat?>(nil)
    let host = SceneWindow.make(scene, size: NSSize(width: 420, height: 76)) { store in
      let view = NSHostingView(rootView: PillView(store: store.pillStore) { width.setValue($0) })
      view.sizingOptions = []
      return view
    }
    host.reportedPillWidth = width
    if let action = scene.initialAction {
      host.store.send(action)
    }
    await host.show()
    return host
  }

  func close() {
    window.attachedSheet.map(window.endSheet)
    window.orderOut(nil)
    window.contentView = nil
  }

  // MARK: Private

  private var reportedPillWidth = Locked<CGFloat?>(nil)

  private static func make(
    _ scene: AgentDriveabilityScene, size: NSSize, content: (StoreOf<AppFeature>) -> NSView,
  ) -> SceneWindow {
    prepareProcess
    let clock = TestClock()
    let copied = Locked<[String]>([])
    let opened = Locked<[URL]>([])
    let store = Store(initialState: scene.initialState) { AppFeature() } withDependencies: {
      $0.audioCapture = AudioCaptureClient()
      $0.audioCapture.prepare = { _ in }
      $0.audioCapture.currentInputDeviceName = { _ in "Test Microphone" }
      scene.configure(&$0)
      $0.continuousClock = clock
      $0.date = .constant(Date(timeIntervalSince1970: 1_754_352_000))
      $0.uuid = .incrementing
      $0.onboardingCompletion.isCompleted = { false }
      $0.onboardingCompletion.markCompleted = {}
      $0.hotkeyListener.events = { _ in AsyncStream { $0.finish() } }
      $0.keyboardSettings.snapshots = { AsyncStream { $0.finish() } }
      $0.contextCapture.capture = { _ in .unavailable(.noTextRange(role: nil)) }
      $0.contextCapture.prewarmFrontmostApp = {}
      $0.delivery.deliver = { _, _, _ in .pasted(.restored) }
      $0.deliveryTarget.capture = { .editor }
      $0.deliveryTarget.isCurrent = { _ in true }
      $0.delivery.copy = { text in copied.withValue { $0.append(text) } }
      $0.workspace.open = { url in
        opened.withValue { $0.append(url) }
        throw WorkspaceError.openFailed(url)
      }
    }
    let window = OffscreenWindow(
      contentRect: .zero, styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
      backing: .buffered, defer: false,
    )
    window.isReleasedWhenClosed = false
    window.animationBehavior = .none
    window.toolbar = NSToolbar(identifier: "SceneWindow")
    window.contentView = content(store)
    window.setContentSize(size)
    window.setFrameOrigin(NSPoint(x: -20000, y: 0))
    window.setAccessibilityIdentifier("scene-window-\(UUID().uuidString)")
    return SceneWindow(store: store, window: window, clock: clock, copied: copied, opened: opened)
  }

  /// SwiftUI and AppKit ask the application who is active before they move focus, offer a key
  /// equivalent, or call a field focused. The answer here is always the window under test.
  private static func pretend(_ getter: Selector, _ answer: Any) {
    let method = class_getInstanceMethod(NSApplication.self, getter)!
    method_setImplementation(method, imp_implementationWithBlock(answer))
  }

  private func show() async {
    OffscreenWindow.shown = nil
    window.orderBack(nil)
    NotificationCenter.default.post(name: NSWindow.didBecomeKeyNotification, object: window)
    await settle()
    OffscreenWindow.shown = window
  }
}

// MARK: - OffscreenWindow

private final class OffscreenWindow: NSWindow {
  weak static var shown: NSWindow?

  static var front: NSWindow? {
    shown?.attachedSheet ?? shown
  }

  override var isKeyWindow: Bool {
    true
  }

  override var isMainWindow: Bool {
    true
  }

  override var canBecomeKey: Bool {
    true
  }

  override func constrainFrameRect(_ frame: NSRect, to _: NSScreen?) -> NSRect {
    frame
  }
}

// MARK: - KeyMonitors

/// The local event monitors registered since the first window opened. AppKit runs them only from
/// inside NSApp.sendEvent and does not say whether one kept the event.
@MainActor private enum KeyMonitors {
  // MARK: Internal

  static func collect() {
    let add: @convention(block) (AnyObject, UInt64, @escaping Handler) -> AnyObject = {
      _, mask, handler in
      let monitor = Monitor(mask: NSEvent.EventTypeMask(rawValue: mask), handler: handler)
      monitors.append(monitor)
      return monitor
    }
    let remove: @convention(block) (AnyObject, AnyObject) -> Void = { _, removed in
      monitors.removeAll { $0 === removed }
    }
    replace("addLocalMonitorForEventsMatchingMask:handler:", add)
    replace("removeMonitor:", remove)
  }

  /// The event as the monitors leave it, or nil when one of them keeps it.
  static func filter(_ event: NSEvent) -> NSEvent? {
    monitors.reversed()
      .filter { $0.mask.contains(NSEvent.EventTypeMask(type: event.type)) }
      .reduce(event) { event, monitor in event.flatMap(monitor.handler) }
  }

  // MARK: Private

  private typealias Handler = @convention(block) (NSEvent) -> NSEvent?

  private final class Monitor {
    // MARK: Lifecycle

    init(mask: NSEvent.EventTypeMask, handler: @escaping Handler) {
      self.mask = mask
      self.handler = handler
    }

    // MARK: Internal

    let mask: NSEvent.EventTypeMask
    let handler: Handler
  }

  private static var monitors: [Monitor] = []

  private static func replace(_ selector: String, _ block: Any) {
    let method = class_getClassMethod(NSEvent.self, NSSelectorFromString(selector))!
    method_setImplementation(method, imp_implementationWithBlock(block))
  }
}

// MARK: - Input

extension SceneWindow {
  enum Key {
    case `return`
    case escape
    case tab
    case delete
    case space
    case up
    case down
    case left
    case right

    // MARK: Internal

    var stroke: (characters: String, code: Int, flags: NSEvent.ModifierFlags) {
      switch self {
      case .return:
        ("\r", kVK_Return, [])
      case .escape:
        ("\u{1b}", kVK_Escape, [])
      case .tab:
        ("\t", kVK_Tab, [])
      case .delete:
        ("\u{7f}", kVK_Delete, [])
      case .space:
        (" ", kVK_Space, [])
      case .up:
        (FunctionKey.upArrow, kVK_UpArrow, [.function, .numericPad])
      case .down:
        (FunctionKey.downArrow, kVK_DownArrow, [.function, .numericPad])
      case .left:
        (FunctionKey.leftArrow, kVK_LeftArrow, [.function, .numericPad])
      case .right:
        (FunctionKey.rightArrow, kVK_RightArrow, [.function, .numericPad])
      }
    }
  }

  /// Lets SwiftUI and the store's effects catch up: a few turns of the main run loop, never a
  /// guess at how long something takes. Anything slower than that is awaited by `expect`.
  func settle() async {
    for _ in 0 ..< 3 {
      try? await Task.sleep(for: .milliseconds(1))
    }
  }

  /// One frame of the slowest display the app is drawn for, with room for a busy machine.
  func frame() async {
    try? await Task.sleep(for: .milliseconds(20))
  }

  /// Types letter by letter, until the letters turn out to be going into a field: a field gets
  /// the rest at once, because drawing a pane for each of them is most of what a test would do.
  func type(_ text: String) async {
    await frame()
    var rest = Substring(text)
    while let character = rest.popFirst() {
      send(String(character), code: 0, flags: [])
      await settle()
      if !rest.isEmpty, let editor = keyWindow.firstResponder as? NSTextView {
        editor.insertText(String(rest), replacementRange: editor.selectedRange())
        await settle()
        return
      }
    }
  }

  /// SwiftUI takes a frame to move focus after the key that asked for it, and as long to
  /// redraw what the last key changed. A key inside either frame is answered from where focus was.
  func press(_ key: Key, _ flags: NSEvent.ModifierFlags = []) async {
    await frame()
    let stroke = key.stroke
    send(stroke.characters, code: stroke.code, flags: stroke.flags.union(flags))
    await frame()
  }

  func command(_ character: String) async {
    await frame()
    send(character, code: 0, flags: .command)
    await settle()
  }

  func selectAll() async {
    await edit(#selector(NSText.selectAll))
  }

  /// Sends the field being edited a command from the Edit menu or its key bindings.
  func edit(_ command: Selector) async {
    NSApp.sendAction(command, to: keyWindow.firstResponder, from: nil)
    await settle()
  }

  func option(isHeld: Bool) async {
    deliver(NSEvent.keyEvent(
      with: .flagsChanged, location: .zero, modifierFlags: isHeld ? .option : [],
      timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: keyWindow.windowNumber,
      context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false,
      keyCode: UInt16(kVK_Option),
    )!)
    await settle()
  }

  /// NSApp drops a key aimed at a window it has not made key, so this does its part: the monitors
  /// see it first, the window is offered a ⌘ key as an equivalent, and the first responder gets
  /// the rest. Text goes straight into the editor, past an input method that serves only the
  /// active app.
  private func deliver(_ event: NSEvent) {
    guard let event = KeyMonitors.filter(event), let window = event.window else {
      return
    }
    if event.type == .keyDown {
      if event.modifierFlags.contains(.command) {
        if window.performKeyEquivalent(with: event) {
          return
        }
      } else if let editor = window.firstResponder as? NSTextView,
                let text = event.characters, text.allSatisfy(\.isTyped)
      {
        editor.insertText(text, replacementRange: editor.selectedRange())
        return
      }
    }
    window.sendEvent(event)
  }

  private func send(_ characters: String, code: Int, flags: NSEvent.ModifierFlags) {
    for type in [NSEvent.EventType.keyDown, .keyUp] {
      deliver(NSEvent.keyEvent(
        with: type, location: .zero, modifierFlags: flags,
        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: keyWindow.windowNumber,
        context: nil, characters: characters, charactersIgnoringModifiers: characters,
        isARepeat: false, keyCode: UInt16(code),
      )!)
    }
  }
}

// MARK: - Menus

extension SceneWindow {
  /// The titles of the menu a gesture opens. Tracking a menu holds the main thread until it
  /// closes, so the menu is read and dismissed from its own opening notification.
  func menu(
    openedBy gesture: () async -> Void, sourceLocation: SourceLocation = #_sourceLocation,
  ) async -> [String] {
    let titles = Locked<[String]?>(nil)
    let observer = NotificationCenter.default.addObserver(
      forName: NSMenu.didBeginTrackingNotification, object: nil, queue: nil,
    ) { notification in
      MainActor.assumeIsolated {
        let menu = notification.object as? NSMenu
        titles.setValue(menu?.items.map(\.title) ?? [])
        RunLoop.main.perform(inModes: [.eventTracking]) {
          MainActor.assumeIsolated { menu?.cancelTrackingWithoutAnimation() }
        }
      }
    }
    defer { NotificationCenter.default.removeObserver(observer) }
    await gesture()
    await expect("a menu opened", sourceLocation: sourceLocation) { _ in titles.value != nil }
    return titles.value ?? []
  }
}

private extension Character {
  var isTyped: Bool {
    self == " " || isLetter || isNumber || isPunctuation || isSymbol
  }
}
