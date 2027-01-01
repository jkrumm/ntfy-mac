#if SNAPSHOT_HARNESS
  import AppKit
  import NtfyAppLogic
  import SwiftUI

  /// A window that stays where it is put: AppKit would pull a window that is entirely off screen
  /// back onto one.
  private final class OffscreenWindow: NSWindow {
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
      frameRect
    }

    // Never shown, so never key: AppKit would draw every control inactive.
    override var isKeyWindow: Bool { true }
    override var isMainWindow: Bool { true }
    // Layers are drawn at their window's scale, 1 on a Mac without a Retina display, and the
    // 2x bitmap would then get enlarged text in every list and sidebar.
    override var backingScaleFactor: CGFloat { SnapshotRenderer.scale }
    // What AppKit's controls ask before they draw their accent colour. Not public API.
    @objc(hasKeyAppearance) var keyAppearance: Bool { true }
    @objc(hasMainAppearance) var mainAppearance: Bool { true }
    @objc(_hasActiveAppearance) func activeAppearance() -> Bool { true }
  }

  /// Draws a SwiftUI view in a real, never shown NSWindow far off screen and reads it back as a
  /// 2x PNG. A window (not `ImageRenderer`) because only AppKit draws the controls: Picker, List,
  /// Toggle and TextField. No Screen Recording permission is involved: the app reads its own views.
  @MainActor
  struct SnapshotRenderer {
    static let scale: CGFloat = 2

    let window: NSWindow
    let isPopover: Bool
    /// The size of the area below the title bar, which is what a SwiftUI frame sizes.
    private var contentSize: NSSize

    /// - Parameter height: nil sizes the window to its content, as the popover is.
    init(
      content: AnyView, width: Int, height: Int?, isPopover: Bool, appearance: SnapshotAppearance
    ) {
      self.isPopover = isPopover
      let host = NSHostingController(rootView: content)
      host.sizingOptions = []
      let style: NSWindow.StyleMask =
        isPopover ? [.borderless] : [.titled, .closable, .miniaturizable, .resizable]
      var contentHeight = CGFloat(height ?? 0)
      if height == nil {
        let fitting = NSHostingView(rootView: content)
        fitting.frame = NSRect(x: 0, y: 0, width: CGFloat(width), height: 10)
        contentHeight = ceil(fitting.fittingSize.height)
      }
      let rect = NSRect(x: -30000, y: -30000, width: CGFloat(width), height: contentHeight)
      window = OffscreenWindow(
        contentRect: rect, styleMask: style, backing: .buffered, defer: false)
      window.isReleasedWhenClosed = false
      window.appearance = NSAppearance(named: appearance == .dark ? .darkAqua : .aqua)
      window.contentViewController = host
      window.setContentSize(NSSize(width: CGFloat(width), height: contentHeight))
      window.setFrameOrigin(NSPoint(x: -30000, y: -30000))
      contentSize = NSSize(width: CGFloat(width), height: contentHeight)
      if isPopover {
        window.isOpaque = false
        window.backgroundColor = .clear
      }
    }

    /// The view that is drawn: for a window the frame view, which includes the title bar and the
    /// toolbar.
    private var captured: NSView {
      guard !isPopover, let frame = window.contentView?.superview else {
        return window.contentView ?? NSView()
      }
      return frame
    }

    /// Lets SwiftUI lay out and run `.task`/`onAppear` work.
    func settle(_ milliseconds: Int = 500) async {
      window.orderFrontRegardless()
      try? await Task.sleep(for: .milliseconds(milliseconds))
      fitContentLayout()
      window.contentView?.layoutSubtreeIfNeeded()
      captured.displayIfNeeded()
    }

    /// A window as tall as its content grows with the state it was driven into.
    mutating func refit() {
      guard !isPopover,
        let host = window.contentViewController as? NSHostingController<AnyView>
      else { return }
      let size = host.sizeThatFits(in: CGSize(width: contentSize.width, height: 10_000))
      contentSize.height = ceil(size.height)
      window.setContentSize(contentSize)
    }

    /// Scrolls every list to its selected row. A pane that appears takes height from the list, and
    /// the app then scrolls the row back into view; on a loaded host that scroll can come before
    /// the table has its new height, and nothing repeats it.
    func revealSelection() {
      for case let table as NSTableView in find("TableView", in: captured)
      where table.selectedRow >= 0 {
        table.scrollRowToVisible(table.selectedRow)
      }
    }

    /// The PNG and its height in points.
    func png() -> (data: Data, height: Int)? {
      let view = captured
      view.layoutSubtreeIfNeeded()
      let bounds = view.bounds
      guard bounds.width > 0, bounds.height > 0,
        let rep = NSBitmapImageRep(
          bitmapDataPlanes: nil, pixelsWide: Int(bounds.width * Self.scale),
          pixelsHigh: Int(bounds.height * Self.scale), bitsPerSample: 8, samplesPerPixel: 4,
          hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0,
          bitsPerPixel: 0)
      else { return nil }
      rep.size = bounds.size
      draw(view, into: rep)
      guard let data = rep.representation(using: .png, properties: [:]) else { return nil }
      return (data, Int(bounds.height.rounded()))
    }

    /// The toolbar makes the title bar taller after the window was sized, which would squeeze
    /// the content below its minimum size: grow the window until the content area is as asked.
    private func fitContentLayout() {
      guard !isPopover else { return }
      let missing = contentSize.height - window.contentLayoutRect.height
      guard abs(missing) > 0.5 else { return }
      var frame = window.frame
      frame.size.height += missing
      window.setFrame(frame, display: true)
    }

    /// Every view below `root` whose class name contains `name`, outermost first.
    private func find(_ name: String, in root: NSView) -> [NSView] {
      let own = String(describing: type(of: root)).contains(name) ? [root] : []
      return own + root.subviews.flatMap { find(name, in: $0) }
    }

    /// `cacheDisplay` paints every glass view (the sidebar panel, toolbar buttons) as an opaque
    /// white shape over its content, and the sidebar's backdrop black. So the glass is hidden while
    /// the window is drawn, and the sidebar is drawn on its own and laid over an approximation of
    /// its panel in the window's appearance.
    private func draw(_ frame: NSView, into rep: NSBitmapImageRep) {
      let bounds = frame.bounds
      let glass = isPopover ? [] : find("GlassEffectView", in: frame)
      let backdrops = isPopover ? [] : find("BlurryAlleywayView", in: frame)
      let sidebar = find("SidebarStyleContext", in: frame).first
      let sidebarImage = sidebar.flatMap { bitmap(of: $0) }
      let isDark = window.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
      sidebarImage.map(isDark ? Self.lightenVibrantText : Self.darkenVibrantText)
      let sidebarRect = sidebar.map { $0.convert($0.bounds, to: frame) }
      let panelRects = glass.filter { String(describing: type(of: $0)).contains("Container") }
        .map { $0.convert($0.bounds, to: frame) }
      let alleyRects = backdrops.map { $0.convert($0.bounds, to: frame) }
      for view in glass + backdrops { view.isHidden = true }
      frame.cacheDisplay(in: bounds, to: rep)
      for view in glass + backdrops { view.isHidden = false }
      guard let context = NSGraphicsContext(bitmapImageRep: rep) else { return }
      NSGraphicsContext.saveGraphicsState()
      defer { NSGraphicsContext.restoreGraphicsState() }
      NSGraphicsContext.current = context
      window.effectiveAppearance.performAsCurrentDrawingAppearance {
        NSColor.windowBackgroundColor.setFill()
        for rect in alleyRects { rect.fill() }
        NSColor.controlBackgroundColor.setFill()
        for rect in panelRects { NSBezierPath(roundedRect: rect, xRadius: 18, yRadius: 18).fill() }
        if let image = sidebarImage?.cgImage, let sidebarRect {
          context.cgContext.draw(image, in: sidebarRect)
        }
      }
    }

    /// The sidebar's labels are black masks that vibrancy turns light on glass; without the glass
    /// they would stay black on a dark panel. Dark pixels become white, with their alpha. The selected
    /// row's pill is opaque grey under its label, so there the label's soft edges are blended from the
    /// pill to white: a threshold would cut them jagged.
    ///
    /// Both pixel passes are `while` loops without arrays or closures: this target is built without
    /// optimisation, where those took about a quarter of a drawing run's time.
    private static func lightenVibrantText(_ rep: NSBitmapImageRep) {
      guard let data = rep.bitmapData, rep.samplesPerPixel == 4 else { return }
      let width = rep.pixelsWide
      let height = rep.pixelsHigh
      let rowBytes = rep.bytesPerRow
      var row = 0
      while row < height {
        var pixel = data + row * rowBytes
        let pill = pillGrey(in: pixel, width: width)
        var column = 0
        while column < width {
          let value = Int(pixel[0])
          if pixel[3] == 255, value < pill, pixel[1] == pixel[0], pixel[2] == pixel[0] {
            let lightened = UInt8(255 - value * (255 - pill) / pill)
            pixel[0] = lightened
            pixel[1] = lightened
            pixel[2] = lightened
          } else if pixel[3] > 0, pixel[0] < 40, pixel[1] < 40, pixel[2] < 40 {
            pixel[0] = pixel[3]
            pixel[1] = pixel[3]
            pixel[2] = pixel[3]
          }
          pixel += 4
          column += 1
        }
        row += 1
      }
    }

    /// The grey of the selection pill in one pixel row, 0 where there is none: the first run of 8
    /// equal, opaque, mid-dark grey pixels. Text and symbols have no such flat run.
    private static func pillGrey(in row: UnsafeMutablePointer<UInt8>, width: Int) -> Int {
      var pixel = row
      var grey: UInt8 = 0
      var run = 0
      var column = 0
      while column < width {
        let value = pixel[0]
        if pixel[3] == 255, value >= 40, value < 128, pixel[1] == value, pixel[2] == value {
          run = value == grey ? run + 1 : 1
          grey = value
          if run == 8 { return Int(grey) }
        } else {
          run = 0
        }
        pixel += 4
        column += 1
      }
      return 0
    }

    /// In light, vibrancy turns the sidebar's white masks (its symbols) dark; without the glass they
    /// would stay white on white. White pixels become black, with their alpha, except next to a
    /// coloured one: emoji, and white text on an accent selection, stay.
    private static func darkenVibrantText(_ rep: NSBitmapImageRep) {
      guard let data = rep.bitmapData, rep.samplesPerPixel == 4 else { return }
      let width = rep.pixelsWide
      let height = rep.pixelsHigh
      let rowBytes = rep.bytesPerRow
      var white: [Int] = []
      var coloured = [Bool](repeating: false, count: width * height)
      var row = 0
      while row < height {
        var pixel = data + row * rowBytes
        var column = 0
        while column < width {
          let alpha = Int(pixel[3])
          if alpha > 0 {
            let red = pixel[0]
            let green = pixel[1]
            let blue = pixel[2]
            var low = red < green ? red : green
            if blue < low { low = blue }
            var high = red > green ? red : green
            if blue > high { high = blue }
            let darkest = Int(low) * 255 / alpha
            if darkest > 240 { white.append(row * width + column) }
            if Int(high) * 255 / alpha - darkest > 40 { coloured[row * width + column] = true }
          }
          pixel += 4
          column += 1
        }
        row += 1
      }
      var next = 0
      while next < white.count {
        let index = white[next]
        next += 1
        if isNearColour(index, in: coloured, width: width) { continue }
        let pixel = data + index / width * rowBytes + index % width * 4
        pixel[0] = 0
        pixel[1] = 0
        pixel[2] = 0
      }
    }

    /// Whether a coloured pixel lies within 16 pixels in the same row or column.
    private static func isNearColour(_ index: Int, in coloured: [Bool], width: Int) -> Bool {
      let column = index % width
      var offset = -16
      while offset <= 16 {
        if column + offset >= 0, column + offset < width, coloured[index + offset] { return true }
        let above = index + offset * width
        if above >= 0, above < coloured.count, coloured[above] { return true }
        offset += 1
      }
      return false
    }

    private func bitmap(of view: NSView) -> NSBitmapImageRep? {
      let bounds = view.bounds
      guard
        let rep = NSBitmapImageRep(
          bitmapDataPlanes: nil, pixelsWide: Int(bounds.width * Self.scale),
          pixelsHigh: Int(bounds.height * Self.scale), bitsPerSample: 8, samplesPerPixel: 4,
          hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0,
          bitsPerPixel: 0)
      else { return nil }
      rep.size = bounds.size
      window.effectiveAppearance.performAsCurrentDrawingAppearance {
        view.cacheDisplay(in: bounds, to: rep)
      }
      return rep
    }

    func close() {
      window.contentViewController = nil
      window.close()
    }
  }
#endif
