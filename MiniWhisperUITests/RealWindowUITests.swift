import AppKit
import XCTest

// MARK: - RealWindowUITests

/// What only a real window can show: the menu bar tracking a menu, the window server delivering
/// a pointer, a held key, a context menu, the shared clipboard, and focus as it is painted.
/// Everything the app itself decides about its windows is proven in WindowTests, in a fraction
/// of the time and without taking the screen; a claim belongs here only when it cannot hold there.
final class RealWindowUITests: XCTestCase {
  // MARK: Internal

  override func setUp() {
    continueAfterFailure = false
  }

  @MainActor func testQuickAddFromTheMenuBar() throws {
    let app = launch("menu-healthy")
    defer { app.terminate() }
    let header = app.buttons["miniwhisper.menu.quick-add.header"]
    let word = app.textFields["miniwhisper.menu.quick-add.word"]

    openStatusMenu(app)
    XCTAssertTrue(poll { header.isHittable })
    let quickAdd = app.descendants(matching: .any)["miniwhisper.menu.quick-add"]
    let frame = quickAdd.frame
    for edge in [
      CGVector(dx: 1, dy: frame.height / 2), CGVector(dx: frame.width - 1, dy: frame.height / 2),
      CGVector(dx: frame.width / 2, dy: 2), CGVector(dx: frame.width / 2, dy: frame.height - 2),
    ] {
      app.menuItems["miniwhisper.menu.about"].hover()
      XCTAssertTrue(poll { !value(header).hasPrefix("Hover on") })
      quickAdd.coordinate(withNormalizedOffset: .zero).withOffset(edge).hover()
      XCTAssertTrue(poll { value(header).hasPrefix("Hover on") }, "No hover at \(edge)")
    }

    header.click()
    XCTAssertTrue(poll { word.isHittable })
    app.buttons["miniwhisper.menu.quick-add.submit"].click()
    XCTAssertTrue(word.isHittable, "An empty submit closed the menu")
    word.typeText("Discard me")
    XCTAssertTrue(poll { value(word) == "Discard me" })
    word.typeKey(.escape, modifierFlags: [])
    XCTAssertTrue(poll { !word.isHittable })

    openStatusMenu(app)
    XCTAssertTrue(poll { header.isHittable })
    header.click()
    XCTAssertTrue(poll { word.isHittable })
    XCTAssertEqual(value(word), "", "The abandoned word came back")
    word.typeText("AcmeOS")
    app.buttons["miniwhisper.menu.quick-add.disclosure"].click()
    let misspelling = app.textFields["miniwhisper.menu.quick-add.misspelling"]
    XCTAssertTrue(poll { misspelling.isHittable })
    misspelling.typeText("acne O S")
    misspelling.typeKey(.return, modifierFlags: [])
    XCTAssertTrue(poll { !misspelling.isHittable })

    openStatusMenu(app)
    app.menuItems["miniwhisper.menu.settings"].click()
    let dictionary = app.staticTexts["miniwhisper.settings.sidebar.dictionary"]
    XCTAssertTrue(poll { dictionary.isHittable })
    dictionary.click()
    let saved = app.descendants(matching: .any)
      .matching(NSPredicate(format: "label == 'acne O S, corrected to AcmeOS'"))
      .firstMatch
    XCTAssertTrue(poll { saved.exists })
    XCTAssertFalse(try String(contentsOf: dictionaryFile, encoding: .utf8).contains("Discard me"))

    app.buttons["miniwhisper.dictionary.add"].click()
    let entry = app.textFields["miniwhisper.dictionary.text"]
    let replaced = app.textFields["miniwhisper.dictionary.misspelling"]
    XCTAssertTrue(poll { entry.isHittable })
    app.typeKey("2", modifierFlags: .command)
    XCTAssertTrue(poll { replaced.isHittable })
    app.typeText("tee see ay")
    XCTAssertTrue(poll { value(replaced) == "tee see ay" }, "⌘2 did not focus Replace")
    app.typeKey("1", modifierFlags: .command)
    XCTAssertTrue(poll { !replaced.exists })
    app.typeText("TCA")
    XCTAssertTrue(poll { value(entry) == "TCA" }, "⌘1 did not focus the word")
  }

  /// The app as it launches for a user, with no scene: the window opened from the menu bar has to
  /// win key focus from whichever app had it.
  @MainActor func testSettingsOpenedFromTheMenuBarTakeTheKeyboard() {
    let app = XCUIApplication()
    app.launch()
    defer { app.terminate() }
    openStatusMenu(app)
    app.menuItems["miniwhisper.menu.settings"].click()
    XCTAssertTrue(poll { app.windows["miniwhisper.settings.window"].exists })

    app.typeText("j")
    let history = app.staticTexts["miniwhisper.settings.sidebar.history"]
    XCTAssertTrue(poll { value(history) == "History; Selected" })
    app.typeText("k")
    // One press per key: a repeated typeText is delivered whole, where a loop drops some.
    app.typeText("l" + String(repeating: "j", count: 20) + "hjkl")
    let last = app.staticTexts["miniwhisper.settings.launch-at-login.state"]
    XCTAssertTrue(poll { value(last) == "Bar on" })
  }

  @MainActor func testHistoryTipsHeldOptionAndContextMenu() throws {
    let app = launch("settings-history-tips")
    defer { app.terminate() }
    let row = historyRow(app, "11111111-1111-1111-1111-111111111111")
    let cleaned = "The history pane keeps every transcript close at hand."
    let raw = "um the history pane keeps every transcript close at hand"

    let rawTip = app.staticTexts["Hold ⌥ for the raw transcript"]
    XCTAssertTrue(poll { rawTip.exists })
    try app.performAccessibilityAudit(for: [.elementDetection, .action])
    XCUIElement.perform(withKeyModifiers: .option) {
      XCTAssertTrue(poll { row.label == raw })
    }
    XCTAssertTrue(poll { !rawTip.exists && row.label == cleaned })

    let copyTip = app.staticTexts["Click a dictation to copy it"]
    XCTAssertTrue(poll { copyTip.exists })
    app.buttons["xmark.circle.fill"].click()
    XCTAssertTrue(poll { !copyTip.exists })
    row.click()
    assertPasteboard(cleaned)
    app.staticTexts["miniwhisper.settings.sidebar.dictionary"].click()
    app.staticTexts["miniwhisper.settings.sidebar.history"].click()
    XCTAssertTrue(poll { row.exists })
    XCTAssertFalse(rawTip.exists || copyTip.exists, "A dismissed tip came back")

    row.rightClick()
    let copyRaw = app.menuItems["Copy Raw Transcript"]
    XCTAssertTrue(poll { copyRaw.isHittable })
    XCTAssertTrue(app.menuItems["Play Audio"].isEnabled)
    copyRaw.click()
    assertPasteboard(raw)
    row.rightClick()
    let copy = app.windows.menuItems["Copy"]
    XCTAssertTrue(poll { copy.isHittable })
    copy.click()
    assertPasteboard(cleaned)

    let doomed = historyRow(app, "22222222-2222-2222-2222-222222222222")
    doomed.rightClick()
    // The Edit menu has a Delete too; the context menu's is the one on screen.
    let deletes = app.menuItems.matching(identifier: "Delete")
    XCTAssertTrue(poll { deletes.allElementsBoundByIndex.contains(where: \.isHittable) })
    try XCTUnwrap(deletes.allElementsBoundByIndex.first(where: \.isHittable)).click()
    XCTAssertTrue(poll { !doomed.exists })
  }

  /// The focus ring has been painted on a control that did not have focus, on entry to a page and
  /// on return to one, so these claims are about pixels on the screen.
  @MainActor func testOnboardingPaintsFocusOnlyWhereItIs() throws {
    let app = launch("onboarding-shortcut")
    defer { app.terminate() }
    let keycap = app.buttons["miniwhisper.onboarding.shortcut.binding"]
    let editor = app.descendants(matching: .any)["miniwhisper.onboarding.try-it.text"].firstMatch
    let skip = app.buttons["miniwhisper.onboarding.try-it.skip"]
    let permissions = app.buttons["miniwhisper.onboarding.rail.permissions"]

    XCTAssertTrue(poll { keycap.isHittable })
    XCTAssertEqual(focusPixels(app, around: keycap), 0, "The keycap is ringed on entry")
    app.typeText("\t\t\t\t\t")
    XCTAssertTrue(poll { focusPixels(app, around: keycap) > 20 }, "Tab did not ring the keycap")
    permissions.click()
    app.buttons["miniwhisper.onboarding.rail.shortcut"].click()
    XCTAssertTrue(poll { keycap.isHittable })
    XCTAssertEqual(focusPixels(app, around: keycap), 0, "The keycap kept its ring")

    app.typeKey(.return, modifierFlags: [])
    XCTAssertTrue(poll { app.groups["miniwhisper.onboarding.model"].exists })
    // Skip materialises with the page rather than with the window, which is the one moment AppKit
    // picks a key view of its own.
    post("model-ready", "now")
    XCTAssertTrue(poll { skip.isHittable && editor.exists })
    XCTAssertEqual(focusPixels(app, around: skip), 0, "Skip is ringed after the page swap")
    editor.typeText("Test words\t")
    XCTAssertTrue(poll { focusPixels(app, around: skip) > 20 }, "Tab did not ring Skip")
    permissions.click()
    app.buttons["miniwhisper.onboarding.rail.try-it"].click()
    XCTAssertTrue(poll { skip.isHittable })
    XCTAssertEqual(focusPixels(app, around: skip), 0, "Skip kept its ring")
    XCTAssertEqual(value(editor), "Test words")
    try app.performAccessibilityAudit(for: [.elementDetection, .action])
  }

  // MARK: Private

  private let commandFile = FileManager.default.temporaryDirectory.appending(
    path: "miniwhisper-ui-command-\(ProcessInfo.processInfo.processIdentifier)",
  )
  private let dictionaryFile = FileManager.default.temporaryDirectory.appending(
    path: "miniwhisper-ui-dictionary-\(ProcessInfo.processInfo.processIdentifier).json",
  )

  @MainActor private func launch(_ scene: String) -> XCUIApplication {
    XCTAssertTrue(Quiescence.disabled, "XCTest renamed its quiescence hooks; update Quiescence")
    // The pointer outlives the app under test: parked away from the menu bar, it hovers nothing.
    if let screen = NSScreen.main?.frame {
      CGWarpMouseCursorPosition(CGPoint(x: screen.maxX - 2, y: screen.maxY - 2))
    }
    for file in [commandFile, dictionaryFile] {
      try? FileManager.default.removeItem(at: file)
    }
    let app = XCUIApplication()
    app.launchEnvironment = [
      "MINIWHISPER_AGENT_SCENE": scene,
      "MINIWHISPER_AGENT_COMMAND_FILE": commandFile.path,
      "MINIWHISPER_AGENT_DICTIONARY_FILE": dictionaryFile.path,
    ]
    app.launch()
    return app
  }

  private func post(_ action: String, _ value: String) {
    try! "\(UUID().uuidString)|\(action)|\(value)"
      .write(to: commandFile, atomically: true, encoding: .utf8)
  }

  /// A status item reaches the accessibility tree before it reaches its place in the menu bar, and
  /// a menu-bar manager may move it once more, so being clickable is what there is to wait for.
  @MainActor private func openStatusMenu(_ app: XCUIApplication) {
    let statusItem = app.statusItems["miniwhisper.menu.status-item"]
    XCTAssertTrue(
      poll(timeout: 5) { statusItem.isHittable },
      "The status item never became clickable: a menu-bar manager or the notch may be hiding it",
    )
    statusItem.click()
    XCTAssertTrue(poll { app.menuItems["miniwhisper.menu.settings"].isHittable })
  }

  @MainActor private func historyRow(_ app: XCUIApplication, _ id: String) -> XCUIElement {
    app.descendants(matching: .any)["miniwhisper.history.row.\(id)"]
  }

  @MainActor private func value(_ element: XCUIElement) -> String {
    element.value.map { String(describing: $0) } ?? ""
  }

  /// The clipboard is the machine's, so this reads the one the app wrote.
  private func assertPasteboard(
    _ expected: String, file: StaticString = #filePath, line: UInt = #line,
  ) {
    XCTAssertTrue(
      poll { NSPasteboard.general.string(forType: .string) == expected },
      "The clipboard is not “\(expected)”", file: file, line: line,
    )
  }

  /// How many pixels on and just around an element wear the keyboard-focus blue.
  @MainActor private func focusPixels(_ app: XCUIApplication, around element: XCUIElement) -> Int {
    let screenshot = app.screenshot()
    guard let bitmap = NSBitmapImageRep(data: screenshot.pngRepresentation),
          let screen = NSScreen.main?.frame.size
    else {
      XCTFail("No screenshot to read")
      return 0
    }
    let kept = XCTAttachment(screenshot: screenshot)
    kept.name = element.identifier
    add(kept)
    let scale = CGFloat(bitmap.pixelsWide) / screen.width
    let area = element.frame.insetBy(dx: -6, dy: -6)
    var count = 0
    for x in Int(area.minX * scale) ..< Int(area.maxX * scale) {
      for y in Int(area.minY * scale) ..< Int(area.maxY * scale) {
        guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else {
          continue
        }
        if color.blueComponent > 0.5, color.blueComponent - color.redComponent > 0.2,
           color.blueComponent - color.greenComponent > 0.1
        {
          count += 1
        }
      }
    }
    return count
  }
}

/// `waitForExistence` and its predicate cousins look again only once a second. Reading a property
/// takes about seventy milliseconds and paces itself.
private func poll(timeout: TimeInterval = 5, until holds: () -> Bool) -> Bool {
  let deadline = Date().addingTimeInterval(timeout)
  repeat {
    if holds() {
      return true
    }
    usleep(10000)
  } while Date() < deadline
  return false
}
