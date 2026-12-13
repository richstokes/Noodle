// Draws the Noodle app icon: a guitar neck with one string bent into a noodle.
// Usage: swift icon/make-icon.swift icon/AppIcon.png
import AppKit

let size: CGFloat = 1024
let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "AppIcon.png"

let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size), pixelsHigh: Int(size),
                           bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                           colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
let ctx = NSGraphicsContext.current!.cgContext

func color(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(red: CGFloat((hex >> 16) & 0xff) / 255, green: CGFloat((hex >> 8) & 0xff) / 255,
            blue: CGFloat(hex & 0xff) / 255, alpha: a)
}

// macOS icon grid: 824pt rounded square centred in 1024, ~185pt corner radius.
let tile = CGRect(x: 100, y: 100, width: 824, height: 824)
let tilePath = CGPath(roundedRect: tile, cornerWidth: 185, cornerHeight: 185, transform: nil)

// Drop shadow under the tile.
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -12), blur: 28, color: color(0x000000, 0.35))
ctx.addPath(tilePath)
ctx.setFillColor(color(0x2a1a12))
ctx.fillPath()
ctx.restoreGState()

ctx.saveGState()
ctx.addPath(tilePath)
ctx.clip()

// Background: warm sunset gradient.
let bg = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                    colors: [color(0xff7a45), color(0xe8456b), color(0x7a2e8f)] as CFArray,
                    locations: [0, 0.55, 1])!
ctx.drawLinearGradient(bg, start: CGPoint(x: 200, y: 924), end: CGPoint(x: 824, y: 100), options: [])

// Fretboard: a dark rosewood band running diagonally across the tile.
ctx.saveGState()
ctx.translateBy(x: 512, y: 512)
ctx.rotate(by: -.pi / 9)
let board = CGRect(x: -700, y: -215, width: 1400, height: 430)
ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 30, color: color(0x000000, 0.35))
ctx.setFillColor(color(0x3b2418))
ctx.fill(board)
ctx.setShadow(offset: .zero, blur: 0, color: nil)
let wood = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                      colors: [color(0x4a2e1f), color(0x321d13)] as CFArray, locations: [0, 1])!
ctx.saveGState()
ctx.clip(to: board)
ctx.drawLinearGradient(wood, start: CGPoint(x: 0, y: 215), end: CGPoint(x: 0, y: -215), options: [])
ctx.restoreGState()

// Frets.
for x in stride(from: -560.0, through: 560.0, by: 230.0) {
    let fret = CGRect(x: x - 9, y: -215, width: 18, height: 430)
    let metal = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                           colors: [color(0xf4f1ea), color(0x9c968c)] as CFArray, locations: [0, 1])!
    ctx.saveGState()
    ctx.clip(to: fret)
    ctx.drawLinearGradient(metal, start: CGPoint(x: x - 9, y: 0), end: CGPoint(x: x + 9, y: 0), options: [])
    ctx.restoreGState()
}

// Inlay dots between frets.
ctx.setFillColor(color(0xf3e9d8, 0.9))
for x in [-215.0, 245.0] {
    ctx.fillEllipse(in: CGRect(x: x - 26, y: -26, width: 52, height: 52))
}

// Five straight strings plus one wiggly noodle string in the middle.
let stringYs: [CGFloat] = [-175, -105, -35, 35, 105, 175]
let noodleIndex = 2
for (i, y) in stringYs.enumerated() where i != noodleIndex {
    let w: CGFloat = 5 + CGFloat(5 - i) * 1.6
    ctx.setStrokeColor(color(0x000000, 0.35))
    ctx.setLineWidth(w)
    ctx.move(to: CGPoint(x: -700, y: y - 5)); ctx.addLine(to: CGPoint(x: 700, y: y - 5)); ctx.strokePath()
    ctx.setStrokeColor(color(0xe9e4da))
    ctx.move(to: CGPoint(x: -700, y: y)); ctx.addLine(to: CGPoint(x: 700, y: y)); ctx.strokePath()
}

// The noodle: a fat golden squiggle that loops off the string.
let noodle = CGMutablePath()
let baseY = stringYs[noodleIndex]
noodle.move(to: CGPoint(x: -700, y: baseY))
noodle.addLine(to: CGPoint(x: -330, y: baseY))
noodle.addCurve(to: CGPoint(x: -170, y: baseY + 150),
                control1: CGPoint(x: -250, y: baseY), control2: CGPoint(x: -250, y: baseY + 150))
noodle.addCurve(to: CGPoint(x: -40, y: baseY + 40),
                control1: CGPoint(x: -90, y: baseY + 150), control2: CGPoint(x: -120, y: baseY + 40))
// A little loop-the-loop.
noodle.addCurve(to: CGPoint(x: 70, y: baseY + 190),
                control1: CGPoint(x: 60, y: baseY + 40), control2: CGPoint(x: 160, y: baseY + 150))
noodle.addCurve(to: CGPoint(x: 90, y: baseY - 20),
                control1: CGPoint(x: -20, y: baseY + 230), control2: CGPoint(x: -30, y: baseY + 20))
noodle.addCurve(to: CGPoint(x: 280, y: baseY + 120),
                control1: CGPoint(x: 190, y: baseY - 50), control2: CGPoint(x: 200, y: baseY + 120))
noodle.addCurve(to: CGPoint(x: 420, y: baseY),
                control1: CGPoint(x: 360, y: baseY + 120), control2: CGPoint(x: 350, y: baseY))
noodle.addLine(to: CGPoint(x: 700, y: baseY))

ctx.setLineCap(.round)
ctx.setLineJoin(.round)
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 14, color: color(0x000000, 0.45))
ctx.addPath(noodle)
ctx.setStrokeColor(color(0xd9952b))
ctx.setLineWidth(46)
ctx.strokePath()
ctx.restoreGState()
ctx.addPath(noodle)
ctx.setStrokeColor(color(0xffc847))
ctx.setLineWidth(34)
ctx.strokePath()
ctx.saveGState()
ctx.translateBy(x: -4, y: 8)
ctx.addPath(noodle)
ctx.setStrokeColor(color(0xfff1b8, 0.85))
ctx.setLineWidth(9)
ctx.strokePath()
ctx.restoreGState()

ctx.restoreGState() // fretboard transform

// Soft gloss on the top half of the tile.
let gloss = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                       colors: [color(0xffffff, 0.18), color(0xffffff, 0)] as CFArray, locations: [0, 1])!
ctx.drawLinearGradient(gloss, start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 560), options: [])
ctx.restoreGState() // tile clip

// Thin inner border so the tile reads on dark docks.
ctx.addPath(tilePath)
ctx.setStrokeColor(color(0xffffff, 0.12))
ctx.setLineWidth(3)
ctx.strokePath()

NSGraphicsContext.current = nil
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
print("Wrote \(out)")
