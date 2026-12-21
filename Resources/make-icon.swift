// Renders the app icon: swift Resources/make-icon.swift <output.png>
// A ginger cat's face in sunglasses with the Russian flag in one lens and the US flag in the other.
import AppKit

let size: CGFloat = 1024
let output = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "icon.png"

let space = CGColorSpace(name: CGColorSpace.sRGB)!
let ctx = CGContext(data: nil, width: Int(size), height: Int(size), bitsPerComponent: 8, bytesPerRow: 0,
                    space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!

func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
}

func gradient(_ colors: [UInt32]) -> CGGradient {
    CGGradient(colorsSpace: space, colors: colors.map { color($0) } as CFArray, locations: nil)!
}

func ellipse(_ rect: CGRect) -> CGPath { CGPath(ellipseIn: rect, transform: nil) }

func polygon(_ points: [CGPoint]) -> CGPath {
    let path = CGMutablePath()
    path.addLines(between: points)
    path.closeSubpath()
    return path
}

/// Fills the path with a vertical gradient (top color first).
func fill(_ path: CGPath, _ colors: [UInt32]) {
    ctx.saveGState()
    ctx.addPath(path)
    ctx.clip()
    let box = path.boundingBox
    ctx.drawLinearGradient(gradient(colors), start: CGPoint(x: 0, y: box.maxY), end: CGPoint(x: 0, y: box.minY), options: [])
    ctx.restoreGState()
}

func fill(_ path: CGPath, _ hex: UInt32, _ alpha: CGFloat = 1) {
    ctx.addPath(path)
    ctx.setFillColor(color(hex, alpha))
    ctx.fillPath()
}

/// A triangle with rounded corners: filled and stroked with the same color and a round join.
func softTriangle(_ points: [CGPoint], _ hex: UInt32, rounding: CGFloat) {
    let path = polygon(points)
    fill(path, hex)
    ctx.addPath(path)
    ctx.setStrokeColor(color(hex))
    ctx.setLineWidth(rounding)
    ctx.setLineJoin(.round)
    ctx.strokePath()
}

// The whole icon is the cat's face: fur fills the rounded square edge to edge, no ears, and the whiskers and
// cheek stripes run off the edges. A schematic cat, no background.
let faceScale: CGFloat = 1.5
let eyesY: CGFloat = 548
let fur: [UInt32] = [0xFFB061, 0xF0782A]
let dark: UInt32 = 0x4A2C17

let tilePath = CGPath(roundedRect: CGRect(x: 52, y: 52, width: 920, height: 920),
                      cornerWidth: 207, cornerHeight: 207, transform: nil)
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 24, color: color(0x000000, 0.3))
fill(tilePath, 0xF0782A)
ctx.restoreGState()
ctx.saveGState()
ctx.addPath(tilePath)
ctx.clip()
fill(tilePath, fur)

// The face is drawn on a 1024 grid with the eyes at y = 500, then scaled around them.
ctx.translateBy(x: 512, y: eyesY)
ctx.scaleBy(x: faceScale, y: faceScale)
ctx.translateBy(x: -512, y: -500)

// Tabby stripes on the forehead.
ctx.setLineCap(.round)
ctx.setStrokeColor(color(0xD9480F, 0.85))
for (x, top, bottom, width) in [(512.0, 752.0, 640.0, 30.0), (437.0, 742.0, 662.0, 24.0), (587.0, 742.0, 662.0, 24.0)] {
    ctx.setLineWidth(CGFloat(width))
    ctx.beginPath()
    ctx.move(to: CGPoint(x: x, y: top))
    ctx.addLine(to: CGPoint(x: x, y: bottom))
    ctx.strokePath()
}
// Stripes on the cheeks.
ctx.setLineWidth(20)
for side: CGFloat in [-1, 1] {
    for (dy, length) in [(0.0, 130.0), (-44.0, 116.0)] {
        // From the edge of the icon inwards.
        let start = CGPoint(x: 512 + side * 380, y: 440 + CGFloat(dy))
        ctx.beginPath()
        ctx.move(to: start)
        ctx.addLine(to: CGPoint(x: start.x - side * CGFloat(length), y: start.y - 8))
        ctx.strokePath()
    }
}

// Light muzzle and chin.
let muzzle = CGMutablePath()
muzzle.addPath(ellipse(CGRect(x: 392, y: 250, width: 140, height: 120)))
muzzle.addPath(ellipse(CGRect(x: 492, y: 250, width: 140, height: 120)))
muzzle.addPath(ellipse(CGRect(x: 437, y: 215, width: 150, height: 90)))
fill(muzzle, [0xFFFAF0, 0xFFE8CC])

// Eyes with a flag reflected in each pupil.
func drawRussianFlag(in rect: CGRect) {
    let stripe = rect.height / 3
    for (index, hex) in [0xD52B1E, 0x0039A6, 0xFFFFFF].enumerated() as EnumeratedSequence<[UInt32]> {
        fill(CGPath(rect: CGRect(x: rect.minX, y: rect.minY + CGFloat(index) * stripe, width: rect.width, height: stripe + 0.5),
                    transform: nil), hex)
    }
}

func drawUSFlag(in rect: CGRect) {
    let stripe = rect.height / 13
    for index in 0..<13 {
        fill(CGPath(rect: CGRect(x: rect.minX, y: rect.minY + CGFloat(index) * stripe, width: rect.width, height: stripe + 0.5),
                    transform: nil), index % 2 == 0 ? 0xB22234 : 0xFFFFFF)
    }
    let canton = CGRect(x: rect.minX, y: rect.maxY - stripe * 7, width: rect.width * 0.42, height: stripe * 7)
    fill(CGPath(rect: canton, transform: nil), 0x3C3B6E)
    let columns = 5, rows = 4
    for row in 0..<rows {
        for column in 0..<columns {
            let x = canton.minX + canton.width * (CGFloat(column) + 0.5) / CGFloat(columns)
            let y = canton.minY + canton.height * (CGFloat(row) + 0.5) / CGFloat(rows)
            fill(ellipse(CGRect(x: x - 5, y: y - 5, width: 10, height: 10)), 0xFFFFFF)
        }
    }
}

/// Sunglasses: a flag fills each lens, with a glare and a slight darkening towards the bottom.
func drawSunglasses(left: CGPoint, right: CGPoint) {
    let lensSize = CGSize(width: 240, height: 188)
    let frame: UInt32 = 0x1E1B18
    let frameWidth: CGFloat = 22

    func lensPath(_ center: CGPoint) -> CGPath {
        CGPath(roundedRect: CGRect(x: center.x - lensSize.width / 2, y: center.y - lensSize.height / 2,
                                   width: lensSize.width, height: lensSize.height),
               cornerWidth: 68, cornerHeight: 68, transform: nil)
    }

    ctx.setLineCap(.round)
    ctx.setStrokeColor(color(frame))
    // Bridge.
    ctx.setLineWidth(20)
    ctx.beginPath()
    ctx.move(to: CGPoint(x: left.x + lensSize.width / 2 - 6, y: left.y + 52))
    ctx.addQuadCurve(to: CGPoint(x: right.x - lensSize.width / 2 + 6, y: right.y + 52),
                     control: CGPoint(x: (left.x + right.x) / 2, y: left.y + 84))
    ctx.strokePath()

    for (center, flag) in [(left, drawRussianFlag), (right, drawUSFlag)] as [(CGPoint, (CGRect) -> Void)] {
        let lens = lensPath(center)
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -8), blur: 18, color: color(0x000000, 0.35))
        fill(lens, frame)
        ctx.restoreGState()

        ctx.saveGState()
        ctx.addPath(lens)
        ctx.clip()
        flag(lens.boundingBox)
        // Tinted glass: darker at the bottom.
        let box = lens.boundingBox
        let tint = CGGradient(colorsSpace: space, colors: [color(0x000000, 0), color(0x000000, 0.35)] as CFArray, locations: nil)!
        ctx.drawLinearGradient(tint, start: CGPoint(x: 0, y: box.midY + 30), end: CGPoint(x: 0, y: box.minY), options: [])
        // Glare: a slanted light band across the upper left.
        fill(polygon([CGPoint(x: box.minX + 36, y: box.maxY), CGPoint(x: box.minX + 106, y: box.maxY),
                      CGPoint(x: box.minX + 26, y: box.minY + 36), CGPoint(x: box.minX - 44, y: box.minY + 36)]), 0xFFFFFF, 0.28)
        fill(polygon([CGPoint(x: box.minX + 124, y: box.maxY), CGPoint(x: box.minX + 146, y: box.maxY),
                      CGPoint(x: box.minX + 66, y: box.minY + 36), CGPoint(x: box.minX + 44, y: box.minY + 36)]), 0xFFFFFF, 0.2)
        ctx.restoreGState()

        ctx.addPath(lens)
        ctx.setStrokeColor(color(frame))
        ctx.setLineWidth(frameWidth)
        ctx.strokePath()
    }
}

drawSunglasses(left: CGPoint(x: 374, y: 500), right: CGPoint(x: 650, y: 500))

// Nose.
softTriangle([CGPoint(x: 476, y: 382), CGPoint(x: 548, y: 382), CGPoint(x: 512, y: 340)], 0xF06595, rounding: 22)

// Mouth.
ctx.setStrokeColor(color(dark))
ctx.setLineWidth(11)
ctx.setLineCap(.round)
ctx.setLineJoin(.round)
ctx.beginPath()
ctx.move(to: CGPoint(x: 512, y: 336))
ctx.addLine(to: CGPoint(x: 512, y: 306))
ctx.addQuadCurve(to: CGPoint(x: 452, y: 300), control: CGPoint(x: 488, y: 276))
ctx.move(to: CGPoint(x: 512, y: 306))
ctx.addQuadCurve(to: CGPoint(x: 572, y: 300), control: CGPoint(x: 536, y: 276))
ctx.strokePath()

// Whiskers.
ctx.setStrokeColor(color(0xFFFFFF, 0.9))
ctx.setLineWidth(7)
for side: CGFloat in [-1, 1] {
    for (startY, endY, bend) in [(330.0, 372.0, 14.0), (312.0, 312.0, 6.0), (294.0, 252.0, -2.0)] {
        let start = CGPoint(x: 512 + side * 92, y: CGFloat(startY))
        let end = CGPoint(x: 512 + side * 420, y: CGFloat(endY) + (CGFloat(endY) - CGFloat(startY)) * 0.4)
        ctx.beginPath()
        ctx.move(to: start)
        ctx.addQuadCurve(to: end, control: CGPoint(x: (start.x + end.x) / 2, y: (start.y + end.y) / 2 + CGFloat(bend)))
        ctx.strokePath()
    }
}

ctx.restoreGState()

let image = ctx.makeImage()!
let rep = NSBitmapImageRep(cgImage: image)
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: output))
print("Wrote \(output)")
