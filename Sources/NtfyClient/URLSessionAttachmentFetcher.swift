import CoreServices
import CryptoKit
import Foundation
import NtfyCore
import os

/// `AttachmentFetching` over HTTP, for the History window's preview.
///
/// - The bearer token goes only to the configured server's own origin, never to another host.
/// - Redirects are refused. Only `https` is fetched, plus plain `http` for the server's own origin.
/// - A host that is not the server's own must resolve to public addresses only. Known residual:
///   the host is resolved once for that public-address check and again by URLSession when it
///   connects, so a DNS-rebinding answer can slip a private address in between. This is the same
///   residual as the action runner's (Wave 3); addresses are not pinned.
/// - The body is capped at `maxBytes`: by the declared size first, then chunk by chunk as it
///   arrives; a chunk that would pass the cap fails the fetch, nothing is cut short.
/// - A file lands atomically at `<directory>/<hash of the URL>/<sanitised name>` (folder `0700`,
///   file `0600`) and is reused on the next fetch. `prune` removes old folders and runs before
///   every fetch.
/// - An attachment past its expiry is served from the cache when the file is there; without a
///   cached file it fails without a request.
/// - A downloaded file carries the quarantine mark, as a browser's download does, so macOS checks
///   it before opening it. The mark goes on each file, not on the app (`LSFileQuarantineEnabled`
///   would mark everything the app writes).
public struct URLSessionAttachmentFetcher: AttachmentFetching {
  public static let maxBytes: Int64 = 50 * 1024 * 1024
  /// Cached attachments not used for this long are removed by `prune`.
  public static let retention: TimeInterval = 7 * 24 * 60 * 60
  private static let maxNameLength = 100
  private static let quarantineAttempts = 5
  private static let log = Logger(subsystem: "com.jkrumm.ntfy-mac", category: "attachments")

  private let server: URL
  private let token: @Sendable () async -> String?
  private let allowInsecure: Bool
  private let limit: Int64
  private let requestTimeout: TimeInterval
  private let totalTimeout: Duration
  private let session: URLSession
  private let directory: URL
  private let resolver: any HostResolving

  /// - Parameters:
  ///   - server: the configured ntfy server; its origin is the only one that gets the token.
  ///   - token: read per fetch, so a rotated token is picked up.
  ///   - maxBytes: the size cap; only tests lower it.
  ///   - requestTimeout: how long the connection may stay silent.
  ///   - totalTimeout: the whole fetch, headers and body.
  ///   - directory: parent of the per-attachment folders.
  public init(
    server: URL,
    token: @escaping @Sendable () async -> String?,
    allowInsecure: Bool = false,
    maxBytes: Int64 = URLSessionAttachmentFetcher.maxBytes,
    requestTimeout: TimeInterval = 15,
    totalTimeout: Duration = .seconds(120),
    session: URLSession = URLSession(configuration: .ephemeral),
    directory: URL = URLSessionAttachmentFetcher.defaultDirectory(),
    resolver: any HostResolving = SystemHostResolver()
  ) {
    self.server = server
    self.token = token
    self.allowInsecure = allowInsecure
    limit = maxBytes
    self.requestTimeout = requestTimeout
    self.totalTimeout = totalTimeout
    self.session = session
    self.directory = directory
    self.resolver = resolver
  }

  /// `<Caches>/<bundle id>/attachments`.
  public static func defaultDirectory(
    bundleIdentifier: String = Bundle.main.bundleIdentifier ?? "com.jkrumm.ntfy-mac"
  ) -> URL {
    let caches =
      FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
      ?? FileManager.default.temporaryDirectory
    return caches.appendingPathComponent(bundleIdentifier, isDirectory: true)
      .appendingPathComponent("attachments", isDirectory: true)
  }

  public func fetch(_ attachment: MessageAttachment) async throws(NtfyError) -> URL {
    let url = attachment.url
    guard isAllowed(url) else { throw .invalidResponse("the attachment URL is not allowed") }
    if let size = attachment.size, size > limit { throw ChunkedDownload.tooLarge }
    prune()
    let folder = directory.appendingPathComponent(Self.folderName(for: url), isDirectory: true)
    let file = folder.appendingPathComponent(Self.fileName(for: attachment), isDirectory: false)
    if FileManager.default.fileExists(atPath: file.path) {
      try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: folder.path)
      return file
    }
    if let expires = attachment.expires, expires <= Date() {
      throw .invalidResponse("the server no longer has this attachment")
    }
    guard await FetchRules.isReachable(url, server: server, resolver: resolver) else {
      throw .invalidResponse("the attachment host is on a private network")
    }
    let request = await FetchRules.request(
      url, server: server, token: token, allowInsecure: allowInsecure, timeout: requestTimeout)
    let destination = Destination(root: directory, folder: folder, file: file)
    let (session, limit) = (session, limit)
    do {
      try await withTimeout(totalTimeout) {
        try await Self.download(request, on: session, limit: limit, to: destination)
      }
    } catch {
      Self.removeIfEmpty(folder)
      throw Self.error(from: error)
    }
    return file
  }

  /// Removes cached attachments whose folder was last used at least `age` seconds ago.
  public func prune(
    olderThan age: TimeInterval = URLSessionAttachmentFetcher.retention, now: Date = Date()
  ) {
    let manager = FileManager.default
    let entries = try? manager.contentsOfDirectory(
      at: directory, includingPropertiesForKeys: [.contentModificationDateKey])
    for entry in entries ?? [] {
      let modified = try? entry.resourceValues(forKeys: [.contentModificationDateKey])
        .contentModificationDate
      guard let modified, now.timeIntervalSince(modified) >= age else { continue }
      try? manager.removeItem(at: entry)
    }
  }

  // MARK: Rules

  /// `https` anywhere; plain `http` only on the server's own origin.
  private func isAllowed(_ url: URL) -> Bool {
    guard let scheme = url.scheme?.lowercased(), !(url.host() ?? "").isEmpty else { return false }
    if scheme == "https" { return true }
    return scheme == "http" && ServerResponse.sameOrigin(url, server)
  }

  /// What is neither the port's own error, a network failure nor a cancellation is the disk's.
  private static func error(from error: any Error) -> NtfyError {
    if error is NtfyError || error is URLError || error is CancellationError {
      return ServerResponse.error(from: error)
    }
    return .storage("cannot save the attachment: \(error.localizedDescription)")
  }

  // MARK: Names

  static func folderName(for url: URL) -> String {
    SHA256.hash(data: Data(url.absoluteString.utf8)).prefix(16)
      .map { String(format: "%02x", $0) }.joined()
  }

  /// The sender's name or the URL's last component, reduced to one safe path component: no
  /// directories, control characters or colons, no leading dots, and a bounded length that keeps
  /// the extension.
  static func fileName(for attachment: MessageAttachment) -> String {
    let raw = attachment.name ?? attachment.url.lastPathComponent
    let component =
      raw.replacingOccurrences(of: "\\", with: "/")
      .split(separator: "/").last.map(String.init) ?? ""
    var name = String(
      component.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) && $0 != ":" })
    name = name.trimmingCharacters(in: .whitespaces)
    while name.hasPrefix(".") { name.removeFirst() }
    guard !name.isEmpty else { return "attachment" }
    guard name.count > maxNameLength else { return name }
    let fileExtension = (name as NSString).pathExtension
    let suffix = fileExtension.count <= 16 && !fileExtension.isEmpty ? ".\(fileExtension)" : ""
    return String(name.prefix(maxNameLength)) + suffix
  }

  // MARK: Download

  private struct Destination: Sendable {
    let root: URL
    let folder: URL
    let file: URL
  }

  private static func download(
    _ request: URLRequest, on session: URLSession, limit: Int64, to destination: Destination
  ) async throws {
    let partial = try preparePartial(root: destination.root, folder: destination.folder)
    var committed = false
    let handle = try FileHandle(forWritingTo: partial)
    defer {
      try? handle.close()
      if !committed { try? FileManager.default.removeItem(at: partial) }
    }
    try await ChunkedDownload.run(request, on: session, limit: limit, into: handle)
    try handle.close()
    try quarantine(partial)
    // A parallel fetch of the same attachment may have finished first; its file is as good.
    if !FileManager.default.fileExists(atPath: destination.file.path) {
      try FileManager.default.moveItem(at: partial, to: destination.file)
      committed = true
    }
  }

  /// Creates the private folders and an empty `0600` file to stream into.
  private static func preparePartial(root: URL, folder: URL) throws -> URL {
    let manager = FileManager.default
    let attributes: [FileAttributeKey: Any] = [.posixPermissions: 0o700]
    try manager.createDirectory(at: root, withIntermediateDirectories: true, attributes: attributes)
    try manager.createDirectory(
      at: folder, withIntermediateDirectories: true, attributes: attributes)
    let partial = folder.appendingPathComponent(".partial-\(UUID().uuidString)")
    guard
      manager.createFile(
        atPath: partial.path, contents: nil, attributes: [.posixPermissions: 0o600])
    else { throw NtfyError.storage("cannot create the attachment file") }
    return partial
  }

  /// Marks the file as downloaded from the web by this app. Set before the move, so the file
  /// never sits at its final path without the mark; a failure fails the fetch.
  ///
  /// macOS keeps the type and agent name in the user's quarantine database, and under parallel
  /// writes drops them now and then without an error, so they are read back and written again. The
  /// mark on the file stays either way; where the database is out of reach the fetch still succeeds.
  private static func quarantine(_ file: URL) throws {
    var values = URLResourceValues()
    values.quarantineProperties = [
      kLSQuarantineTypeKey as String: kLSQuarantineTypeWebDownload as String,
      kLSQuarantineAgentNameKey as String: "ntfy-mac",
    ]
    for _ in 1...quarantineAttempts {
      var marked = file
      try marked.setResourceValues(values)
      if recordsOrigin(file) { return }
    }
    log.notice("the quarantine database did not record where an attachment came from")
  }

  /// A fresh URL, since a URL caches what it read. Unreadable counts as not recorded.
  private static func recordsOrigin(_ file: URL) -> Bool {
    let values = try? URL(fileURLWithPath: file.path)
      .resourceValues(forKeys: [.quarantinePropertiesKey])
    return values?.quarantineProperties?[kLSQuarantineTypeKey as String] != nil
  }

  private static func removeIfEmpty(_ folder: URL) {
    let manager = FileManager.default
    guard (try? manager.contentsOfDirectory(atPath: folder.path))?.isEmpty == true else { return }
    try? manager.removeItem(at: folder)
  }
}
