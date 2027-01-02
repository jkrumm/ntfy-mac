import Foundation
import Testing

@testable import NtfyMacCLI

/// The files that tell a coding agent how to reach the person at this Mac.
struct AgentDocsTests {
  private static let root = URL(filePath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

  private func text(_ path: String) throws -> String {
    try String(contentsOf: Self.root.appending(path: path), encoding: .utf8)
  }

  /// The lines inside the fenced blocks of one language.
  private func blocks(_ language: String, in text: some StringProtocol) -> [String] {
    var blocks: [String] = []
    var open: [String]?
    for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
      if let lines = open {
        if line == "```" {
          blocks.append(lines.joined(separator: "\n"))
          open = nil
        } else {
          open = lines + [String(line)]
        }
      } else if line == "```\(language)" {
        open = []
      }
    }
    return blocks
  }

  @Test func theClaudeCodeHookParses() throws {
    let usage = try text("docs/usage.md")
    let heading = try #require(usage.range(of: "\n## Claude Code\n"))
    let rest = usage[heading.upperBound...]
    let section = rest[..<(rest.range(of: "\n## ")?.lowerBound ?? rest.endIndex)]
    let block = try #require(blocks("json", in: section).first)
    let settings = try JSONSerialization.jsonObject(with: Data(block.utf8)) as? [String: Any]
    let hooks = settings?["hooks"] as? [String: Any]
    let entry = try #require((hooks?["Notification"] as? [[String: Any]])?.first)
    #expect(entry["matcher"] as? String == "permission_prompt|idle_prompt|agent_needs_input")
    let command = (entry["hooks"] as? [[String: Any]])?.first?["command"] as? String
    #expect(command == "ntfy-mac notify --json")
  }

  @Test func aNotificationHookPayloadBecomesANotification() throws {
    let recorded = #"""
      {"session_id":"a","cwd":"/tmp/p","hook_event_name":"Notification",\#
      "message":"Claude needs your permission to use Bash","title":"Permission needed",\#
      "notification_type":"permission_prompt"}
      """#
    let payload = try NotifyInput.payload(json: Data(recorded.utf8))
    #expect(payload.title == "Permission needed")
    #expect(payload.body == "Claude needs your permission to use Bash")
  }

  @Test func theSkillIsShortAndItsCommandsParse() throws {
    let skill = try text("skills/ntfy-mac/SKILL.md")
    let lines = skill.split(separator: "\n", omittingEmptySubsequences: false)
    #expect(lines.count < 60)
    #expect(lines.first == "---")
    let frontMatter = lines.dropFirst().prefix { $0 != "---" }
    #expect(frontMatter.contains("name: ntfy-mac"))
    #expect(
      frontMatter.contains(
        "description: \"Reach the person at this Mac: ask a question and get the answer, "
          + "or send a notification. Also set ntfy-mac up.\""))

    let commands = blocks("sh", in: skill).flatMap { $0.split(separator: "\n") }
      .filter { $0.contains("ntfy-mac") }
    #expect(!commands.isEmpty)
    for command in commands {
      let words = ExampleWords.split(String(command))
      #expect(words.first == "ntfy-mac", "\(command)")
      #expect(!command.contains("<") && !words.contains("--help"), "\(command)")
      #expect(throws: Never.self, "\(command)") {
        _ = try NtfyMac.parseAsRoot(Array(words.dropFirst()))
      }
    }
  }

  @Test func llmsNamesAskBeforeWait() throws {
    let llms = try text("llms.txt")
    let ask = try #require(llms.range(of: "ntfy-mac ask "))
    let wait = try #require(llms.range(of: "ntfy-mac wait "))
    #expect(ask.lowerBound < wait.lowerBound)
    #expect(llms.contains("skills/ntfy-mac/SKILL.md"))
  }
}
