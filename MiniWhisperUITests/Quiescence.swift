import AppKit
import ObjectiveC.runtime
import XCTest

// MARK: - Quiescence

/// After every synthesized event, XCTest waits for the app to report itself idle — animations
/// finished, run loop drained — before returning. That wait costs 200–400 ms per keystroke and
/// buys synchronization this suite does not use: every claim here is polled until it holds, so
/// idle-ness proves nothing a poll does not. The wait is disabled by replacing the private
/// quiescence methods with no-ops; if an Xcode update renames them, the suite gets slower but
/// stays correct, and the unmatched-selector assertion below says so.
enum Quiescence {
  static let disabled: Bool = {
    guard let processClass = objc_getClass("XCUIApplicationProcess") as? AnyClass else {
      return false
    }
    var matched = false
    for selector in [
      "waitForQuiescenceIncludingAnimationsIdle:",
      "waitForQuiescenceIncludingAnimationsIdle:isPreEvent:",
    ] {
      guard let method = class_getInstanceMethod(processClass, NSSelectorFromString(selector))
      else {
        continue
      }
      let noop: @convention(block) (AnyObject, Bool, Bool) -> Void = { _, _, _ in }
      method_setImplementation(method, imp_implementationWithBlock(noop))
      matched = true
    }
    return matched
  }()
}
