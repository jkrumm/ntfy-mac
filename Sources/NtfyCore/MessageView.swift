import Foundation

public struct MessageAttachmentView: Encodable, Sendable, Equatable {
  public let name: String?
  public let url: String
  public let type: String?
  public let size: Int64?

  public init(name: String?, url: String, type: String?, size: Int64?) {
    self.name = name
    self.url = url
    self.type = type
    self.size = size
  }

  private enum CodingKeys: String, CodingKey { case name, url, type, size }

  public func encode(to encoder: any Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)
    try container.encode(name, forKey: .name)
    try container.encode(url, forKey: .url)
    try container.encode(type, forKey: .type)
    try container.encode(size, forKey: .size)
  }
}

/// A stored message as `--json` consumers and the app's JSON export see it. The field names are a
/// stable contract; absent values are `null`, never missing.
public struct MessageView: Encodable, Sendable, Equatable {
  public let topic: String
  public let id: String
  public let time: Date
  public let title: String?
  public let message: String
  public let priority: Int
  public let tags: [String]
  public let read: Bool
  public let acknowledged: Bool
  public let click: String?
  public let attachments: [MessageAttachmentView]

  private enum CodingKeys: String, CodingKey {
    case topic, id, time, title, message, priority, tags, read, acknowledged, click, attachments
  }

  public init(_ stored: StoredMessage) {
    let message = stored.message
    topic = message.topic
    id = message.id
    time = message.time
    title = message.title
    self.message = message.body
    priority = message.priority.rawValue
    tags = message.tags
    read = stored.isRead
    acknowledged = stored.isAcknowledged
    click = message.click?.absoluteString
    attachments =
      message.attachment.map {
        [
          MessageAttachmentView(
            name: $0.name, url: $0.url.absoluteString, type: $0.mimeType, size: $0.size)
        ]
      } ?? []
  }

  public func encode(to encoder: any Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)
    try container.encode(topic, forKey: .topic)
    try container.encode(id, forKey: .id)
    try container.encode(time, forKey: .time)
    try container.encode(title, forKey: .title)
    try container.encode(message, forKey: .message)
    try container.encode(priority, forKey: .priority)
    try container.encode(tags, forKey: .tags)
    try container.encode(read, forKey: .read)
    try container.encode(acknowledged, forKey: .acknowledged)
    try container.encode(click, forKey: .click)
    try container.encode(attachments, forKey: .attachments)
  }
}
