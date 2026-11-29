import CoreGraphics
import Foundation
import ImageIO

let destination = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)

func rgb(_ hex: UInt32) -> CGColor {
    CGColor(srgbRed: CGFloat(hex >> 16) / 255, green: CGFloat((hex >> 8) & 255) / 255,
            blue: CGFloat(hex & 255) / 255, alpha: 1)
}

// The front speech bubble forms a D. A white gap separates the two voices at Dock size.
func render(_ pixels: Int, to file: URL) throws {
    let context = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8,
                            bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.scaleBy(x: CGFloat(pixels) / 1024, y: CGFloat(pixels) / 1024)
    let tile = CGPath(roundedRect: CGRect(x: 85, y: 85, width: 854, height: 854),
                      cornerWidth: 194, cornerHeight: 194, transform: nil)
    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: -5), blur: 13,
                      color: CGColor(gray: 0.12, alpha: 0.16))
    context.setFillColor(rgb(0xFFFFFF))
    context.addPath(tile)
    context.fillPath()
    context.restoreGState()
    context.setStrokeColor(CGColor(gray: 0.55, alpha: 0.20))
    context.setLineWidth(2)
    context.addPath(tile)
    context.strokePath()

    let reply = CGMutablePath()
    reply.move(to: CGPoint(x: 399, y: 726))
    reply.addQuadCurve(to: CGPoint(x: 432, y: 759), control: CGPoint(x: 399, y: 759))
    reply.addLine(to: CGPoint(x: 587, y: 759))
    reply.addCurve(to: CGPoint(x: 775, y: 589), control1: CGPoint(x: 698, y: 759), control2: CGPoint(x: 775, y: 692))
    reply.addLine(to: CGPoint(x: 775, y: 419))
    reply.addQuadCurve(to: CGPoint(x: 752, y: 406), control: CGPoint(x: 775, y: 395))
    reply.addLine(to: CGPoint(x: 681, y: 449))
    reply.addLine(to: CGPoint(x: 399, y: 449))
    reply.closeSubpath()
    context.addPath(reply)
    context.setFillColor(rgb(0x8BACCC))
    context.fillPath()

    let initial = CGMutablePath()
    initial.move(to: CGPoint(x: 247, y: 597))
    initial.addQuadCurve(to: CGPoint(x: 285, y: 635), control: CGPoint(x: 247, y: 635))
    initial.addLine(to: CGPoint(x: 474, y: 635))
    initial.addCurve(to: CGPoint(x: 662, y: 463), control1: CGPoint(x: 586, y: 635), control2: CGPoint(x: 662, y: 567))
    initial.addCurve(to: CGPoint(x: 474, y: 291), control1: CGPoint(x: 662, y: 358), control2: CGPoint(x: 586, y: 291))
    initial.addLine(to: CGPoint(x: 360, y: 291))
    initial.addLine(to: CGPoint(x: 272, y: 235))
    initial.addQuadCurve(to: CGPoint(x: 247, y: 248), control: CGPoint(x: 247, y: 219))
    initial.closeSubpath()
    context.addPath(initial)
    context.setLineJoin(.round)
    context.setLineWidth(pixels <= 32 ? 66 : 45)
    context.setStrokeColor(rgb(0xFFFFFF))
    context.setFillColor(rgb(0x283D5A))
    context.drawPath(using: .fillStroke)
    context.addPath(initial)
    context.fillPath()

    let counter = CGMutablePath()
    counter.move(to: CGPoint(x: 362, y: 529))
    counter.addLine(to: CGPoint(x: 467, y: 529))
    counter.addArc(center: CGPoint(x: 467, y: 463), radius: 66, startAngle: .pi/2, endAngle: -.pi/2, clockwise: true)
    counter.addLine(to: CGPoint(x: 362, y: 397))
    counter.closeSubpath()
    context.addPath(counter)
    context.setFillColor(rgb(0xFFFFFF))
    context.fillPath()

    guard let image = context.makeImage(), let output = CGImageDestinationCreateWithURL(file as CFURL, "public.png" as CFString, 1, nil)
    else { throw CocoaError(.fileWriteUnknown) }
    CGImageDestinationAddImage(output, image, nil)
    guard CGImageDestinationFinalize(output) else { throw CocoaError(.fileWriteUnknown) }
}

for points in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let name = "icon_\(points)x\(points)" + (scale == 2 ? "@2x" : "") + ".png"
        try render(points * scale, to: destination.appendingPathComponent(name))
    }
}
