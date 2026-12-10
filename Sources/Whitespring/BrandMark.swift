import AppKit

@MainActor
enum BrandMark {
  static let menuBarIcon: NSImage = makeMenuBarIcon()

  private static let silhouette: [(CGFloat, CGFloat)] = [
    (16, 39), (32, 39), (44, 69), (56, 39), (72, 39), (84, 69), (96, 39), (112, 39),
    (92, 89), (76, 89), (64, 59), (52, 89), (36, 89),
  ]
  private static let retorn: [(CGFloat, CGFloat)] = [(36, 89), (56, 39), (64, 59), (52, 89)]
  private static let revers: [(CGFloat, CGFloat)] = [(56, 39), (74, 44), (84, 69), (76, 89)]

  private static func makeMenuBarIcon() -> NSImage {
    let size = NSSize(width: 22, height: 18)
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
      ctx.translateBy(x: 0, y: size.height)
      ctx.scaleBy(x: 1, y: -1)
      ctx.setAllowsAntialiasing(true)
      ctx.setShouldAntialias(true)

      let padX: CGFloat = 0.5
      let drawW = size.width - padX * 2
      let s = drawW / 96.0
      let drawH = 50.0 * s
      let offX = padX - 16.0 * s
      let offY = (size.height - drawH) / 2.0 - 39.0 * s

      func path(_ points: [(CGFloat, CGFloat)]) -> CGPath {
        let p = CGMutablePath()
        for (i, pt) in points.enumerated() {
          let c = CGPoint(x: offX + pt.0 * s, y: offY + pt.1 * s)
          if i == 0 { p.move(to: c) } else { p.addLine(to: c) }
        }
        p.closeSubpath()
        return p
      }

      let base = path(silhouette)
      ctx.addPath(base)
      ctx.setFillColor(NSColor.black.withAlphaComponent(0.75).cgColor)
      ctx.fillPath()

      ctx.addPath(base)
      ctx.clip()
      ctx.setBlendMode(.copy)

      ctx.addPath(path(retorn))
      ctx.setFillColor(NSColor.black.cgColor)
      ctx.fillPath()

      ctx.addPath(path(revers))
      ctx.setFillColor(NSColor.black.withAlphaComponent(0.45).cgColor)
      ctx.fillPath()
    }
    NSGraphicsContext.restoreGraphicsState()
    return rep
  }
}
