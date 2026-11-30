#!/usr/bin/env swift
import AppKit
import Foundation

let root = URL(fileURLWithPath:FileManager.default.currentDirectoryPath).appendingPathComponent("Resources/Design/Assets.xcassets/AppIcon.appiconset")
try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
var entries: [[String:String]] = []
for side in [16,32,128,256,512] {
    for scale in [1,2] {
        let px = side * scale
        let bitmap = NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:px,pixelsHigh:px,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep:bitmap)
        let transform = NSAffineTransform()
        transform.scale(by:CGFloat(px)/1024)
        transform.concat()
        let shape = NSBezierPath(roundedRect:NSRect(x:75,y:74,width:874,height:874),xRadius:198,yRadius:198)
        NSGradient(colors:[NSColor(srgbRed:0.78,green:0.34,blue:0.12,alpha:1),NSColor(srgbRed:1,green:0.73,blue:0.33,alpha:1),NSColor(srgbRed:1,green:0.82,blue:0.49,alpha:1)])!.draw(in:shape,angle:50)
        NSColor(srgbRed:0.095,green:0.081,blue:0.063,alpha:1).setFill()
        for (x,y,h) in [(229,340,168),(370,262,382),(511,340,417),(652,463,200)] {
            let p = NSBezierPath()
            p.move(to:NSPoint(x:x,y:y)); p.line(to:NSPoint(x:x+106,y:y+44)); p.line(to:NSPoint(x:x+106,y:y+h+44)); p.line(to:NSPoint(x:x,y:y+h)); p.close(); p.fill()
        }
        NSGraphicsContext.restoreGraphicsState()
        let file = "icon_\(side)@\(scale)x.png"
        try bitmap.representation(using:.png,properties:[:])!.write(to:root.appendingPathComponent(file))
        entries.append(["idiom":"mac","size":"\(side)x\(side)","scale":"\(scale)x","filename":file])
    }
}
let json: [String:Any] = ["images":entries,"info":["author":"Cadence","version":1]]
try JSONSerialization.data(withJSONObject:json,options:[.prettyPrinted,.sortedKeys]).write(to:root.appendingPathComponent("Contents.json"))
try Data(#"{"info":{"author":"Cadence","version":1}}"#.utf8).write(to:root.deletingLastPathComponent().appendingPathComponent("Contents.json"))
