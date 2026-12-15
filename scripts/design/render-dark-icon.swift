import AppKit
// Rasterize the existing Senko launch mark for opaque launcher assets.
let size = 1024
let c = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
c.setFillColor(CGColor(red: 32/255, green: 30/255, blue: 26/255, alpha: 1))
c.fill(CGRect(x: 0, y: 0, width: size, height: size))
// Same open ring and detached dot as SenkoLaunchMark.svg, in launcher framing.
c.translateBy(x: 0, y: 1024)
c.scaleBy(x: 1024/90, y: -1024/90)
c.translateBy(x: -9, y: -9)
let accent = CGColor(red: 1, green: 171/255, blue: 125/255, alpha: 1)
c.setStrokeColor(accent)
c.setLineWidth(7.2)
c.setLineCap(.round)
c.addArc(center: CGPoint(x: 53.8836, y: 54.0671), radius: 23.8, startAngle: -1.1548, endAngle: -0.4471 - 2 * .pi, clockwise: true)
c.strokePath()
c.setFillColor(accent)
c.fillEllipse(in: CGRect(x: 71.5, y: 27.3, width: 10.4, height: 10.4))
let rep = NSBitmapImageRep(cgImage: c.makeImage()!)
try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
