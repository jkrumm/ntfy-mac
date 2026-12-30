/// The last `capacity` messages something happened to, oldest dropped first. In memory only.
struct RecentRefs: Sendable {
  static let defaultCapacity = 500

  private let capacity: Int
  private var known: Set<MessageRef> = []
  private var order: [MessageRef] = []

  init(capacity: Int = RecentRefs.defaultCapacity) {
    self.capacity = max(capacity, 1)
  }

  func contains(_ ref: MessageRef) -> Bool { known.contains(ref) }

  mutating func insert(_ ref: MessageRef) {
    guard known.insert(ref).inserted else { return }
    order.append(ref)
    if order.count > capacity { known.remove(order.removeFirst()) }
  }
}
