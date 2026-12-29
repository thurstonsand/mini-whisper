import AppKit
import XCTest

// MARK: - OnboardingManifestUITests

final class OnboardingManifestUITests: MiniWhisperUITestCase, SurfaceTagged {
  // MARK: Internal

  static let surfaces: Set<Surface> = [.onboarding]

  @MainActor func testOnboardingAccessibilityManifest() throws {
    let app = launch("onboarding-welcome")
    defer { terminate(app) }
    try assertManifest(
      in: app,
      audits: true,
      elements: [
        contract(.window, "miniwhisper.onboarding.window", "Set Up \(appName)"),
        contract(.group, "miniwhisper.onboarding.welcome", "Welcome to \(appName)"),
        contract(
          .staticText, "miniwhisper.onboarding.welcome.title", "Application name", appName,
        ),
        contract(
          .button, "miniwhisper.profiles.card.everyday", "Everyday · Recommended",
          "Selected", isEnabled: true, isActionable: true,
        ),
        contract(
          .button, "miniwhisper.profiles.card.offline", "Offline",
          "Not selected", isEnabled: true, isActionable: true,
        ),
        contract(
          .button, "miniwhisper.profiles.card.accurate", "Most accurate",
          "Not selected", isEnabled: true, isActionable: true,
        ),
        contract(
          .button, "miniwhisper.profiles.card.cerebras", "Fastest cleanup",
          "Not selected", isEnabled: true, isActionable: true,
        ),
        contract(
          .button, "miniwhisper.profiles.card.custom", "Custom",
          "Not selected", isEnabled: true, isActionable: true,
        ),
        contract(
          .staticText, "miniwhisper.onboarding.welcome.model-info", "Model download information",
          "568.3 MB downloads while you finish setup.",
        ),
        contract(
          .button, "miniwhisper.onboarding.download-model", "Download & Continue",
          isEnabled: true, isActionable: true,
        ),
      ],
      mutation: { app in
        app.buttons["miniwhisper.profiles.card.offline"].click()
        self.assertValue("Selected", of: app.buttons["miniwhisper.profiles.card.offline"])
        app.typeKey(.downArrow, modifierFlags: [])
        self.assertValue(
          "1.41 GB downloads while you finish setup.",
          of: app.staticTexts["miniwhisper.onboarding.welcome.model-info"],
        )
        self.assertValue("Selected", of: app.buttons["miniwhisper.profiles.card.accurate"])
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(app.secureTextFields["miniwhisper.onboarding.keys.google"]
          .awaitExistence())
        XCTAssertFalse(app.secureTextFields["miniwhisper.onboarding.keys.elevenlabs"].exists)
      },
    )

    for permission in PermissionManifest.allCases {
      presentScene(permission.scene)
      try assertManifest(
        in: app,
        elements: onboardingRail(permission.railValues) + permissionElements(permission),
      )
    }

    presentScene("onboarding-shortcut")
    try assertManifest(
      in: app,
      elements: onboardingRail(
        ["Complete", "Current", "Available; Downloading Parakeet TDT v2 42%", "Available"],
      ) + [
        contract(.group, "miniwhisper.onboarding.shortcut", "Activation shortcut setup"),
        contract(
          .staticText, "miniwhisper.onboarding.shortcut.title", "Shortcut heading",
          "Choose your shortcut",
        ),
        contract(
          .staticText, "miniwhisper.onboarding.shortcut.summary", "Shortcut information",
          "Every dictation starts here.",
        ),
        contract(.button, "miniwhisper.onboarding.shortcut.preset.0", "Right ⌥", "Selected"),
        contract(.button, "miniwhisper.onboarding.shortcut.preset.1", "Right ⌘", "Not selected"),
        contract(.button, "miniwhisper.onboarding.shortcut.preset.2", "🌐", "Not selected"),
        contract(
          .button,
          "miniwhisper.onboarding.shortcut.preset.3",
          "Left ⌃ Left ⌥ Space",
          "Not selected",
        ),
        contract(
          .button, "miniwhisper.onboarding.shortcut.binding", "Dictation shortcut", "Right ⌥",
          isEnabled: true, isActionable: true,
        ),
        contract(
          .staticText, "miniwhisper.onboarding.shortcut.binding.state",
          "Dictation shortcut ring", "Ring off",
        ),
        contract(
          .button, "miniwhisper.onboarding.shortcut.continue", "Continue", isEnabled: true,
          isActionable: true,
        ),
      ],
    )

    presentScene("onboarding-model")
    try assertManifest(
      in: app,
      elements: onboardingRail([
        "Complete",
        "Complete",
        "Current; Downloading Parakeet TDT v2 42%",
        "Available",
      ]) +
        [
          contract(.group, "miniwhisper.onboarding.model", "Speech model setup"),
          contract(
            .staticText, "miniwhisper.onboarding.model.title", "Model setup heading",
            "Prepare Parakeet TDT v2",
          ),
          contract(
            .staticText, "miniwhisper.onboarding.model.summary", "Model setup information",
            "Downloads once, then runs on this Mac.",
          ),
          contract(
            .staticText, "miniwhisper.onboarding.model.status", "Model status",
            "Parakeet TDT v2",
          ),
          contract(
            .progressIndicator, "miniwhisper.onboarding.model-progress", "Model download", "0.42",
          ),
        ],
    )

    presentScene("onboarding-model-offline")
    assertValue("Current; Downloading models 30%",
                of: app.buttons["miniwhisper.onboarding.rail.model"])
    for (key, page) in [("1", "permissions"), ("2", "shortcut"), ("3", "model"), ("4", "try-it")] {
      app.typeKey(XCUIKeyboardKey(key), modifierFlags: [.command])
      XCTAssertTrue(app.groups["miniwhisper.onboarding.\(page)"].awaitExistence())
    }
    postAgentMutation("model-ready", value: "")
    assertValue("Available; Downloading models 62%",
                of: app.buttons["miniwhisper.onboarding.rail.model"])

    presentScene("onboarding-try-it")
    try assertManifest(
      in: app,
      elements: onboardingRail(["Complete", "Complete", "Complete", "Current"]) + [
        contract(.group, "miniwhisper.onboarding.try-it", "Try \(appName)"),
        contract(
          .staticText, "miniwhisper.onboarding.try-it.title", "Try it heading", "Give it a try",
        ),
        contract(.textField, "miniwhisper.onboarding.try-it.text", "Try dictation", ""),
        contract(
          .staticText, "miniwhisper.onboarding.try-it.key", "Dictation shortcut", "Right ⌥",
        ),
        contract(.staticText, "miniwhisper.onboarding.gesture.Hold", "Hold", "Idle"),
        contract(.staticText, "miniwhisper.onboarding.gesture.Double-tap", "Double-tap", "Idle"),
        contract(
          .button,
          "miniwhisper.onboarding.ready.finish",
          "Start Dictating",
          isEnabled: false,
        ),
        contract(
          .button, "miniwhisper.onboarding.try-it.skip", "Skip test dictation", isEnabled: true,
          isActionable: true,
        ),
        contract(
          .staticText, "miniwhisper.onboarding.try-it.skip.state", "Skip ring", "Ring off",
        ),
      ],
    )

    presentScene("onboarding-ready")
    try assertManifest(
      in: app,
      elements: onboardingRail(["Complete", "Complete", "Complete", "Complete"]) + [
        contract(.group, "miniwhisper.onboarding.try-it", "Try \(appName)"),
        contract(
          .staticText, "miniwhisper.onboarding.try-it.title", "Try it heading", "Give it a try",
        ),
        contract(
          .textField, "miniwhisper.onboarding.try-it.text", "Try dictation",
          "MiniWhisper is ready.",
        ),
        contract(
          .staticText, "miniwhisper.onboarding.try-it.key", "Dictation shortcut", "Right ⌥",
        ),
        contract(.staticText, "miniwhisper.onboarding.gesture.Hold", "Hold", "Idle"),
        contract(.staticText, "miniwhisper.onboarding.gesture.Double-tap", "Double-tap", "Idle"),
        contract(
          .button, "miniwhisper.onboarding.ready.finish", "Start Dictating", isEnabled: true,
          isActionable: true,
        ),
      ],
    )
    assertKeyboardFocus(on: app.tryItEditor)
    app.typeKey(.tab, modifierFlags: [])
    assertKeyboardFocus(on: app.buttons["miniwhisper.onboarding.ready.finish"])
    app.typeKey(.return, modifierFlags: [])
    XCTAssertTrue(app.groups["miniwhisper.onboarding.try-it"].awaitNonExistence())
  }

  // MARK: Private

  private func onboardingRail(_ values: [String]) -> [AccessibilityContract] {
    [
      contract(.window, "miniwhisper.onboarding.window", "Set Up \(appName)"),
      contract(.group, "miniwhisper.onboarding.rail", "Setup steps"),
      contract(.staticText, "miniwhisper.onboarding.rail.brand", "Application name", appName),
      contract(
        .staticText, "miniwhisper.onboarding.rail.tagline", "Application description",
        "fast and accurate dictation",
      ),
      // Every scene here runs the default profile with its key already stored.
      contract(
        .button, "miniwhisper.onboarding.rail.keys", "API Key", "Complete", isEnabled: true,
        isActionable: true,
      ),
      contract(
        .button, "miniwhisper.onboarding.rail.permissions", "Permissions", values[0],
        isEnabled: true, isActionable: true,
      ),
      contract(
        .button, "miniwhisper.onboarding.rail.shortcut", "Shortcut", values[1], isEnabled: true,
        isActionable: true,
      ),
      contract(
        .button, "miniwhisper.onboarding.rail.model", "Speech Model", values[2], isEnabled: true,
        isActionable: true,
      ),
      contract(
        .button, "miniwhisper.onboarding.rail.try-it", "Try It", values[3], isEnabled: true,
        isActionable: true,
      ),
    ]
  }

  private func permissionElements(_ manifest: PermissionManifest) -> [AccessibilityContract] {
    let action = manifest.action
    let statuses = manifest.statuses
    var elements = [
      contract(.group, "miniwhisper.onboarding.permissions", "Permissions setup"),
      contract(
        .staticText, "miniwhisper.onboarding.permissions.title", "Permissions heading",
        "Allow dictation access",
      ),
      contract(
        .staticText, "miniwhisper.onboarding.permission.microphone", "Microphone",
        "Records your voice while you dictate",
      ),
      contract(
        .staticText, "miniwhisper.onboarding.permission.microphone.status", "Microphone status",
        statuses[0],
      ),
      contract(
        .staticText, "miniwhisper.onboarding.permission.accessibility", "Accessibility",
        "Watches for your shortcut and pastes where you're typing",
      ),
      contract(
        .staticText, "miniwhisper.onboarding.permission.accessibility.status",
        "Accessibility status", statuses[1],
      ),
      contract(
        .staticText, "miniwhisper.onboarding.permission.screen-recording", "Screen Recording",
        "Lets cleanup read the current window to pick up context for spelling",
      ),
      contract(
        .staticText, "miniwhisper.onboarding.permission.screen-recording.status",
        "Screen Recording status", "Optional",
      ),
      contract(
        .button, "miniwhisper.onboarding.permission.screen-recording.action",
        "Grant Screen Recording", isEnabled: true, isActionable: true,
      ),
      contract(
        .staticText, "miniwhisper.onboarding.permissions.guidance", "Permissions guidance",
        manifest.guidance,
      ),
    ]
    elements.append(
      contract(.button, action.identifier, action.label, isEnabled: true, isActionable: true),
    )
    return elements
  }
}

// MARK: - PermissionAction

private enum PermissionAction {
  case microphone
  case accessibility

  // MARK: Internal

  var identifier: String {
    switch self {
    case .microphone:
      "miniwhisper.onboarding.permission.microphone.action"
    case .accessibility:
      "miniwhisper.onboarding.permission.accessibility.action"
    }
  }

  var label: String {
    switch self {
    case .microphone:
      "Grant Microphone"
    case .accessibility:
      "Grant Accessibility"
    }
  }
}

// MARK: - PermissionManifest

private enum PermissionManifest: CaseIterable {
  case microphone
  case accessibility

  // MARK: Internal

  var scene: String {
    switch self {
    case .microphone:
      "onboarding-permissions-microphone"
    case .accessibility:
      "onboarding-permissions-accessibility"
    }
  }

  var action: PermissionAction {
    switch self {
    case .microphone:
      .microphone
    case .accessibility:
      .accessibility
    }
  }

  var statuses: [String] {
    switch self {
    case .microphone:
      ["Required", "Required"]
    case .accessibility:
      ["Granted", "Required"]
    }
  }

  var guidance: String {
    "Grant the required permissions to continue"
  }

  var railValues: [String] {
    ["Current", "Available", "Available; Downloading Parakeet TDT v2 42%", "Available"]
  }
}
