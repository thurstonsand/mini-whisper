import ComposableArchitecture
import Foundation
@testable import MiniWhisper
import Testing

/// One feature on its own, live: tests send what the user does and look at the state and the
/// outside world afterwards. What the feature did to get there is its own business, except for
/// the delegate actions it owes its parent, which are remembered in `sent`.
@MainActor final class Bench<Feature: Reducer> where Feature.Action: Equatable {
  // MARK: Lifecycle

  init(
    _ feature: Feature, _ state: Feature.State,
    _ dependencies: @escaping (inout DependencyValues) -> Void = { _ in },
  ) {
    let log = log
    store = Store(initialState: state) {
      CombineReducers {
        Reduce { _, action in
          log.withValue { $0.append(action) }
          return .none
        }
        feature
      }
    } withDependencies: {
      $0.continuousClock = TestClock()
      dependencies(&$0)
    }
  }

  // MARK: Internal

  let store: Store<Feature.State, Feature.Action>

  var state: Feature.State {
    store.withState(\.self)
  }

  /// Every action so far, for claims about what a parent was told.
  var sent: [Feature.Action] {
    log.value
  }

  func send(_ actions: Feature.Action...) {
    actions.forEach { store.send($0) }
  }

  /// Sends an action and waits for everything it started to end.
  func run(_ action: Feature.Action) async {
    await store.send(action).finish()
  }

  /// Waits for a claim to hold. Every test shares the main actor, so the deadline counts turns of
  /// it, not seconds: whatever holds up the claim holds up the count.
  func until(
    _ claim: String, sourceLocation: SourceLocation = #_sourceLocation,
    _ holds: (Feature.State) -> Bool,
  ) async {
    for _ in 0 ..< 2000 {
      if holds(state) {
        return
      }
      try? await Task.sleep(for: .milliseconds(1))
    }
    Issue.record("Never: \(claim)\nafter \(sent)", sourceLocation: sourceLocation)
  }

  // MARK: Private

  private let log = Locked<[Feature.Action]>([])
}
