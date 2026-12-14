// Generate a transparent image for scan and interface tests.
func makeTestLogo(in folder:URL) throws -> URL {
    let destination=folder.appendingPathComponent("test-logo.png")
    let context=try require(CGContext(data:nil,width:512,height:512,bitsPerComponent:8,
        bytesPerRow:512*4,space:CGColorSpaceCreateDeviceRGB(),
        bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue),"Cannot create the test fixture.")
    context.clear(CGRect(x:0,y:0,width:512,height:512))
    context.setFillColor(try colorFromHex("#FFB32E").cgColor)
    context.fillEllipse(in:CGRect(x:54,y:54,width:404,height:404))
    context.move(to:CGPoint(x:80,y:320));context.addLine(to:CGPoint(x:70,y:480))
    context.addLine(to:CGPoint(x:210,y:405));context.closePath();context.fillPath()
    context.move(to:CGPoint(x:432,y:320));context.addLine(to:CGPoint(x:442,y:480))
    context.addLine(to:CGPoint(x:302,y:405));context.closePath();context.fillPath()
    context.setFillColor(try colorFromHex("#E77918").cgColor)
    context.fillEllipse(in:CGRect(x:92,y:90,width:328,height:238))
    context.setFillColor(try colorFromHex("#5E2618").cgColor)
    for x in [158,318] { context.fillEllipse(in:CGRect(x:x,y:284,width:36,height:40)) }
    context.move(to:CGPoint(x:230,y:246));context.addLine(to:CGPoint(x:282,y:246))
    context.addLine(to:CGPoint(x:256,y:219));context.closePath();context.fillPath()
    context.setStrokeColor(try colorFromHex("#5E2618").cgColor)
    context.setLineWidth(12);context.setLineCap(.round)
    context.move(to:CGPoint(x:256,y:225));context.addLine(to:CGPoint(x:256,y:200))
    context.addCurve(to:CGPoint(x:204,y:201),control1:CGPoint(x:230,y:179),control2:CGPoint(x:205,y:178))
    context.move(to:CGPoint(x:256,y:200))
    context.addCurve(to:CGPoint(x:308,y:201),control1:CGPoint(x:282,y:179),control2:CGPoint(x:307,y:178))
    context.strokePath()
    let image=try require(context.makeImage(),"Cannot finish the test fixture.")
    try encodePNG(image).write(to:destination)
    return destination
}
