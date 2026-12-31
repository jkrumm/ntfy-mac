import Foundation

/// Where a test puts a unix socket: `/tmp`, because a socket path must fit 103 bytes, which the system temp dir plus a
/// UUID does not. A factory native step has `/tmp` shut and names its own short folder.
public let socketRoot = ProcessInfo.processInfo.environment["FACTORY_SOCKET_DIR"] ?? "/tmp"
