import AppKit

@main
struct InstallerBackground {
    // Match the content area and icon row in layout.py.
    static let size = CGSize(width: 640, height: 300)
    static let iconRowCenter = CGPoint(x: 320, y: 120)

    @MainActor static func main() throws {
        guard CommandLine.arguments.count == 2 else {
            throw CocoaError(.fileWriteInvalidFileName)
        }
        let directory = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        for scale in [1, 2] {
            let bitmap = try render(scale: scale)
            guard let data = bitmap.tiffRepresentation(using: .lzw, factor: 0) else {
                throw CocoaError(.fileWriteUnknown)
            }
            let suffix = scale == 1 ? "" : "@2x"
            try data.write(to: directory.appendingPathComponent("background\(suffix).tiff"))
        }
    }

    @MainActor static func render(scale: Int) throws -> NSBitmapImageRep {
        guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil,
                                             pixelsWide: Int(size.width) * scale,
                                             pixelsHigh: Int(size.height) * scale,
                                             bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                             isPlanar: false, colorSpaceName: .deviceRGB,
                                             bytesPerRow: 0, bitsPerPixel: 0),
              let graphics = NSGraphicsContext(bitmapImageRep: bitmap) else {
            throw CocoaError(.fileWriteUnknown)
        }
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = graphics
        graphics.cgContext.scaleBy(x: CGFloat(scale), y: CGFloat(scale))

        // A satin titanium finish keeps Finder's dark filename labels legible.
        let titanium = NSColor(srgbRed: 0.83, green: 0.84, blue: 0.86, alpha: 1)
        let pearl = NSColor(srgbRed: 0.96, green: 0.957, blue: 0.949, alpha: 1)
        let silver = NSColor(srgbRed: 0.85, green: 0.86, blue: 0.87, alpha: 1)
        let gradient = NSGradient(colors: [titanium, pearl, silver],
                                  atLocations: [0, 0.52, 1], colorSpace: .sRGB)
        gradient?.draw(from: CGPoint(x: 0, y: size.height), to: CGPoint(x: size.width, y: 0),
                       options: [.drawsBeforeStartingLocation, .drawsAfterEndingLocation])
        let highlight = NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.32)
        let clear = highlight.withAlphaComponent(0)
        let lightCenter = CGPoint(x: 380, y: 285)
        NSGradient(starting: highlight, ending: clear)?.draw(fromCenter: lightCenter, radius: 0,
                                                            toCenter: lightCenter, radius: 265,
                                                            options: [.drawsAfterEndingLocation])

        let y = size.height - iconRowCenter.y
        let arrow = NSBezierPath()
        arrow.move(to: CGPoint(x: 278, y: y))
        arrow.line(to: CGPoint(x: 362, y: y))
        arrow.move(to: CGPoint(x: 350, y: y + 12))
        arrow.line(to: CGPoint(x: 362, y: y))
        arrow.line(to: CGPoint(x: 350, y: y - 12))
        arrow.lineWidth = 2.2
        arrow.lineCapStyle = .round
        arrow.lineJoinStyle = .round
        NSColor(srgbRed: 0.26, green: 0.27, blue: 0.29, alpha: 1).setStroke()
        arrow.stroke()

        let instruction = NSAttributedString(string: "Drag to install", attributes: [
            .font: NSFont.systemFont(ofSize: 13, weight: .medium),
            .foregroundColor: NSColor(srgbRed: 0.30, green: 0.31, blue: 0.33, alpha: 1)
        ])
        let textSize = instruction.size()
        instruction.draw(at: CGPoint(x: iconRowCenter.x - textSize.width / 2,
                                     y: y - 36 - textSize.height / 2))
        bitmap.size = size
        return bitmap
    }
}
