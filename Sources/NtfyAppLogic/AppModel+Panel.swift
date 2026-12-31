import Foundation
import NtfyCore

/// Why nothing arrives, for the strip at the top of the panel.
public struct ReceptionProblem: Sendable, Hashable {
  public enum Remedy: Sendable, Hashable { case reconnect, settings }

  public let text: String
  /// Nil when only time helps: the app opens the history again by itself.
  public let remedy: Remedy?
}

/// What the header, the notices and the list of the menu bar panel say.
extension AppModel {
  public var panel: PanelContent? { glance.map(PanelContent.init) }

  /// The panel's first line. "Nothing needs you" is only said while messages can arrive.
  public var verdict: String {
    if let glance, !glance.open.isEmpty { return glance.verdict }
    if receptionProblem != nil { return "Not receiving" }
    if connection == .notConfigured, glance?.newCount ?? 0 == 0 { return "No server yet" }
    if connection == .noTopics, glance?.newCount ?? 0 == 0 { return "No topics yet" }
    return glance?.verdict ?? "ntfy-mac"
  }

  /// The line under the verdict: what holds notifications back, else the connection.
  public func statusLine(now: Date) -> String {
    if let holdText = holdText(now: now) { return holdText }
    switch connection {
    case .notConfigured: return "Scripts on this Mac can already notify you"
    case .needsAttention, .historyUnavailable: return "Not connected"
    case .noTopics: return connection.title
    case .connecting, .connected, .retrying, .offline, .sleeping: break
    }
    guard let last = recent.first?.time else { return connection.title }
    let age = PanelText.age(of: last, now: now)
    return "\(connection.title), last message \(age == "now" ? "just now" : "\(age) ago")"
  }

  /// Notifications are held back by something the user started, which `endHold` ends.
  public var canEndHold: Bool { pausedUntil != nil || isPresentingOverride }

  /// Ends the pause, or the presenting when nothing is paused.
  public func endHold() async {
    if pausedUntil != nil {
      await resume()
    } else {
      await setPresenting(false)
    }
  }

  /// Notifications are held back.
  public var isHolding: Bool { pausedUntil != nil || meetingActive }

  /// A connection that is lost for two minutes, or one that retrying cannot bring back.
  public var receptionProblem: ReceptionProblem? {
    guard connection.isAlarming || isCutOff, let lostAt else { return nil }
    let reason: String
    var remedy: ReceptionProblem.Remedy? = .reconnect
    switch connection {
    case .needsAttention(let why): (reason, remedy) = (why, .settings)
    case .historyUnavailable(let why): (reason, remedy) = (why, nil)
    case .offline: reason = "No network"
    case .connecting, .retrying: reason = "The server does not answer"
    case .connected, .notConfigured, .sleeping, .noTopics: return nil
    }
    let since = PanelText.clock(lostAt, now: clock.now(), calendar: calendar)
    return ReceptionProblem(text: "Not receiving since \(since). \(reason).", remedy: remedy)
  }

  /// A stretch without reception that ended after the look before this one.
  public var gapNotice: String? {
    guard let lastGap, let glance, lastGap.to > glance.since, lastGap.to != dismissedGap else {
      return nil
    }
    return GapNotice.panelText(lastGap)
  }

  public func dismissGapNotice() { dismissedGap = lastGap?.to }

  /// What a calm return says instead of a digest.
  public var awayLine: String? {
    guard let away else { return nil }
    let noun = away.count == 1 ? "message" : "messages"
    return "While away: \(away.count) \(noun) since \(clockText(away.since)), nothing new needs you"
  }

  /// For the UI snapshots; the app gets it from the digest when the panel opens.
  public func show(_ calm: CalmReturn) { away = calm }

  /// "New since 18:04".
  public func clockText(_ date: Date) -> String {
    PanelText.clock(date, now: clock.now(), calendar: calendar)
  }

  private func holdText(now: Date) -> String? {
    if let pausedUntil { return "Paused until \(end(pausedUntil, now: now))" }
    if let presentingUntil { return "Presenting until \(end(presentingUntil, now: now))" }
    return meetingActive ? "In a meeting, notifications wait" : nil
  }

  private func end(_ date: Date, now: Date) -> String {
    PauseWindow.isIndefinite(date)
      ? "you resume" : PanelText.clock(date, now: now, calendar: calendar)
  }
}
