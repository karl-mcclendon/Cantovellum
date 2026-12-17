import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let space = CGColorSpace(name: CGColorSpace.sRGB)!

func color(_ hex: Int, _ alpha: CGFloat = 1) -> CGColor {
    let channels = [16, 8, 0].map { CGFloat(hex >> $0 & 255) / 255 }
    return CGColor(colorSpace: space, components: channels + [alpha])!
}

func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }

func path(_ x: CGFloat, _ y: CGFloat, _ draw: (CGMutablePath) -> Void) -> CGPath {
    let p = CGMutablePath()
    p.move(to: point(x, y))
    draw(p)
    return p
}

extension CGMutablePath {
    func line(_ x: CGFloat, _ y: CGFloat) { addLine(to: point(x, y)) }
    func curve(_ a: CGFloat, _ b: CGFloat, _ c: CGFloat, _ d: CGFloat, _ x: CGFloat, _ y: CGFloat) {
        addCurve(to: point(x, y), control1: point(a, b), control2: point(c, d))
    }
}

func bitmap(_ pixels: Int) -> CGContext {
    CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: pixels * 4,
              space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
}

struct Artwork {
    let c: CGContext
    let small: Bool

    func layer(_ body: () -> Void) {
        c.saveGState()
        body()
        c.restoreGState()
    }

    func fill(_ path: CGPath, _ ink: CGColor) {
        c.addPath(path)
        c.setFillColor(ink)
        c.fillPath()
    }

    func stroke(_ path: CGPath, _ width: CGFloat, _ ink: CGColor) {
        c.addPath(path)
        c.setLineWidth(width)
        c.setStrokeColor(ink)
        c.strokePath()
    }

    func shade(_ path: CGPath, from: CGPoint, to: CGPoint, _ colors: [CGColor]) {
        layer {
            c.addPath(path)
            c.clip()
            let gradient = CGGradient(colorsSpace: space, colors: colors as CFArray, locations: nil)!
            c.drawLinearGradient(gradient, start: from, end: to, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        }
    }

    func glow(_ center: CGPoint, _ radius: CGFloat, _ hex: Int, _ alpha: CGFloat) {
        let colors = [color(hex, alpha), color(hex, 0)]
        let gradient = CGGradient(colorsSpace: space, colors: colors as CFArray, locations: nil)!
        c.drawRadialGradient(gradient, startCenter: center, startRadius: 0, endCenter: center, endRadius: radius, options: [])
    }

    func cast(_ path: CGPath, _ ink: CGColor, _ drop: CGFloat, _ blur: CGFloat) {
        layer {
            c.setShadow(offset: CGSize(width: 0, height: -drop * c.ctm.a), blur: blur * c.ctm.a, color: ink)
            fill(path, ink)
        }
    }

    func draw() {
        let plate = path(512, 100) { p in
            p.line(656, 100)
            p.curve(758, 100, 812, 110, 862, 160)
            p.curve(912, 210, 924, 265, 924, 368)
            p.line(924, 656)
            p.curve(924, 759, 912, 814, 862, 864)
            p.curve(812, 914, 758, 924, 656, 924)
            p.line(368, 924)
            p.curve(266, 924, 212, 914, 162, 864)
            p.curve(112, 814, 100, 759, 100, 656)
            p.line(100, 368)
            p.curve(100, 265, 112, 210, 162, 160)
            p.curve(212, 110, 266, 100, 368, 100)
            p.closeSubpath()
        }
        cast(plate, color(0x000514, 0.35), 12, 23)
        shade(plate, from: point(344, 98), to: point(672, 914),
              [color(0x35455B), color(0x16253A), color(0x071222)])
        layer {
            c.addPath(plate)
            c.clip()
            glow(point(194, 130), 660, 0x89B1DE, 0.18)
            glow(point(524, 672), 520, 0x225CAA, 0.19)
            if !small {
                stroke(plate, 11, color(0x050916, 0.4))
                c.translateBy(x: 0, y: 2)
                stroke(plate, 6, color(0xB8D9FF, 0.53))
                c.translateBy(x: 0, y: -2)
                drawStaff()
            }
            drawQuill()
        }
    }

    func drawStaff() {
        layer {
            for i in 0..<5 {
                let n = CGFloat(i)
                let line = path(94, 519 + n * 55) { p in
                    p.curve(278, 517 + n * 55, 561, 864 + n * 32, 942, 394 + n * 67)
                }
                c.addPath(line)
                c.setLineWidth(5)
                c.replacePathWithStrokedPath()
                let mask = c.path!
                c.beginPath()
                shade(mask, from: point(95, 0), to: point(925, 0),
                      [color(0x77C9F6, 0), color(0x77C9F6, 0.59), color(0x77C9F6, 0)])
            }
        }
    }

    func drawQuill() {
        let outline = path(801, 190) { p in
            p.curve(624, 187, 481, 207, 390, 330)
            if !small {
                p.curve(437, 307, 466, 297, 497, 294)
                p.curve(388, 344, 347, 380, 340, 461)
                p.curve(369, 431, 403, 409, 439, 389)
                p.curve(381, 436, 367, 498, 399, 546)
            } else {
                p.line(492, 291)
                p.curve(330, 398, 341, 498, 399, 546)
            }
            p.line(446, 564)
            p.curve(521, 553, 586, 523, 650, 455)
            p.curve(616, 467, 577, 474, 537, 471)
            p.curve(648, 446, 696, 406, 739, 328)
            if !small {
                p.curve(716, 342, 687, 348, 657, 353)
                p.curve(733, 316, 750, 298, 770, 249)
            }
            p.curve(785, 215, 791, 203, 801, 190)
            p.closeSubpath()
        }
        let stem = path(small ? 348 : 366, 724) { p in
            p.curve(small ? 343 : 367, 521, 457, 369, 752, 226)
            p.curve(507, 369, small ? 426 : 405, 522, 408, 706)
            p.closeSubpath()
        }
        let split = path(380, 554) { p in
            p.curve(435, 426, 547, 314, 752, 226)
            p.curve(553, 353, 475, 440, 449, 568)
            p.line(384, 569)
            p.closeSubpath()
        }
        let feather = outline.subtracting(split)
        cast(feather, color(0x000410, 0.8), 17, 28)
        cast(stem, color(0x010817, 0.8), 8, 13)
        shade(feather, from: point(424, 299), to: point(654, 559),
              [color(0xFFFFFA), color(0xFFEDCE), color(0xCDA775)])
        layer {
            c.addPath(feather)
            c.clip()
            if !small {
                glow(point(410, 496), 242, 0xD69F60, 0.5)
                glow(point(568, 242), 312, 0xFFFFFF, 0.74)
            }
            let vane = path(399, 587) { p in
                p.curve(442, 411, 560, 312, 801, 190)
                p.line(900, 665)
                p.line(405, 665)
                p.closeSubpath()
            }
            shade(vane, from: point(546, 315), to: point(646, 477),
                  [color(0xB68A55), color(0xF9E3BB), color(0xFFF8E7)])
            if !small {
                stroke(feather, 4, color(0xFFFDF3, 0.74))
                glow(point(718, 249), 250, 0xFFFEF7, 0.66)
            }
        }
        shade(stem, from: point(367, 701), to: point(603, 295),
              [color(0xD4AA70), color(0xFFF3D7), color(0xFFFFFF)])
        if !small {
            layer {
                c.addPath(stem)
                c.clip()
                let ridge = path(383, 709) { p in
                    p.curve(393, 519, 495, 367, 752, 226)
                    p.line(850, 737)
                    p.closeSubpath()
                }
                shade(ridge, from: point(389, 675), to: point(585, 315),
                      [color(0xAC7644), color(0xE4B779), color(0xFFF6DB)])
                stroke(stem, 4, color(0xFFF8DE, 0.85))
            }
        }
        let head = path(408, 704) { p in
            p.curve(410, 740, 368, 784, 307, small ? 815 : 798)
            p.curve(250, small ? 832 : 810, 205, 792, 205, 751)
            p.curve(205, 712, 246, small ? 652 : 672, 303, small ? 641 : 658)
            p.curve(332, small ? 633 : 651, 353, small ? 634 : 652, 369, small ? 641 : 658)
            p.curve(392, 665, 408, 682, 408, 704)
            p.closeSubpath()
        }
        glow(point(286, 727), 186, 0x087FFF, 0.52)
        cast(head, color(0x001334, 0.87), 8, 12)
        shade(head, from: point(274, 647), to: point(325, 798),
              [color(0xC6FAFF), color(0x72D7FF), color(0x409BFF), color(0x1255CF)])
        if !small {
            layer {
                c.addPath(head)
                c.clip()
                stroke(head, 5, color(0xD4FFFF, 0.56))
                glow(point(254, 701), 57, 0xEBFFFF, 0.43)
                let shine = path(214, 751) { p in
                    p.curve(216, 689, 333, 633, 387, 681)
                    p.curve(338, 650, 231, 696, 214, 751)
                    p.closeSubpath()
                }
                fill(shine, color(0xE8FCFF, 0.54))
            }
        }
    }
}

func render(_ size: Int, to url: URL) {
    let pixels = max(256, size)
    let context = bitmap(pixels)
    context.translateBy(x: 0, y: CGFloat(pixels))
    let scale = CGFloat(pixels) / 1024
    context.scaleBy(x: scale, y: -scale)
    if size <= 32 {
        context.translateBy(x: -32, y: -32)
        context.scaleBy(x: 1.0625, y: 1.0625)
    }
    Artwork(c: context, small: size <= 32).draw()
    let output = bitmap(size)
    output.interpolationQuality = .high
    output.draw(context.makeImage()!, in: CGRect(x: 0, y: 0, width: size, height: size))
    let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(destination, output.makeImage()!, nil)
    precondition(CGImageDestinationFinalize(destination))
}

let project = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
let destination = CommandLine.arguments.dropFirst().first.map { URL(fileURLWithPath: $0) }
    ?? project.appendingPathComponent("Resources/Cantovellum.icns")
let manager = FileManager.default
let directory = manager.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).iconset")
try manager.createDirectory(at: directory, withIntermediateDirectories: false)
defer { try? manager.removeItem(at: directory) }
for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let name = "icon_\(size)x\(size)" + (scale == 2 ? "@2x" : "") + ".png"
        render(size * scale, to: directory.appendingPathComponent(name))
    }
}
let compiler = Process()
compiler.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
compiler.arguments = ["-c", "icns", directory.path, "-o", destination.path]
try compiler.run()
compiler.waitUntilExit()
if compiler.terminationStatus != 0 { throw CocoaError(.fileWriteUnknown) }

