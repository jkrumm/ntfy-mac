import Foundation
import NtfyCore

extension SettingsModel {
  // MARK: Meetings

  public func setMeetingMode(_ mode: MeetingMode) async {
    await write { $0.meeting.mode = mode }
  }

  public func setMeetingUrgentBypass(_ bypass: Bool) async {
    await write { $0.meeting.urgentBypass = bypass }
  }
}
