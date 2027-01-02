import Foundation
import Testing

extension Trait where Self == ConditionTrait {
  /// A suite that `scripts/view-tests.sh` runs in processes of its own: the run of every other suite
  /// (`VIEW_TESTS_REST`) leaves it out.
  static var ownProcess: Self {
    .enabled(
      if: ProcessInfo.processInfo.environment["VIEW_TESTS_REST"] == nil,
      "runs in a process of its own")
  }
}
