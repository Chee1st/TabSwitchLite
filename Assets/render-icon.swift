import AppKit
import CoreGraphics
let size = 1024
let cs = CGColorSpace(name: CGColorSpace.sRGB)!
let c = CGContext(data: nil,width: size,height: size,bitsPerComponent: 8,bytesPerRow: size*4,space: cs,bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
c.translateBy(x: 0, y: CGFloat(size)); c.scaleBy(x: 1,y: -1)
func color(_ rgb: UInt32) -> CGColor { CGColor(srgbRed: CGFloat((rgb>>16)&255)/255,green: CGFloat((rgb>>8)&255)/255,blue: CGFloat(rgb&255)/255,alpha: 1) }
func rounded(_ x: CGFloat,_ y: CGFloat,_ w: CGFloat,_ h: CGFloat,_ r: CGFloat,_ fill: UInt32,_ stroke: UInt32? = nil,_ line: CGFloat = 0) {
 let path=CGPath(roundedRect: CGRect(x:x,y:y,width:w,height:h),cornerWidth:r,cornerHeight:r,transform:nil)
 c.addPath(path);c.setFillColor(color(fill));c.fillPath()
 if let stroke=stroke {c.addPath(path);c.setStrokeColor(color(stroke));c.setLineWidth(line);c.strokePath()}
}
func line(_ points: [(CGFloat,CGFloat)],color rgb:UInt32,width:CGFloat,cap:CGLineCap = .round) {
 c.setStrokeColor(color(rgb));c.setLineCap(cap);c.setLineJoin(.round);c.setLineWidth(width)
 c.beginPath();c.move(to:CGPoint(x:points[0].0,y:points[0].1));for p in points.dropFirst(){c.addLine(to:CGPoint(x:p.0,y:p.1))};c.strokePath()
}
// Silver-white tile with overlapping classic PC and Mac window silhouettes.
// No platform trademarks; geometrically drawn title-bar controls.
rounded(72,72,880,880,202,0xE9EDF0)
c.translateBy(x:10,y:52)
rounded(221,242,465,346,12,0xC8CFD6,0x63788A,11.2)
rounded(232,253,443,66,4,0x2458A6)
let mark: UInt32 = 0xF6F8FB
line([(523,286),(547,286)],color:mark,width:3.8,cap:.butt)
c.setStrokeColor(color(mark));c.setLineWidth(3.8)
c.stroke(CGRect(x:575.9,y:275.9,width:20.2,height:20.2))
line([(626,274),(650,298)],color:mark,width:3.8,cap:.butt)
line([(650,274),(626,298)],color:mark,width:3.8,cap:.butt)
rounded(335,377,472,355,60,0xFAFCFD,0x3E5968,12)
line([(363,470),(780,470)],color:0xC5D1D8,width:11)
let dots: [UInt32] = [0xEF6868, 0xF4BD51, 0x56B989]
for (i,rgb) in dots.enumerated() {
 c.setFillColor(color(rgb)); c.fillEllipse(in:CGRect(x:390+CGFloat(i)*48,y:414,width:23,height:23))
}
let rep=NSBitmapImageRep(cgImage:c.makeImage()!)
try rep.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:CommandLine.arguments[1]))
