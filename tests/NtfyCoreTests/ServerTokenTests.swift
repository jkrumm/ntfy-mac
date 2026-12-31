import Foundation
import Testing

@testable import NtfyCore

@Suite struct ServerTokenTests {
  private let saved = ServerToken(token: "tk", address: "https://ntfy.example.com")

  private func resolve(_ url: String?, env: ConfigEnvironment = .init(), anonymous: Bool = false)
    throws -> SettingsResolution
  {
    try ConfigResolver.resolve(
      config: Config(url: url, anonymous: anonymous), keychainToken: saved, environment: env)
  }

  @Test(arguments: [
    "https://other.example.com", "http://ntfy.example.com", "https://ntfy.example.com:8443",
  ])
  func anotherOriginGetsNoToken(_ address: String) throws {
    let url = try #require(URL(string: address))
    #expect(try resolve(address) == .tokenNeeded(url))
    #expect(try resolve(nil, env: ConfigEnvironment(url: address)) == .tokenNeeded(url))
  }

  @Test func theSameOriginKeepsIt() throws {
    for address in ["https://NTFY.example.com:443/", "https://ntfy.example.com/path"] {
      guard case .configured(let settings) = try resolve(address) else {
        Issue.record("not configured for \(address)")
        continue
      }
      #expect(settings.token == "tk")
    }
    #expect(
      ServerToken(token: "t", address: "http://a.example.com").belongs(to: "https://a.example.com"))
  }

  @Test func anotherOriginStillTakesWhatWasGivenForIt() throws {
    let other = "https://other.example.com"
    guard case .configured(let fromEnv) = try resolve(other, env: ConfigEnvironment(token: "env")),
      case .configured(let open) = try resolve(other, anonymous: true)
    else {
      Issue.record("expected settings")
      return
    }
    #expect(fromEnv.token == "env")
    #expect(open.token == nil)
  }
}
