import Foundation
import ImageIO
import UniformTypeIdentifiers

// Generate every macOS icon representation directly from the transparent master.
// Scale from the source each time to keep the smallest indicators sharp.
guard CommandLine.arguments.count == 3 else {
    fatalError("Usage: swift Tooling/Icon.swift source.png destination.iconset")
}
let input = URL(fileURLWithPath: CommandLine.arguments[1])
let target = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
guard let source = CGImageSourceCreateWithURL(input as CFURL, nil),
      let master = CGImageSourceCreateImageAtIndex(source, 0, nil),
      master.width == master.height, master.width >= 1024,
      [.first, .last, .premultipliedFirst, .premultipliedLast].contains(master.alphaInfo) else {
    fatalError("Orbit requires a square transparent PNG of at least 1024 pixels.")
}

try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
for size in [16, 32, 128, 256, 512] {
    for scale in 1...2 {
        let pixels = size * scale
        let name = "icon_\(size)x\(size)" + (scale == 2 ? "@2x" : "") + ".png"
        let url = target.appendingPathComponent(name)
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: pixels
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
              image.width == pixels, image.height == pixels,
              let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)
        else { fatalError("Could not generate \(name)") }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { fatalError("Could not write \(name)") }
    }
}
