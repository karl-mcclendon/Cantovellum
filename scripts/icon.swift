import AppKit
import UniformTypeIdentifiers

let resources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    .appendingPathComponent("Resources")
let destination = CommandLine.arguments.dropFirst().first.map { URL(fileURLWithPath: $0) }
    ?? resources.appendingPathComponent("Cantovellum.icns")
let space = CGColorSpace(name: CGColorSpace.sRGB)!

func bitmap(_ pixels: Int) -> CGContext {
    CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
              space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
}

func rasterize(_ url: URL) throws -> CGImage {
    guard let artwork = NSImage(contentsOf: url) else { throw CocoaError(.fileReadCorruptFile) }
    let canvas = bitmap(1024)
    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }
    NSGraphicsContext.current = NSGraphicsContext(cgContext: canvas, flipped: false)
    canvas.setShadow(offset: CGSize(width: 0, height: -14), blur: 28, color: CGColor(gray: 0, alpha: 0.25))
    canvas.beginTransparencyLayer(auxiliaryInfo: nil)
    artwork.draw(in: CGRect(x: 0, y: 0, width: canvas.width, height: canvas.height))
    canvas.endTransparencyLayer()
    return canvas.makeImage()!
}

func render(_ image: CGImage, size: Int, to url: URL) throws {
    let output = bitmap(size)
    output.interpolationQuality = .high
    output.draw(image, in: CGRect(x: 0, y: 0, width: size, height: size))
    guard let png = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)
    else { throw CocoaError(.fileWriteUnknown) }
    CGImageDestinationAddImage(png, output.makeImage()!, nil)
    guard CGImageDestinationFinalize(png) else { throw CocoaError(.fileWriteUnknown) }
}

let image = try rasterize(resources.appendingPathComponent("Cantovellum.svg"))
let manager = FileManager.default
let directory = manager.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).iconset")
try manager.createDirectory(at: directory, withIntermediateDirectories: false)
defer { try? manager.removeItem(at: directory) }
for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let name = "icon_\(size)x\(size)" + (scale == 2 ? "@2x" : "") + ".png"
        try render(image, size: size * scale, to: directory.appendingPathComponent(name))
    }
}
let compiler = Process()
compiler.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
compiler.arguments = ["-c", "icns", directory.path, "-o", destination.path]
try compiler.run()
compiler.waitUntilExit()
if compiler.terminationStatus != 0 { throw CocoaError(.fileWriteUnknown) }

