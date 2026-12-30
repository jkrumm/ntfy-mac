import ArgumentParser
import Foundation

struct SchemaCommand: CLICommand {
  static let configuration = CommandConfiguration(
    commandName: "schema", abstract: "Describe every command, flag, exit code and error code.",
    discussion: """
      With --json: one document with the full command tree (arguments with type, default, range,
      required, repeatable; what each command needs from the app, server and files; its error
      codes) plus the stable exit and error code lists. Keys are sorted, so the output is
      deterministic. Without --json: a compact usage listing.

      With a command name: only that command, with its subcommands.
      """)

  @Argument(help: "Only this top-level command and its subcommands.") var command: String?
  @OptionGroup var output: OutputOptions

  func execute(_ environment: CLIEnvironment, _ out: Output) async throws {
    let schema: SchemaDocument
    do {
      schema = try SchemaBuilder.build(root: NtfyMac.self)
    } catch {
      throw CLIFailure.runtime("error", "Cannot read the command definitions: \(error)")
    }
    guard let command else {
      out.result(schema, text: schema.compactText())
      return
    }
    guard let entry = schema.commands.first(where: { $0.name == command }) else {
      throw CLIFailure.usage("Unknown command: \(command). Run: ntfy-mac schema")
    }
    out.result(
      CommandDocument(schemaVersion: schema.schemaVersion, command: entry),
      text: entry.usageLines().joined(separator: "\n"))
  }

  private struct CommandDocument: Encodable {
    let schemaVersion: Int
    let command: CommandSchema
  }
}
