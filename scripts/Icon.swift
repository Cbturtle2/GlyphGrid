import AppKit

let path = CommandLine.arguments[1]
for size in [16,32,64,128,256,512,1024] {
    let image = NSImage(size:NSSize(width:size,height:size),flipped:false) { _ in
        guard let cg = NSGraphicsContext.current?.cgContext else { return false }
        cg.scaleBy(x:CGFloat(size)/128,y:CGFloat(size)/128)
        let tile = NSBezierPath(roundedRect:NSRect(x:9,y:9,width:110,height:110),xRadius:27,yRadius:27)
        NSGradient(starting:NSColor(srgbRed:0.33,green:0.42,blue:0.84,alpha:1),
                   ending:NSColor(srgbRed:0.17,green:0.22,blue:0.58,alpha:1))?.draw(in:tile,angle:-46)
        cg.saveGState(); tile.addClip()
        if size >= 64 {
            cg.setFillColor(NSColor.white.withAlphaComponent(0.2).cgColor)
            for x in stride(from:22,to:112,by:12) { for y in stride(from:22,to:112,by:12) {
                cg.fillEllipse(in:CGRect(x:x,y:y,width:1,height:1))
            }}
        }
        cg.setLineCap(.round); cg.setLineJoin(.round); cg.setLineWidth(4.7); cg.setStrokeColor(NSColor.white.cgColor)
        cg.move(to:CGPoint(x:47,y:91)); cg.addLine(to:CGPoint(x:36,y:91)); cg.addLine(to:CGPoint(x:36,y:37)); cg.addLine(to:CGPoint(x:47,y:37))
        cg.move(to:CGPoint(x:81,y:91)); cg.addLine(to:CGPoint(x:92,y:91)); cg.addLine(to:CGPoint(x:92,y:37)); cg.addLine(to:CGPoint(x:81,y:37))
        cg.move(to:CGPoint(x:55,y:82)); cg.addLine(to:CGPoint(x:73,y:82))
        cg.move(to:CGPoint(x:64,y:82)); cg.addLine(to:CGPoint(x:64,y:46))
        cg.move(to:CGPoint(x:55,y:46)); cg.addLine(to:CGPoint(x:73,y:46))
        cg.strokePath(); cg.restoreGState()
        return true
    }
    guard let tiff = image.tiffRepresentation, let bitmap = NSBitmapImageRep(data:tiff),
          let data = bitmap.representation(using:.png,properties:[:]) else { exit(1) }
    try data.write(to:URL(fileURLWithPath:"\(path)/\(size).png"))
}

// Write PNG-backed ICNS chunks without relying on iconutil's platform validators.
func word(_ value: Int) -> Data {
    var n = UInt32(value).bigEndian
    return withUnsafeBytes(of:&n) { Data($0) }
}
var payload = Data()
for (size,tag) in [(16,"icp4"),(32,"icp5"),(64,"icp6"),(128,"ic07"),(256,"ic08"),(512,"ic09"),(1024,"ic10")] {
    let png = try Data(contentsOf:URL(fileURLWithPath:"\(path)/\(size).png"))
    payload += Data(tag.utf8) + word(png.count+8) + png
}
try (Data("icns".utf8) + word(payload.count+8) + payload).write(to:URL(fileURLWithPath:path+"/AppIcon.icns"))
