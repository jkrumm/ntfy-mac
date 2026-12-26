/// How this copy of ntfy-mac was installed, as the CLI's JSON and the IPC reply name it.
public enum InstallChannel: String, Sendable, Codable, Hashable {
  /// The curl installer, a manual download or the Homebrew cask. The app updates itself (Sparkle).
  case direct
}
