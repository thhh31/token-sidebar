import AppKit

// Rasterize the same vector artwork used in the README at each native icon size.
@main
struct Icon {
    @MainActor static func main() throws {
        guard let logo = NSImage(contentsOfFile: "Sources/Assets/Brand/logo.svg") else {
            throw CocoaError(.fileReadCorruptFile)
        }

        for base in [16, 32, 128, 256, 512] {
            for factor in [1, 2] {
                let pixels = base * factor
                guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
                                                     bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                                     isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0,
                                                     bitsPerPixel: 0),
                      let graphics = NSGraphicsContext(bitmapImageRep: bitmap) else {
                    throw CocoaError(.fileWriteUnknown)
                }

                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = graphics
                graphics.imageInterpolation = .high
                logo.draw(in: CGRect(x: 0, y: 0, width: pixels, height: pixels),
                          from: .zero, operation: .sourceOver, fraction: 1)
                NSGraphicsContext.restoreGraphicsState()

                let suffix = factor == 1 ? "" : "@2x"
                let name = ".build/AppIcon.iconset/icon_\(base)x\(base)\(suffix).png"
                guard let data = bitmap.representation(using: .png, properties: [:]) else {
                    throw CocoaError(.fileWriteUnknown)
                }
                try data.write(to: URL(fileURLWithPath: name))
            }
        }
    }
}
