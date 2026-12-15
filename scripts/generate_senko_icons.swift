import AppKit
import Foundation
let root = URL(fileURLWithPath: CommandLine.arguments[1])
let files = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)!
for case let url as URL in files {
 let path = url.path
 // Preserve the separately authored mascot icon when regenerating brand marks.
 guard !url.lastPathComponent.hasPrefix("AppIcon-Senko"),
       !url.lastPathComponent.hasPrefix("ic_launcher_senko") else { continue }
 guard path.hasSuffix(".png"), (path.contains("/mipmap") && url.lastPathComponent.hasPrefix("ic_launcher") || path.contains("/AppIcon.appiconset/") || path.contains("/AlternateIcons/AppIcon-")) else { continue }
 guard let old = NSBitmapImageRep(contentsOf: url) else { continue }
 let w = old.pixelsWide, h = old.pixelsHigh
 let rep = NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:w,pixelsHigh:h,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
 NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep:rep)
 let dark = path.lowercased().contains("dark") || path.contains("night")
 let transparent = path.contains("foreground")
 let bg = dark ? NSColor(srgbRed:0.08,green:0.12,blue:0.15,alpha:1) : NSColor(srgbRed:0.94,green:0.96,blue:0.95,alpha:1)
 if !transparent { bg.setFill(); NSRect(x:0,y:0,width:w,height:h).fill() }
 let scale = CGFloat(w)/1024
 let stroke = NSBezierPath()
 // A single S stroke, centered within the adaptive-icon safe zone.
 stroke.move(to:NSPoint(x:665*scale,y:685*scale))
 stroke.curve(to:NSPoint(x:390*scale,y:530*scale),controlPoint1:NSPoint(x:390*scale,y:830*scale),controlPoint2:NSPoint(x:265*scale,y:580*scale))
 stroke.curve(to:NSPoint(x:625*scale,y:485*scale),controlPoint1:NSPoint(x:460*scale,y:495*scale),controlPoint2:NSPoint(x:560*scale,y:530*scale))
 stroke.curve(to:NSPoint(x:355*scale,y:330*scale),controlPoint1:NSPoint(x:770*scale,y:375*scale),controlPoint2:NSPoint(x:600*scale,y:190*scale))
 stroke.lineWidth = 86*scale; stroke.lineCapStyle = .round
 (dark ? NSColor(srgbRed:0.45,green:0.9,blue:0.76,alpha:1) : NSColor(srgbRed:0.05,green:0.38,blue:0.32,alpha:1)).setStroke(); stroke.stroke()
 NSGraphicsContext.restoreGraphicsState()
 try rep.representation(using:.png,properties:[:])!.write(to:url)
}
