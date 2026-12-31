import Foundation

/// How `reconcile` announces the messages it finds unnotified.
enum Announcement {
  /// By the age of the oldest (`MissedMessagePolicy`).
  case byAge
  /// As one summary, whatever the age (the end of quiet hours with `digest`); recent messages
  /// that need an acknowledgement still go one by one.
  case summary
  /// Like `summary`, and it says the messages came in during a meeting.
  case meetingSummary
  /// Each one through the queue, whatever the age (the end of quiet hours without `digest`).
  case each
}

/// What happened to a notification while its post was running.
enum InFlightFate {
  case keep
  /// A newer version of the notification is queued and will replace this one.
  case superseded
  /// The user or the server settled it; the notification must not stay on screen.
  case withdrawn
}
