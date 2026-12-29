import Foundation

/// A value both a test and the effects it set going can touch.
@dynamicMemberLookup final class Locked<Value>: @unchecked Sendable {
  // MARK: Lifecycle

  init(_ value: Value) {
    stored = value
  }

  // MARK: Internal

  var value: Value {
    lock.withLock { stored }
  }

  subscript<Member>(dynamicMember path: KeyPath<Value, Member>) -> Member {
    lock.withLock { stored[keyPath: path] }
  }

  func setValue(_ value: Value) {
    lock.withLock { stored = value }
  }

  func withValue<Answer>(_ body: (inout Value) throws -> Answer) rethrows -> Answer {
    try lock.withLock { try body(&stored) }
  }

  // MARK: Private

  private let lock = NSLock()
  private var stored: Value
}
