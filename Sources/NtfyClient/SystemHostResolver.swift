import Foundation
import NtfyCore

/// `HostResolving` over `getaddrinfo`, run off the calling task with a hard time limit. A lookup
/// that outlives the limit is abandoned (its thread finishes on its own) and counts as failed.
public struct SystemHostResolver: HostResolving {
  private let timeout: Duration

  public init(timeout: Duration = .seconds(3)) {
    self.timeout = timeout
  }

  public func addresses(of host: String) async -> [String]? {
    let answer = await boundedCall(timeout, on: .global(qos: .utility)) { Self.lookup(host) }
    return answer ?? nil
  }

  static func lookup(_ host: String) -> [String]? {
    var hints = addrinfo()
    hints.ai_family = AF_UNSPEC
    hints.ai_socktype = SOCK_STREAM
    var head: UnsafeMutablePointer<addrinfo>?
    guard getaddrinfo(host, nil, &hints, &head) == 0, let first = head else { return nil }
    defer { freeaddrinfo(head) }
    var result: [String] = []
    var cursor: UnsafeMutablePointer<addrinfo>? = first
    while let entry = cursor {
      var buffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
      if let address = entry.pointee.ai_addr,
        getnameinfo(
          address, entry.pointee.ai_addrlen, &buffer, socklen_t(buffer.count), nil, 0,
          NI_NUMERICHOST) == 0
      {
        let bytes = buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
        let text = String(bytes: bytes, encoding: .utf8) ?? ""
        result.append(text.split(separator: "%").first.map(String.init) ?? text)
      }
      cursor = entry.pointee.ai_next
    }
    return result
  }
}
