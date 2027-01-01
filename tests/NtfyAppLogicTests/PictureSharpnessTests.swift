import Testing

@testable import NtfyAppLogic

@Suite struct PictureSharpnessTests {
  private let width = 640
  private let height = 320

  /// Upright strokes two pixels wide, as a 2x glyph has them.
  private func sharp() -> [UInt8] {
    (0..<width * height).map { $0 % width % 6 < 2 ? 0 : 255 }
  }

  /// The same picture drawn at half the size and enlarged: each edge goes through a middle grey.
  private func enlarged() -> [UInt8] {
    let source = sharp()
    return source.indices.map { index in
      let next = index % width == width - 1 ? index : index + 1
      return UInt8((Int(source[index]) + Int(source[next])) / 2)
    }
  }

  @Test func textDrawnAtTwiceTheSizePasses() {
    let found = PictureSharpness.strips(gray: sharp(), width: width, height: height)
    #expect(found.count == 5)
    #expect(found.allSatisfy { $0 >= PictureSharpness.threshold })
  }

  @Test func enlargedTextFails() {
    let found = PictureSharpness.strips(gray: enlarged(), width: width, height: height)
    #expect(found.count == 5)
    #expect(found.allSatisfy { $0 < PictureSharpness.threshold })
  }

  @Test func oneSoftFifthShows() {
    var gray = sharp()
    let soft = enlarged()
    for row in 0..<height {
      for column in 0..<width / 5 { gray[row * width + column] = soft[row * width + column] }
    }
    let found = PictureSharpness.strips(gray: gray, width: width, height: height)
    #expect(found.count(where: { $0 < PictureSharpness.threshold }) == 1)
  }

  @Test func aPictureWithoutTextSaysNothing() {
    let blank = [UInt8](repeating: 255, count: width * height)
    #expect(PictureSharpness.strips(gray: blank, width: width, height: height).isEmpty)
  }
}
