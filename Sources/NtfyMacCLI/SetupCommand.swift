import ArgumentParser
import Foundation
import NtfyCore
import NtfyIPC

struct SetupCommand: CLICommand {
  static let configuration = CommandConfiguration(
    commandName: "setup", abstract: "Connect ntfy-mac to your ntfy server.",
    discussion: """
      Without options, an interactive wizard asks for the URL and token (terminal only). With no
      stored token, an empty token offers public topics without an account.
      --anonymous reads public topics without an account. It is refused while a token is stored,
      because that token would go to the new server; --forget-token deletes it.
      A topic name works like a password, so a URL of another server drops the topics added for
      the previous one and names them; --keep-topics takes them along.
        ntfy-mac setup --anonymous --url https://ntfy.sh --topic builds
      """
  )

  @Option(name: .long, help: "The ntfy server URL.") var url: String?
  @Option(name: .long, help: "An access token for the server.") var token: String?
  @Flag(name: .long, help: "Read public topics without an account; needs --url.")
  var anonymous = false
  @Option(
    name: .customLong("topic"), help: "With --anonymous: a topic to read.")
  var topics: [String] = []
  @Flag(name: .long, help: "With --anonymous: delete the stored token.")
  var forgetToken = false
  @Flag(name: .long, help: "Keep the added topics when the URL is another server.")
  var keepTopics = false
  @OptionGroup var output: OutputOptions

  static let loginItemHint = "Start ntfy-mac at login with: ntfy-mac login-item on"

  func validate() throws {
    try validateMode()
    for topic in topics { try validateTopic(topic) }
    if let url {
      do {
        _ = try ServerURL.parse(url)
      } catch let failure as CLIFailure {
        throw ValidationError(failure.message)
      }
    }
    if let token, token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
      throw ValidationError("--token must not be empty.")
    }
  }

  private func validateMode() throws {
    if anonymous {
      guard token == nil else {
        throw ValidationError("--anonymous and --token cannot be used together.")
      }
      guard url != nil else { throw ValidationError("--anonymous needs --url.") }
      return
    }
    guard topics.isEmpty, !forgetToken else {
      throw ValidationError("--topic and --forget-token need --anonymous.")
    }
    guard (url == nil) == (token == nil) else {
      throw ValidationError("--url and --token must both be provided.")
    }
  }

  func execute(_ environment: CLIEnvironment, _ out: Output) async throws {
    let setup = ServerSetup(environment: environment, out: out)
    let report: ServerSetup.Report
    if let url, anonymous {
      report = try await setup.connectPublic(
        url: ServerURL.parse(url), topics: topics, forgetToken: forgetToken,
        keepTopics: keepTopics)
    } else if let url, let token {
      report = try await setup.connect(
        url: ServerURL.parse(url), token: token, keepTopics: keepTopics)
    } else {
      guard environment.terminal.isInteractive else {
        throw CLIFailure.usage(
          "setup needs a terminal to ask questions. "
            + "Pass them instead: ntfy-mac setup --url <url> --token <token>")
      }
      report = try await SetupWizard(
        setup: setup, prompter: environment.prompter, out: out, keepTopics: keepTopics
      ).run()
    }
    var lines = ["Configured: \(report.url) (\(report.topics.count) topic(s))"]
    if !report.droppedTopics.isEmpty {
      lines.append(
        "Not carried over from the previous server: "
          + "\(report.droppedTopics.joined(separator: ", ")). "
          + "Add one here with: ntfy-mac subscribe <topic>")
    }
    lines.append(Self.loginItemHint)
    out.result(report, text: lines.joined(separator: "\n"))
  }
}
