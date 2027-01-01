/// Whether a 2x picture holds text that was drawn at 1x and enlarged. A glyph drawn at 2x goes from
/// ink to paper within one pixel; an enlarged one takes two or more, so its largest step between
/// neighbouring pixels is a smaller part of its contrast.
public enum PictureSharpness {
  /// Between the softest fifth of a sharp release picture (0.78) and the sharpest of a soft one
  /// (0.72, the pictures of 2.6.0).
  public static let threshold = 0.75

  private static let tileWidth = 64
  private static let tileHeight = 32
  /// The picture is judged in upright fifths, so a soft sidebar is not outvoted by the list.
  private static let strips = 5
  /// A fifth with fewer text tiles says nothing.
  private static let minimumTiles = 8

  /// The median sharpness, 0 to 1, of each upright fifth that holds enough text.
  /// - Parameter gray: one byte per pixel, row after row.
  public static func strips(gray: [UInt8], width: Int, height: Int) -> [Double] {
    guard width > 0, height > 0, gray.count >= width * height else { return [] }
    var found = [[Double]](repeating: [], count: strips)
    for top in stride(from: 0, through: height - tileHeight, by: tileHeight) {
      for left in stride(from: 0, through: width - tileWidth, by: tileWidth) {
        guard let value = tile(gray, width: width, left: left, top: top) else { continue }
        found[left * strips / width].append(value)
      }
    }
    return found.filter { $0.count >= minimumTiles }.map { $0.sorted()[$0.count / 2] }
  }

  /// The mean of the 24 largest steps over the tile's contrast; nil where there is no text.
  private static func tile(_ gray: [UInt8], width: Int, left: Int, top: Int) -> Double? {
    var low = 255
    var high = 0
    var steps: [Int] = []
    steps.reserveCapacity(tileWidth * tileHeight)
    for row in top..<top + tileHeight {
      var previous: Int?
      for column in left..<left + tileWidth {
        let value = Int(gray[row * width + column])
        low = min(low, value)
        high = max(high, value)
        if let previous { steps.append(abs(value - previous)) }
        previous = value
      }
    }
    let contrast = high - low
    guard contrast >= 60, steps.count(where: { $0 * 12 > contrast }) >= 40 else { return nil }
    let largest = steps.sorted(by: >).prefix(24).reduce(0, +)
    return Double(largest) / 24 / Double(contrast)
  }
}
