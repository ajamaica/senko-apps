import AppKit
import CoreGraphics

// Template glyphs for the share sheet rows: black on clear, 1024 px. iOS uses only their alpha.
// `swift draw_icons.swift <folder>` writes open.png, ask.png and save.png; each asset catalog holds them
// resized (sips) to 120, 180, 152 and 167 px. No 1024 px icon ships: that slot is the App Store icon, which must be opaque.
func render(_ name: String, _ draw: (CGContext) -> Void) {
    let size = 1024
    let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.setStrokeColor(CGColor(gray: 0, alpha: 1)); ctx.setFillColor(CGColor(gray: 0, alpha: 1))
    ctx.setLineWidth(68); ctx.setLineCap(.round); ctx.setLineJoin(.round)
    // Flip so y grows downward, as the shapes below are written.
    ctx.translateBy(x: 0, y: CGFloat(size)); ctx.scaleBy(x: 1, y: -1)
    draw(ctx)
    let rep = NSBitmapImageRep(cgImage: ctx.makeImage()!)
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1] + "/" + name + ".png"))
}

// Open: a rounded square open at its top right corner, an arrow leaving through it.
render("open") { c in
    let p = CGMutablePath()
    p.move(to: CGPoint(x: 470, y: 250))
    p.addLine(to: CGPoint(x: 330, y: 250))
    p.addArc(tangent1End: CGPoint(x: 190, y: 250), tangent2End: CGPoint(x: 190, y: 390), radius: 110)
    p.addLine(to: CGPoint(x: 190, y: 724))
    p.addArc(tangent1End: CGPoint(x: 190, y: 834), tangent2End: CGPoint(x: 300, y: 834), radius: 110)
    p.addLine(to: CGPoint(x: 664, y: 834))
    p.addArc(tangent1End: CGPoint(x: 774, y: 834), tangent2End: CGPoint(x: 774, y: 724), radius: 110)
    p.addLine(to: CGPoint(x: 774, y: 554))
    c.addPath(p); c.strokePath()
    c.move(to: CGPoint(x: 480, y: 544)); c.addLine(to: CGPoint(x: 834, y: 190)); c.strokePath()
    c.move(to: CGPoint(x: 600, y: 190)); c.addLine(to: CGPoint(x: 834, y: 190)); c.addLine(to: CGPoint(x: 834, y: 424)); c.strokePath()
}

// Ask: a speech bubble with its tail at the bottom left, three dots inside.
render("ask") { c in
    let p = CGMutablePath()
    p.move(to: CGPoint(x: 300, y: 200))
    p.addLine(to: CGPoint(x: 724, y: 200))
    p.addArc(tangent1End: CGPoint(x: 854, y: 200), tangent2End: CGPoint(x: 854, y: 330), radius: 130)
    p.addLine(to: CGPoint(x: 854, y: 560))
    p.addArc(tangent1End: CGPoint(x: 854, y: 690), tangent2End: CGPoint(x: 724, y: 690), radius: 130)
    p.addLine(to: CGPoint(x: 470, y: 690))
    p.addLine(to: CGPoint(x: 290, y: 850))
    p.addLine(to: CGPoint(x: 290, y: 690))
    p.addArc(tangent1End: CGPoint(x: 170, y: 690), tangent2End: CGPoint(x: 170, y: 560), radius: 120)
    p.addLine(to: CGPoint(x: 170, y: 330))
    p.addArc(tangent1End: CGPoint(x: 170, y: 200), tangent2End: CGPoint(x: 300, y: 200), radius: 130)
    p.closeSubpath()
    c.addPath(p); c.strokePath()
    for x in [362, 512, 662] { c.fillEllipse(in: CGRect(x: x - 44, y: 401, width: 88, height: 88)) }
}

// Save: a folder with a tab, an arrow coming down into it.
render("save") { c in
    let p = CGMutablePath()
    p.move(to: CGPoint(x: 150, y: 330))
    p.addArc(tangent1End: CGPoint(x: 150, y: 230), tangent2End: CGPoint(x: 250, y: 230), radius: 90)
    p.addLine(to: CGPoint(x: 400, y: 230))
    p.addLine(to: CGPoint(x: 490, y: 330))
    p.addLine(to: CGPoint(x: 774, y: 330))
    p.addArc(tangent1End: CGPoint(x: 874, y: 330), tangent2End: CGPoint(x: 874, y: 430), radius: 90)
    p.addLine(to: CGPoint(x: 874, y: 734))
    p.addArc(tangent1End: CGPoint(x: 874, y: 834), tangent2End: CGPoint(x: 774, y: 834), radius: 90)
    p.addLine(to: CGPoint(x: 250, y: 834))
    p.addArc(tangent1End: CGPoint(x: 150, y: 834), tangent2End: CGPoint(x: 150, y: 734), radius: 90)
    p.closeSubpath()
    c.addPath(p); c.strokePath()
    c.move(to: CGPoint(x: 512, y: 450)); c.addLine(to: CGPoint(x: 512, y: 700)); c.strokePath()
    c.move(to: CGPoint(x: 412, y: 610)); c.addLine(to: CGPoint(x: 512, y: 710)); c.addLine(to: CGPoint(x: 612, y: 610)); c.strokePath()
}
