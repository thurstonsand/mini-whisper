import AppKit
@testable import MiniWhisper
import Testing

// MARK: - Element

/// One accessibility element as VoiceOver or XCUITest would be told about it.
struct Element {
  // MARK: Internal

  let id: String
  let role: String
  let label: String
  let value: String
  let placeholder: String
  let isEnabled: Bool
  fileprivate(set) var isFocused: Bool
  let frame: CGRect

  // MARK: Fileprivate

  fileprivate let raw: AXUIElement
}

extension SceneWindow {
  /// Everything the window says about itself right now, in one pass of about twenty milliseconds.
  var elements: [Element] {
    var found: [Element] = []
    func walk(_ raw: AXUIElement) {
      guard let read = Element.read(raw) else {
        return
      }
      found.append(read.element)
      read.children.forEach(walk)
    }
    if let root = accessibilityWindow {
      walk(root)
    }
    if let edited = editedFrame {
      for index in found.indices where found[index].isText && found[index].frame.contains(edited) {
        found[index].isFocused = true
      }
    }
    return found
  }

  /// The middle of the text being edited. AppKit credits a field with focus only in an active app.
  private var editedFrame: CGPoint? {
    guard let editor = keyWindow.firstResponder as? NSTextView else {
      return nil
    }
    let view = editor.isFieldEditor ? editor.delegate as? NSView ?? editor : editor
    let onScreen = keyWindow.convertToScreen(view.convert(view.bounds, to: nil))
    return CGPoint(x: onScreen.midX, y: NSScreen.screens[0].frame.height - onScreen.midY)
  }

  /// The identifiers MiniWhisper gave its elements, each with the value it carries.
  var values: [String: String] {
    Dictionary(
      elements.filter { $0.id.hasPrefix("miniwhisper.") }.map { ($0.id, $0.value) },
      uniquingKeysWith: { first, _ in first },
    )
  }

  func find(_ id: String) -> Element? {
    elements.first { $0.id == id }
  }

  // MARK: Expectations

  /// Waits for a claim about the window to hold, for as many turns of the main actor as a slow
  /// machine could need. They are only all spent on a failure.
  @discardableResult func expect(
    _ claim: String, sourceLocation: SourceLocation = #_sourceLocation,
    _ holds: ([Element]) -> Bool,
  ) async -> Bool {
    var turns = 400
    while true {
      if holds(elements) {
        return true
      }
      turns -= 1
      guard turns > 0 else {
        let seen = values.sorted { $0.key < $1.key }.map { "\($0.key) = \($0.value)" }
        Issue.record(
          "\(claim)\n\(seen.joined(separator: "\n"))", sourceLocation: sourceLocation,
        )
        return false
      }
      try? await Task.sleep(for: .milliseconds(4))
    }
  }

  /// The element with each identifier carries this value.
  func expect(
    _ expected: KeyValuePairs<String, String>, sourceLocation: SourceLocation = #_sourceLocation,
  ) async {
    await expect("\(expected)", sourceLocation: sourceLocation) { elements in
      expected.allSatisfy { id, value in elements.contains { $0.id == id && $0.value == value } }
    }
  }

  func expect(shown id: String, sourceLocation: SourceLocation = #_sourceLocation) async {
    await expect("\(id) is shown", sourceLocation: sourceLocation) { $0.contains { $0.id == id } }
  }

  func expect(gone id: String, sourceLocation: SourceLocation = #_sourceLocation) async {
    await expect("\(id) is gone", sourceLocation: sourceLocation) { !$0.contains { $0.id == id } }
  }

  func expect(focusOn id: String, sourceLocation: SourceLocation = #_sourceLocation) async {
    await expect("\(id) has focus", sourceLocation: sourceLocation) {
      $0.contains { $0.id == id && $0.isFocused }
    }
  }

  /// Some element says this, as its label, value, or text.
  func expect(text: String, sourceLocation: SourceLocation = #_sourceLocation) async {
    await expect("“\(text)” is on screen", sourceLocation: sourceLocation) {
      $0.contains { $0.label == text || $0.value == text }
    }
  }

  // MARK: Pointer

  /// Presses a control the way an assistive client does: a disabled one refuses.
  func click(_ id: String, sourceLocation: SourceLocation = #_sourceLocation) async {
    await click(id, sourceLocation: sourceLocation) { $0.id == id }
  }

  func click(button label: String, sourceLocation: SourceLocation = #_sourceLocation) async {
    await click(label, sourceLocation: sourceLocation) {
      $0.role == kAXButtonRole && $0.label == label
    }
  }

  /// Chooses a pane from the sidebar, as clicking its row would.
  func open(pane: String, sourceLocation: SourceLocation = #_sourceLocation) async {
    let id = "\(AccessibilityID.settingsSidebar).\(pane)"
    await expect(shown: id, sourceLocation: sourceLocation)
    guard let row = find(id), let table = sequence(
      first: hitView(at: point(in: row)), next: { $0?.superview },
    )
    .lazy
    .compactMap({ $0 as? NSTableView })
    .first else {
      Issue.record("\(pane) is not a sidebar row", sourceLocation: sourceLocation)
      return
    }
    let index = table.row(at: table.convert(point(in: row), from: nil))
    table.selectRowIndexes([index], byExtendingSelection: false)
    await settle()
  }

  private func click(
    _ name: String, sourceLocation: SourceLocation, matching: (Element) -> Bool,
  ) async {
    guard await expect("\(name) can be clicked", sourceLocation: sourceLocation, {
      $0.contains { matching($0) && $0.isEnabled }
    }), let element = elements.first(where: matching) else {
      return
    }
    // Nothing is clicked without being pointed at, and pointing at a row is what claims its column.
    if window.attachedSheet == nil {
      await point(at: element)
    }
    if element.isText {
      if let field = hitView(at: point(in: element)) {
        keyWindow.makeFirstResponder(field)
      }
    } else if AXUIElementPerformAction(element.raw, kAXPressAction as CFString) != .success {
      mouseClick(at: point(in: element))
    }
    await settle()
  }

  /// Chooses from a pop-up button without opening its menu.
  func choose(
    _ title: String, from id: String, sourceLocation: SourceLocation = #_sourceLocation,
  ) async {
    await expect(shown: id, sourceLocation: sourceLocation)
    guard let element = find(id),
          let popUp = hitView(at: point(in: element)) as? NSPopUpButton,
          let index = popUp.itemTitles.firstIndex(where: { $0.hasSuffix(title) })
    else {
      Issue.record("\(id) offers no \(title)", sourceLocation: sourceLocation)
      return
    }
    popUp.menu?.performActionForItem(at: index)
    await settle()
  }

  /// Moves the pointer onto an element, telling every tracking area on the way what the window
  /// server would have. `at` is a fraction of the element's frame.
  func hover(_ id: String, at unit: CGPoint = CGPoint(x: 0.5, y: 0.5)) async {
    guard let element = find(id) else {
      Issue.record("\(id) is not there to hover")
      return
    }
    await point(at: element, unit)
  }

  private func point(at element: Element, _ unit: CGPoint = CGPoint(x: 0.5, y: 0.5)) async {
    let target = point(in: element, at: unit, of: window)
    for step in [CGPoint(x: target.x - 1, y: target.y), target] {
      movePointer(to: step)
      await settle()
    }
  }

  // MARK: Private

  private var accessibilityWindow: AXUIElement? {
    var windows: CFTypeRef?
    AXUIElementCopyAttributeValue(
      AXUIElementCreateApplication(getpid()), kAXWindowsAttribute as CFString, &windows,
    )
    return (windows as? [AXUIElement])?.first { raw in
      Element.read(raw)?.element.id == window.accessibilityIdentifier()
    }
  }

  private func point(
    in element: Element, at unit: CGPoint = CGPoint(x: 0.5, y: 0.5), of target: NSWindow? = nil,
  ) -> CGPoint {
    let target = target ?? keyWindow
    let screen = NSPoint(
      x: element.frame.minX + element.frame.width * unit.x,
      y: NSScreen.screens[0].frame.height - element.frame.minY - element.frame.height * unit.y,
    )
    return target.convertPoint(fromScreen: screen)
  }

  private func hitView(at point: CGPoint) -> NSView? {
    keyWindow.contentView?.superview?.hitTest(point)
  }

  private func mouseClick(at point: CGPoint) {
    guard let view = hitView(at: point) else {
      return
    }
    NSApp.postEvent(mouseEvent(.leftMouseUp, at: point), atStart: false)
    view.mouseDown(with: mouseEvent(.leftMouseDown, at: point))
    view.mouseUp(with: mouseEvent(.leftMouseUp, at: point))
  }

  private func mouseEvent(_ type: NSEvent.EventType, at point: CGPoint) -> NSEvent {
    NSEvent.mouseEvent(
      with: type, location: point, modifierFlags: [],
      timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: keyWindow.windowNumber,
      context: nil, eventNumber: 0, clickCount: 1, pressure: 1,
    )!
  }

  private func movePointer(to point: CGPoint) {
    let areas = window.contentView?.superview.map { trackingAreas(in: $0, at: point) } ?? []
    func crossing(_ type: NSEvent.EventType, _ area: NSTrackingArea) -> NSEvent {
      NSEvent.enterExitEvent(
        with: type, location: point, modifierFlags: [],
        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
        context: nil, eventNumber: 0,
        trackingNumber: Int(bitPattern: Unmanaged.passUnretained(area).toOpaque()), userData: nil,
      )!
    }
    for left in hoveredAreas where !areas.contains(where: { $0 === left }) {
      (left.owner as? NSResponder)?.mouseExited(with: crossing(.mouseExited, left))
    }
    for entered in areas where !hoveredAreas.contains(where: { $0 === entered }) {
      (entered.owner as? NSResponder)?.mouseEntered(with: crossing(.mouseEntered, entered))
    }
    for area in areas where area.options.contains(.mouseMoved) {
      (area.owner as? NSResponder)?.mouseMoved(with: mouseEvent(.mouseMoved, at: point))
    }
    hoveredAreas = areas
  }

  private func trackingAreas(in view: NSView, at point: CGPoint) -> [NSTrackingArea] {
    let own = view.trackingAreas.filter { area in
      let rect = area.options.contains(.inVisibleRect) ? view.visibleRect : area.rect
      return rect.contains(view.convert(point, from: nil))
    }
    return own + view.subviews.filter { !$0.isHidden }.flatMap { trackingAreas(in: $0, at: point) }
  }
}

// MARK: - Reading

private extension Element {
  typealias Read = (element: Element, children: [AXUIElement])

  private static let attributes = [
    kAXIdentifierAttribute, kAXRoleAttribute, kAXDescriptionAttribute, kAXTitleAttribute,
    kAXValueAttribute, kAXPlaceholderValueAttribute, kAXEnabledAttribute, kAXFocusedAttribute,
    kAXPositionAttribute, kAXSizeAttribute, kAXChildrenAttribute,
  ]

  static func read(_ raw: AXUIElement) -> Read? {
    var copied: CFArray?
    guard AXUIElementCopyMultipleAttributeValues(raw, attributes as CFArray, [], &copied)
      == .success, let values = copied as? [AnyObject]
    else {
      return nil
    }
    func string(_ index: Int) -> String {
      values[index] as? String ?? (values[index] as? NSNumber)?.stringValue ?? ""
    }
    var origin = CGPoint.zero
    var size = CGSize.zero
    if CFGetTypeID(values[8]) == AXValueGetTypeID() {
      AXValueGetValue(values[8] as! AXValue, .cgPoint, &origin)
    }
    if CFGetTypeID(values[9]) == AXValueGetTypeID() {
      AXValueGetValue(values[9] as! AXValue, .cgSize, &size)
    }
    let element = Element(
      id: string(0), role: string(1), label: string(2).isEmpty ? string(3) : string(2),
      value: string(4), placeholder: string(5), isEnabled: string(6) == "1",
      isFocused: string(7) == "1", frame: CGRect(origin: origin, size: size), raw: raw,
    )
    return (element, values[10] as? [AXUIElement] ?? [])
  }
}

// MARK: - Manifests

extension SceneWindow {
  /// Every element MiniWhisper named, as "role id | label | value", so one string says both what
  /// a page must hold and that it holds nothing else.
  func expect(manifest: String, sourceLocation: SourceLocation = #_sourceLocation) async {
    let expected = Set(manifest.split(separator: "\n").map {
      $0.trimmingCharacters(in: .whitespaces)
    })
    var lines: [String] = []
    for _ in 0 ..< 400 {
      lines = elements.compactMap(\.manifestLine)
      if lines.count == expected.count, Set(lines) == expected {
        return
      }
      try? await Task.sleep(for: .milliseconds(4))
    }
    Issue.record(
      """
      missing:
      \(expected.subtracting(lines).sorted().joined(separator: "\n"))
      unexpected:
      \(Set(lines).subtracting(expected).sorted().joined(separator: "\n"))
      \(lines.count - Set(lines).count) duplicated
      """, sourceLocation: sourceLocation,
    )
  }
}

private extension Element {
  var isText: Bool {
    [kAXTextFieldRole, kAXTextAreaRole].contains(role)
  }

  var manifestLine: String? {
    guard id.hasPrefix("miniwhisper.") else {
      return nil
    }
    let name = id.dropFirst("miniwhisper.".count)
    return "\(role.dropFirst(2)) \(name)\(isEnabled || !isControl ? "" : " disabled") | \(label) | \(value)"
      .trimmingCharacters(in: .whitespaces)
  }

  /// Text reports itself disabled or not at the platform's whim; only a control's answer counts.
  var isControl: Bool {
    [kAXButtonRole, kAXCheckBoxRole, kAXPopUpButtonRole, kAXMenuButtonRole, kAXTextFieldRole,
     "AXLink"].contains(role)
  }
}
