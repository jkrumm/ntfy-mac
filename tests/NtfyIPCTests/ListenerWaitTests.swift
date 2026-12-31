import Darwin
import Foundation
import NtfyTesting
import Synchronization
import Testing

@testable import NtfyIPC

/// A class, because the Swift of the hosted CI refuses a task closure that captures a local `Atomic`.
private final class Flag: Sendable {
  private let value = Atomic(false)
  var isSet: Bool { value.load(ordering: .sequentiallyConsistent) }
  func set() { value.store(true, ordering: .sequentiallyConsistent) }
}

/// How the server waits for a connection: no timer, and an end as soon as `stop` cancels it.
@Suite struct ListenerWaitTests {
  @Test func theListenerWaitEndsOnlyWithAConnection() async throws {
    let directory = temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let socket = directory.appending(path: "app.sock", directoryHint: .notDirectory)
    let listener = try listeningSocket(socket)
    defer { close(listener) }
    let returned = Flag()
    try await withThrowingTaskGroup(of: Void.self) { group in
      group.addTask {
        await POSIXSocket.waitForConnection(listener)
        returned.set()
      }
      try await Task.sleep(for: .milliseconds(400))
      #expect(!returned.isSet)
      let client = try POSIXSocket.makeSocket()
      defer { close(client) }
      #expect(try POSIXSocket.connect(client, to: socket.path) == 0)
      try await group.waitForAll()
    }
  }

  @Test func cancellingEndsTheListenerWaitAlsoWhenItComesFirst() async throws {
    let directory = temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let socket = directory.appending(path: "app.sock", directoryHint: .notDirectory)
    let listener = try listeningSocket(socket)
    defer { close(listener) }
    let waiting = Task { await POSIXSocket.waitForConnection(listener) }
    try await Task.sleep(for: .milliseconds(50))
    waiting.cancel()
    await waiting.value
    await withTaskGroup(of: Void.self) { group in
      group.cancelAll()
      group.addTask { await POSIXSocket.waitForConnection(listener) }
    }
  }

  /// Under `socketRoot`, because a socket path must fit 103 bytes.
  private func temporaryDirectory() -> URL {
    URL(fileURLWithPath: "\(socketRoot)/ntfyipc-\(UUID().uuidString.prefix(8))", isDirectory: true)
  }

  private func listeningSocket(_ path: URL) throws -> Int32 {
    try SocketPath.prepareDirectory(of: path)
    let descriptor = try POSIXSocket.makeSocket()
    try POSIXSocket.bind(descriptor, to: path.path)
    #expect(listen(descriptor, SOMAXCONN) == 0)
    return descriptor
  }
}
