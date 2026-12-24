import AppKit

/// The Whitespring coil («Molla») for the menu bar: the strands of shared/utils/brand-mark.ts in the main repository, on
/// the same 128 × 128 grid. A template image, so macOS picks its colour; without the lilac tile, which only the app
/// icon (Resources/icon-512.png) has.
@MainActor
enum BrandMark {
  static let menuBarIcon: NSImage = makeMenuBarIcon()

  private typealias Strand = (from: CGPoint, to: CGPoint)
  private static let stroke: CGFloat = 11.5
  private static let front: [Strand] = [
    (CGPoint(x: 37, y: 112), CGPoint(x: 91, y: 98)),
    (CGPoint(x: 37, y: 97.5), CGPoint(x: 91, y: 83.5)),
    (CGPoint(x: 37, y: 79.6), CGPoint(x: 91, y: 65.6)),
    (CGPoint(x: 37, y: 58.3), CGPoint(x: 91, y: 44.3)),
    (CGPoint(x: 37, y: 33.6), CGPoint(x: 91, y: 19.6)),
  ]
  private static let back: [Strand] = [
    (CGPoint(x: 91, y: 98), CGPoint(x: 37, y: 97.5)),
    (CGPoint(x: 91, y: 83.5), CGPoint(x: 37, y: 79.6)),
    (CGPoint(x: 91, y: 65.6), CGPoint(x: 37, y: 58.3)),
    (CGPoint(x: 91, y: 44.3), CGPoint(x: 37, y: 33.6)),
  ]

  private static func makeMenuBarIcon() -> NSImage {
    let size = NSSize(width: 14, height: 18)
    let image = NSImage(size: size)
    for scale in [1, 2, 3] {
      image.addRepresentation(render(size: size, scale: scale))
    }
    image.isTemplate = true
    return image
  }

  private static func render(size: NSSize, scale: Int) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(
      bitmapDataPlanes: nil,
      pixelsWide: Int(size.width) * scale,
      pixelsHigh: Int(size.height) * scale,
      bitsPerSample: 8,
      samplesPerPixel: 4,
      hasAlpha: true,
      isPlanar: false,
      colorSpaceName: .deviceRGB,
      bytesPerRow: 0,
      bitsPerPixel: 0
    )!
    rep.size = size

    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    if let ctx = NSGraphicsContext.current?.cgContext {
      // The grid's y goes down. The coil spans 13.85…117.75, so its middle (64, 65.8) goes to the image's.
      let s = (size.height - 1) / 103.9
      ctx.translateBy(x: size.width / 2, y: size.height / 2)
      ctx.scaleBy(x: s, y: -s)
      ctx.translateBy(x: -64, y: -65.8)
      ctx.setLineCap(.round)
      ctx.setLineWidth(stroke)

      // The strands behind first, lighter; the ones in front are solid and cover them.
      draw(back, alpha: 0.4, in: ctx)
      draw(front, alpha: 1, in: ctx)
    }
    NSGraphicsContext.restoreGraphicsState()
    return rep
  }

  private static func draw(_ strands: [Strand], alpha: CGFloat, in ctx: CGContext) {
    ctx.setStrokeColor(NSColor.black.withAlphaComponent(alpha).cgColor)
    for strand in strands {
      ctx.move(to: strand.from)
      ctx.addLine(to: strand.to)
    }
    ctx.strokePath()
  }
}
