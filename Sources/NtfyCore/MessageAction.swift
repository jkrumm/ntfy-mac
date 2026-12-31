import Foundation

/// An action button a sender attached to a message.
public struct MessageAction: Sendable, Hashable, Codable {
  public enum Kind: Sendable, Hashable, Codable {
    case view, http, broadcast, copy
    /// An option of a question asked on this Mac. No name a server sends yields it, see `storedAnswer`.
    case answer
    case unknown(String)

    /// How `answer` is written to the history. The name a server would send stays `unknown`, and so
    /// does this one when it arrives as a name, so no server can put an answer button on a message.
    private static let storedAnswer = "ntfy-mac/answer"

    public init(name: String) {
      switch name {
      case "view": self = .view
      case "http": self = .http
      case "broadcast": self = .broadcast
      case "copy": self = .copy
      default: self = .unknown(name)
      }
    }

    public var name: String {
      switch self {
      case .view: "view"
      case .http: "http"
      case .broadcast: "broadcast"
      case .copy: "copy"
      case .answer: "answer"
      case .unknown(let name): name
      }
    }

    public init(from decoder: any Decoder) throws {
      let stored = try decoder.singleValueContainer().decode(String.self)
      self = stored == Self.storedAnswer ? .answer : Self(name: stored)
    }

    public func encode(to encoder: any Encoder) throws {
      var container = encoder.singleValueContainer()
      switch self {
      case .answer: try container.encode(Self.storedAnswer)
      case .unknown(Self.storedAnswer): try container.encode("answer")
      default: try container.encode(name)
      }
    }
  }

  public let id: String?
  public let kind: Kind
  public let label: String
  public let url: URL?
  public let method: String?
  public let headers: [String: String]
  public let body: String?
  /// The text a `copy` action puts on the clipboard.
  public let value: String?
  /// The sender wants the notification cleared once the action ran.
  public let clear: Bool

  public init(
    id: String? = nil,
    kind: Kind,
    label: String,
    url: URL? = nil,
    method: String? = nil,
    headers: [String: String] = [:],
    body: String? = nil,
    value: String? = nil,
    clear: Bool = false
  ) {
    self.id = id
    self.kind = kind
    self.label = label
    self.url = url
    self.method = method
    self.headers = headers
    self.body = body
    self.value = value
    self.clear = clear
  }

  public init(from decoder: any Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    id = try container.decodeIfPresent(String.self, forKey: .id)
    kind = try container.decode(Kind.self, forKey: .kind)
    label = try container.decode(String.self, forKey: .label)
    url = try container.decodeIfPresent(URL.self, forKey: .url)
    method = try container.decodeIfPresent(String.self, forKey: .method)
    headers = try container.decodeIfPresent([String: String].self, forKey: .headers) ?? [:]
    body = try container.decodeIfPresent(String.self, forKey: .body)
    value = try container.decodeIfPresent(String.self, forKey: .value)
    clear = try container.decodeIfPresent(Bool.self, forKey: .clear) ?? false
  }
}
