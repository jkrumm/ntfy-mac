/// The lines of the server's `/json` answer: split on the byte 0x0A only, without a trailing
/// carriage return, empty ones left out, of any length.
///
/// `AsyncBytes.lines` also ends a line at U+0085, U+2028 and U+2029, which may stand unescaped
/// inside a JSON string and would cut its message in two.
struct WireLines<Bytes: AsyncSequence>: AsyncSequence where Bytes.Element == UInt8 {
  let bytes: Bytes

  struct AsyncIterator: AsyncIteratorProtocol {
    var bytes: Bytes.AsyncIterator

    mutating func next() async throws -> [UInt8]? {
      var line: [UInt8] = []
      while let byte = try await bytes.next() {
        guard byte == UInt8(ascii: "\n") else {
          line.append(byte)
          continue
        }
        if line.last == UInt8(ascii: "\r") { line.removeLast() }
        if !line.isEmpty { return line }
      }
      if line.last == UInt8(ascii: "\r") { line.removeLast() }
      return line.isEmpty ? nil : line
    }
  }

  func makeAsyncIterator() -> AsyncIterator {
    AsyncIterator(bytes: bytes.makeAsyncIterator())
  }
}
