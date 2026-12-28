// Draws the picture behind the icons in the disk image's window: `swift background.swift out.png 2`.
// Finder writes the icons' names in black or white depending on the Mac's appearance, so the
// violet behind them is one both can be read on (about 4.5 to 1 each way).
import AppKit

let scale = CGFloat(Double(CommandLine.arguments[2])!)
// The last 28 points may lie under Finder's path bar, for people who have it on.
let size = CGSize(width: 640, height: 498)
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale), pixelsHigh: Int(size.height * scale),
                           bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                           colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
rep.size = size
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
let context = NSGraphicsContext.current!.cgContext
// From here y runs down, as in the window.
context.translateBy(x: 0, y: size.height)
context.scaleBy(x: 1, y: -1)
NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)

NSColor(srgbRed: 0x7C / 255, green: 0x5C / 255, blue: 1, alpha: 1).setFill()
CGRect(origin: .zero, size: size).fill()

// The way from the app to the Applications folder, as a wave.
let wave = NSBezierPath()
let start: CGFloat = 254, end: CGFloat = 364, middle: CGFloat = 138
for step in 0...120 {
    let x = start + (end - start) * CGFloat(step) / 120
    let point = CGPoint(x: x, y: middle + 9 * sin((x - start) / (end - start) * 4 * .pi))
    step == 0 ? wave.move(to: point) : wave.line(to: point)
}
// It settles before the arrowhead.
wave.curve(to: CGPoint(x: end + 24, y: middle), controlPoint1: CGPoint(x: end + 5, y: middle + 5), controlPoint2: CGPoint(x: end + 12, y: middle))
wave.move(to: CGPoint(x: end + 13, y: middle - 12))
wave.line(to: CGPoint(x: end + 25, y: middle))
wave.line(to: CGPoint(x: end + 13, y: middle + 12))
wave.lineWidth = 5
wave.lineCapStyle = .round
wave.lineJoinStyle = .round
NSColor.white.setStroke()
wave.stroke()

func write(_ text: String, at point: CGPoint, size: CGFloat, weight: NSFont.Weight, colour: NSColor) {
    NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: colour]).draw(at: point)
}

let card = CGRect(x: 32, y: 268, width: size.width - 64, height: 170)
NSColor.white.setFill()
NSBezierPath(roundedRect: card, xRadius: 14, yRadius: 14).fill()
let ink = NSColor(srgbRed: 0.09, green: 0.07, blue: 0.16, alpha: 1)
write("Opening it the first time", at: CGPoint(x: 56, y: 286), size: 16, weight: .semibold, colour: ink)
let steps = ["Open Wavesnap. When your Mac says it can’t check it, close the message.",
             "Go to System Settings > Privacy & Security and scroll down.",
             "Click Open Anyway beside Wavesnap. You only do this once."]
for (index, step) in steps.enumerated() {
    let y = 320 + CGFloat(index) * 34
    NSColor(srgbRed: 0x7C / 255, green: 0x5C / 255, blue: 1, alpha: 1).setFill()
    NSBezierPath(ovalIn: CGRect(x: 56, y: y, width: 22, height: 22)).fill()
    let number = NSAttributedString(string: "\(index + 1)", attributes: [.font: NSFont.systemFont(ofSize: 12, weight: .bold), .foregroundColor: NSColor.white])
    number.draw(at: CGPoint(x: 67 - number.size().width / 2, y: y + 11 - number.size().height / 2))
    write(step, at: CGPoint(x: 88, y: y + 3), size: 13, weight: .regular, colour: ink)
}
NSGraphicsContext.current!.flushGraphics()
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
