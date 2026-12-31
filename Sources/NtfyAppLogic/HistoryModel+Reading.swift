import Foundation
import NtfyCore

/// How the window reads the history. Only a new or selected message is read in full; the rest of
/// the loaded list follows the marks. Everything here runs inside `serialized`.
extension HistoryModel {
  static var spinnerDelay: Duration { .milliseconds(200) }

  func reload() async {
    guard let inbox = handles?.inbox else { return }
    do throws(NtfyError) {
      let stored = try await config.load()
      let policy = AcknowledgePolicy(config: stored)
      acknowledgePolicy = policy
      topicSettings = stored.topicSettings
      let filters = filters
      let query = currentQuery(limit: pageSize)
      let summaries = try await inbox.topics()
      let waiting = try await inbox.unacknowledgedCounts(minPriority: policy.minPriority)
      let clearable = try await inbox.unacknowledgedCounts(minPriority: policy.clearThreshold)
      let recentOpen = try await Glance.recentOpenCount(inbox, config: stored, now: clock.now())
      // Open is read whole, without paging.
      let list =
        if filters.openOnly {
          try await openList(in: inbox, config: stored)
        } else if loadedFilters == filters, !loaded.isEmpty {
          try await followed(query, in: inbox)
        } else {
          try await inbox.entries(query)
        }
      let count = filters.openOnly ? list.count : try await inbox.count(query)
      configuredTopics = stored.extraTopics
      topics = summaries
      urgentTopics = Set(waiting.keys)
      openCount = recentOpen
      clearableByTopic = clearable
      resultCount = count
      loadedFilters = filters
      show(list)
    } catch {
      log("history not read: \(error)")
    }
    await followSelection()
  }

  /// The loaded range as it is now: down to the last loaded message, or everything when all of it
  /// was loaded. A message with an older time than the newest one takes its place in it.
  private func followed(_ query: HistoryQuery, in inbox: any HistoryInbox)
    async throws(NtfyError) -> [StoredMessage]
  {
    let end = loaded.count < resultCount ? loaded.last?.position : nil
    let marks = try await inbox.marks(query, through: end)
    let known = Dictionary(
      loaded.map { (MessageKey($0.position), $0) }, uniquingKeysWith: { first, _ in first })
    // Many at once (a catch-up) are cheaper as one read than one by one.
    if marks.count(where: { known[MessageKey($0.position)] == nil }) > pageSize {
      var all = query
      all.limit = marks.count
      return try await inbox.entries(all)
    }
    var list: [StoredMessage] = []
    for mark in marks {
      let key = MessageKey(mark.position)
      if let stored = known[key] {
        list.append(stored.marked(mark))
      } else if let stored = try await inbox.message(topic: key.topic, id: key.id) {
        list.append(stored)
      }
    }
    // Every loaded message went, and older ones may still match.
    if list.isEmpty, end != nil { return try await inbox.entries(query) }
    return list
  }

  func appendPage() async {
    guard let inbox = handles?.inbox, loadedFilters == filters, let last = loaded.last else {
      return await reload()
    }
    do throws(NtfyError) {
      let query = currentQuery(limit: pageSize)
      let page = try await inbox.entries(query, after: last.position)
      let count = try await inbox.count(query)
      let known = Set(loaded.map { MessageKey($0.position) })
      resultCount = count
      show(loaded + page.filter { !known.contains(MessageKey($0.position)) })
    } catch {
      log("history not read: \(error)")
    }
  }

  private func show(_ list: [StoredMessage]) {
    loaded = list
    rows = list.map(MessageRow.init)
    groups = HistoryRow.rows(of: list, calendar: calendar, narrowed: isNarrowing)
    days = HistoryGrouping.days(of: groups, calendar: calendar)
  }

  /// The shown selection's marks come with the list; a message the list does not hold (hidden by
  /// the filters, or gone) is read again. One not on screen yet is left to the read `select` queued.
  private func followSelection() async {
    guard let key = selection, detail?.key == key, let inbox = handles?.inbox else { return }
    if let stored = loaded.first(where: { MessageKey($0.position) == key }) {
      do throws(NtfyError) {
        try await present(stored, key: key, in: inbox)
      } catch {
        log("group not read: \(error)")
      }
    } else {
      await readSelection(key)
    }
  }

  func readSelection(_ key: MessageKey) async {
    // A newer selection has its own read queued.
    guard selection == key, let inbox = handles?.inbox else { return }
    do throws(NtfyError) {
      let stored = try await inbox.message(topic: key.topic, id: key.id)
      guard selection == key else { return }
      if let stored {
        try await present(stored, key: key, in: inbox)
      } else {
        clearSelection()
      }
    } catch {
      log("message not read: \(error)")
      guard selection == key else { return }
      detailFailure = ActionFailure.text("Message not opened", error)
      stopSpinner()
    }
  }

  private func present(_ stored: StoredMessage, key: MessageKey, in inbox: any HistoryInbox)
    async throws(NtfyError)
  {
    let group = try await group(of: stored, in: inbox)
    var answer: String?
    if stored.message.isQuestion {
      let id = NtfyMessage.answerID(for: key.id)
      answer = try await inbox.message(topic: key.topic, id: id)?.message.body
    }
    guard selection == key else { return }
    shownGroup = group
    detail = MessageDetail(stored, answer: answer, now: clock.now())
    detailFailure = nil
    stopSpinner()
  }

  func startSpinner() {
    stopSpinner()
    spinnerTask = Task {
      do { try await clock.sleep(for: Self.spinnerDelay) } catch { return }
      guard !Task.isCancelled else { return }
      showsDetailSpinner = true
    }
  }

  func stopSpinner() {
    spinnerTask?.cancel()
    spinnerTask = nil
    showsDetailSpinner = false
  }
}

extension MessageKey {
  fileprivate init(_ position: HistoryPosition) {
    self.init(topic: position.topic, id: position.id)
  }
}
