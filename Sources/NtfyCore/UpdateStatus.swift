/// Why this copy does not update itself. The raw values are the stable names of the wire format
/// and of `ntfy-mac update --json`.
public enum UpdateUnavailableReason: String, Sendable, Codable, Hashable, CaseIterable {
  /// The old Homebrew formula copy (Cellar or `opt`); `brew update` moves it to the cask.
  case homebrew
  /// Not Developer-ID signed (a development or ad-hoc build): Sparkle would refuse the update.
  case unsigned
  /// `NTFY_MAC_NO_SELF_UPDATE=1`, or the recorded team could not be read or saved
  /// (`UpdateEligibility.pinFailed`, which the wire does not carry).
  case disabled
  /// Signed by another team than the first signed run.
  case teamMismatch = "team-mismatch"
}

/// The state of updating, as the app reports it.
public struct UpdateStatus: Sendable, Codable, Hashable {
  public let channel: InstallChannel
  public let currentVersion: String
  /// The newest version a check found; nil when none was made or it found nothing newer.
  public let latestVersion: String?
  public let updateAvailable: Bool
  /// Set when updating is not possible; then no check ran.
  public let reason: UpdateUnavailableReason?

  public init(
    channel: InstallChannel, currentVersion: String = Version.current,
    latestVersion: String? = nil, updateAvailable: Bool = false,
    reason: UpdateUnavailableReason? = nil
  ) {
    self.channel = channel
    self.currentVersion = currentVersion
    self.latestVersion = latestVersion
    self.updateAvailable = updateAvailable
    self.reason = reason
  }
}

/// The app's updater (Sparkle in production).
public protocol UpdateControlling: Sendable {
  /// Whether updating is possible here and what is known, without a check or a window.
  func status() async -> UpdateStatus
  /// Looks for an update without any UI.
  /// - Throws: `.serverUnreachable` when the check fails or takes too long.
  func probe() async throws(NtfyError) -> UpdateStatus
  /// Starts the interactive flow (Sparkle's own windows) and returns at once.
  func startInteractive() async -> UpdateStatus
}

/// Whether updating is possible, from what the install and its signature say.
public struct UpdateEligibility: Sendable, Hashable {
  public let channel: InstallChannel
  public let signing: SigningInfo
  public let pin: TeamPin.Verdict
  /// Nil when updating is possible.
  public let reason: UpdateUnavailableReason?
  /// The team pin could not be read or saved, which alone turned updating off.
  public let pinFailed: Bool

  /// The Team ID to record now (first Developer-ID-signed run), if any.
  public var teamToRecord: String? {
    if !pinFailed, case .record(let team) = pin { return team }
    return nil
  }

  public static func evaluate(
    channel: InstallChannel, disabled: Bool, signing: SigningInfo, recordedTeam: String?
  ) -> UpdateEligibility {
    let pin = TeamPin.evaluate(
      recorded: recordedTeam, current: signing.developerID ? signing.teamID : nil)
    let reason: UpdateUnavailableReason? =
      if channel == .homebrew {
        .homebrew
      } else if disabled {
        .disabled
      } else if pin == .unsigned {
        .unsigned
      } else if pin == .mismatch {
        .teamMismatch
      } else {
        nil
      }
    return UpdateEligibility(
      channel: channel, signing: signing, pin: pin, reason: reason, pinFailed: false)
  }

  /// `evaluate` against the stored pin, recording the Team ID of a first signed run. Fails
  /// closed: a pin that cannot be read is never written over, and one that cannot be read or
  /// saved turns updating off.
  public static func pinned(
    channel: InstallChannel, disabled: Bool, signing: SigningInfo, pins: any TeamPinStoring,
    log: (String) -> Void
  ) -> UpdateEligibility {
    var recorded: String?
    var readFailed = false
    do throws(NtfyError) {
      recorded = try pins.recorded()
    } catch {
      log("team pin not read: \(error)")
      readFailed = true
    }
    let result = evaluate(
      channel: channel, disabled: disabled, signing: signing, recordedTeam: recorded)
    guard result.reason == nil else { return result }
    if readFailed { return result.pinFailure() }
    guard let team = result.teamToRecord else { return result }
    do throws(NtfyError) {
      try pins.record(team)
    } catch {
      // Not recorded means not pinned; updating is not worth that.
      log("team pin not recorded: \(error)")
      return result.pinFailure()
    }
    return result
  }

  private func pinFailure() -> UpdateEligibility {
    UpdateEligibility(
      channel: channel, signing: signing, pin: pin, reason: .disabled, pinFailed: true)
  }
}
