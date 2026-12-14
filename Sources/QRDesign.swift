import Foundation
import AppKit
import CoreImage
import CoreGraphics
import ImageIO
import Vision
import UniformTypeIdentifiers
import CoreText

struct MakerError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

func require<T>(_ value: T?, _ message: String) throws -> T {
    guard let result = value else { throw MakerError(message: message) }
    return result
}

func validateURL(_ value: String) throws -> String {
    let text = value.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !text.isEmpty,
          text.rangeOfCharacter(from: .whitespacesAndNewlines.union(.controlCharacters)) == nil,
          let parts = URLComponents(string: text), let scheme = parts.scheme,
          scheme.range(of: "^[A-Za-z][A-Za-z0-9+.-]*$", options: .regularExpression) != nil,
          parts.url != nil else {
        throw MakerError(message: "Enter a complete URL, such as https://example.com. Use %20 for spaces.")
    }
    if ["http", "https", "ftp"].contains(scheme.lowercased()) && (parts.host ?? "").isEmpty {
        throw MakerError(message: "The URL needs a website address after \(scheme)://.")
    }
    // Preserve the entered URL exactly; URLComponents is used only for validation.
    return text
}

func canvas(width: Int, height: Int) throws -> CGContext {
    try require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
        bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue), "Cannot create the image.")
}

func canvas(_ size: Int) throws -> CGContext { try canvas(width: size, height: size) }

func decodes(_ image: CGImage, to expected: String) throws -> Bool {
    let request = VNDetectBarcodesRequest()
    request.symbologies = [.qr]
    try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
    let payloads = (request.results ?? []).compactMap { $0.payloadStringValue }
    if !payloads.isEmpty { return payloads == [expected] }
    // Vision sometimes misses dense circular symbols that Core Image can read.
    // Both readers must return the exact payload; neither accepts detection alone.
    let detector = try require(CIDetector(ofType: CIDetectorTypeQRCode,
        context: CIContext(options: [.useSoftwareRenderer: true]),
        options: [CIDetectorAccuracy: CIDetectorAccuracyHigh]), "QR scan checking is unavailable.")
    return detector.features(in: CIImage(cgImage: image))
        .compactMap { ($0 as? CIQRCodeFeature)?.messageString } == [expected]
}

func scaled(_ image: CGImage, to width: Int) throws -> CGImage {
    let height = max(1, Int((Double(image.height) * Double(width) / Double(image.width)).rounded()))
    let context = try canvas(width: width, height: height)
    context.interpolationQuality = .high
    context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
    return try require(context.makeImage(), "Cannot prepare the scan check.")
}

func loadPhoto(_ path: String) throws -> CGImage {
    let source = try require(CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
        "Cannot open that photo. Choose an image saved on your Mac.")
    // Apply camera orientation, and avoid loading unnecessarily large originals.
    return try require(CGImageSourceCreateThumbnailAtIndex(source, 0, [
        kCGImageSourceCreateThumbnailFromImageAlways: true,
        kCGImageSourceCreateThumbnailWithTransform: true,
        kCGImageSourceThumbnailMaxPixelSize: 1600
    ] as CFDictionary), "Cannot read that image. Try a PNG, JPEG, or HEIC photo.")
}

func containsTransparency(_ image: CGImage) throws -> Bool {
    let context = try require(CGContext(data: nil, width: image.width, height: image.height,
        bitsPerComponent: 8, bytesPerRow: image.width * 4, space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue),
        "Cannot read the logo’s transparency.")
    context.clear(CGRect(x: 0, y: 0, width: image.width, height: image.height))
    context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    let pixels = try require(context.data, "Cannot read the logo pixels.").assumingMemoryBound(to: UInt8.self)
    var hasTransparency = false
    var hasVisiblePixels = false
    for index in stride(from: 3, to: image.width * image.height * 4, by: 4) {
        hasTransparency = hasTransparency || pixels[index] < 255
        hasVisiblePixels = hasVisiblePixels || pixels[index] > 0
        if hasTransparency && hasVisiblePixels { return true }
    }
    guard hasVisiblePixels else { throw MakerError(message: "This image is entirely transparent. Choose a logo with visible content.") }
    return hasTransparency
}

// Crop transparent padding by alpha mass, ignoring isolated paint flecks.
func trimTransparentMargins(_ image: CGImage) throws -> CGImage {
    let c = CGContext(data:nil,width:image.width,height:image.height,bitsPerComponent:8,bytesPerRow:image.width*4,
        space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue)!
    c.draw(image,in:CGRect(x:0,y:0,width:image.width,height:image.height))
    let pixels=c.data!.assumingMemoryBound(to:UInt8.self)
    var columns=[Double](repeating:0,count:image.width),rows=[Double](repeating:0,count:image.height)
    for y in 0..<image.height { for x in 0..<image.width {
        let a=Double(pixels[(y*image.width+x)*4+3])/255
        columns[x] += a;rows[y] += a
    }}
    func bounds(_ mass:[Double]) -> (Int,Int) {
        let limit=mass.reduce(0,+)*0.002
        var sum=0.0,lo=0,hi=mass.count-1
        for i in mass.indices { sum += mass[i];if sum>limit { lo=i;break } }
        sum=0
        for i in mass.indices.reversed() { sum += mass[i];if sum>limit { hi=i;break } }
        let pad=max(1,Int(Double(hi-lo)*0.015))
        return (max(0,lo-pad),min(mass.count-1,hi+pad))
    }
    let (left,right)=bounds(columns),(top,bottom)=bounds(rows)
    return image.cropping(to:CGRect(x:left,y:top,width:right-left+1,height:bottom-top+1)) ?? image
}

enum ModuleShape: String {
    case squares, circles
}

struct SectionContent {
    var text: String = ""
    var textPercent: Double = 5
    var spacingPercent: Double = 3.5
    var fontName: String = "HelveticaNeue-Medium"
    var textColor: NSColor = .black
    var image: CGImage?
    var imageName: String = ""
    var imagePercent: Double = 35
    var imageFirst: Bool = false
}

enum ImageMode: String { case center, mosaic; case colorMosaic = "color-mosaic" }

enum QRFillStyle: String { case solid, gradient }
enum GradientDirection: String, CaseIterable {
    case right="left-right", left="right-left", up="bottom-top", down="top-bottom"
    case upRight="bottom-left-top-right", downLeft="top-right-bottom-left"
    case upLeft="bottom-right-top-left", downRight="top-left-bottom-right"
    var vector:(Double,Double) {
        switch self {
        case .right:return(1,0);case .left:return(-1,0);case .up:return(0,1);case .down:return(0,-1)
        case .upRight:return(1,1);case .downLeft:return(-1,-1);case .upLeft:return(-1,1);case .downRight:return(1,-1)
        }
    }
    var title:String {
        switch self {
        case .right:return "→  Left to right";case .left:return "←  Right to left"
        case .up:return "↑  Bottom to top";case .down:return "↓  Top to bottom"
        case .upRight:return "↗  Bottom left to top right";case .downLeft:return "↙  Top right to bottom left"
        case .upLeft:return "↖  Bottom right to top left";case .downRight:return "↘  Top left to bottom right"
        }
    }
    func position(x:Double,y:Double)->Double {
        let (dx,dy)=vector
        return max(0,min(1,0.5+((x-0.5)*dx+(y-0.5)*dy)/(abs(dx)+abs(dy))))
    }
}
struct GradientPalette {
    let name:String
    let hex:[String]
    var colors:[NSColor] { hex.map { try! colorFromHex($0) } }
    static let presets:[GradientPalette] = [
        .init(name:"Sunset",hex:["#AD1553","#DE4F16","#C08416"]),
        .init(name:"Ocean",hex:["#173A8A","#087E9C","#087F6D"]),
        .init(name:"Aurora",hex:["#007A5D","#3260B0","#7837AE"]),
        .init(name:"Berry",hex:["#5D237D","#B52E76","#BE3150"]),
        .init(name:"Forest",hex:["#174B3D","#377044","#738323"]),
        .init(name:"Ember",hex:["#731F32","#BB3921","#D06815"])
    ]
    func color(at position:Double)->NSColor {
        Self.interpolate(colors, at:position)
    }
    static func interpolate(_ stops:[NSColor],at position:Double)->NSColor {
        precondition(stops.count >= 2)
        let t=max(0,min(1,position))*Double(stops.count-1)
        let index=min(stops.count-2,Int(t)),fraction=CGFloat(t-Double(index))
        let a=stops[index].usingColorSpace(.sRGB)!,b=stops[index+1].usingColorSpace(.sRGB)!
        return NSColor(srgbRed:a.redComponent*(1-fraction)+b.redComponent*fraction,
            green:a.greenComponent*(1-fraction)+b.greenComponent*fraction,
            blue:a.blueComponent*(1-fraction)+b.blueComponent*fraction,alpha:1)
    }
}
func qrInkColor(_ options:DesignOptions,x:Double,y:Double,forMosaic:Bool=false)->NSColor {
    if options.fillStyle == .gradient {
        return readableColor(GradientPalette.interpolate(options.gradientColors,at:options.gradientDirection.position(x:x,y:y)),on:options.background,minimum:3)
    }
    return forMosaic ? readableColor(options.color,on:options.background) : options.color
}
final class GradientSwatch:NSView {
    var design=DesignOptions() { didSet { needsDisplay=true } }
    override func draw(_ dirtyRect:NSRect) {
        guard let c=NSGraphicsContext.current?.cgContext else { return }
        c.saveGState()
        c.addPath(CGPath(roundedRect:bounds,cornerWidth:7,cornerHeight:7,transform:nil));c.clip()
        // Sample the same color function as the QR, including contrast adjustment.
        for y in stride(from:0,to:Int(bounds.height),by:2) { for x in stride(from:0,to:Int(bounds.width),by:2) {
            c.setFillColor(qrInkColor(design,x:Double(x)/max(1,bounds.width-1),y:Double(y)/max(1,bounds.height-1)).cgColor)
            c.fill(CGRect(x:x,y:y,width:2,height:2))
        }}
        c.restoreGState()
    }
}

struct DesignOptions {
    var imageMode: ImageMode = .center
    var mosaicPercent: Double = 80
    var mosaicStrength: Double = 100
    var mosaicDetail: Double = 85
    var mosaicMinimumVersion: Int { mosaicDetail>90 ? 28 : (mosaicDetail>0 ? 20 : 12) }
    var logoPercent: Double = 22
    var color: NSColor = .black
    var fillStyle:QRFillStyle = .solid
    var gradientPreset:Int = 0
    var usesCustomGradient = false
    var customGradientColors:[NSColor]?
    var gradientColors:[NSColor] {
        if usesCustomGradient, let custom=customGradientColors { return custom }
        return GradientPalette.presets[max(0,min(GradientPalette.presets.count-1,gradientPreset))].colors
    }
    var gradientDirection:GradientDirection = .upRight
    var background: NSColor = .white
    var shape: ModuleShape = .squares
    var above = SectionContent()
    var below = SectionContent()
}

func colorFromHex(_ value: String) throws -> NSColor {
    let digits = value.hasPrefix("#") ? String(value.dropFirst()) : value
    guard digits.count == 6, let rgb = UInt32(digits, radix: 16) else {
        throw MakerError(message: "Use a six-digit color such as #173B57.")
    }
    return NSColor(srgbRed: CGFloat((rgb >> 16) & 255) / 255,
        green: CGFloat((rgb >> 8) & 255) / 255, blue: CGFloat(rgb & 255) / 255, alpha: 1)
}

func hexFromColor(_ color: NSColor) -> String {
    let rgb = color.usingColorSpace(.sRGB) ?? .black
    return String(format: "#%02X%02X%02X", Int((rgb.redComponent * 255).rounded()),
        Int((rgb.greenComponent * 255).rounded()), Int((rgb.blueComponent * 255).rounded()))
}

func luminance(_ color: NSColor) -> Double {
    let rgb = color.usingColorSpace(.sRGB) ?? .black
    func linear(_ component: CGFloat) -> Double {
        let c = Double(component)
        return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
    }
    return 0.2126 * linear(rgb.redComponent) + 0.7152 * linear(rgb.greenComponent) + 0.0722 * linear(rgb.blueComponent)
}

func contrastRatio(_ foreground: NSColor, _ background: NSColor) -> Double {
    let a = luminance(foreground), b = luminance(background)
    return (max(a, b) + 0.05) / (min(a, b) + 0.05)
}

func contrastWarnings(_ options: DesignOptions) -> [String] {
    var low: [String] = []
    func check(_ label: String, _ color: NSColor) {
        let ratio = contrastRatio(color, options.background)
        if ratio < 1.5 { low.append(String(format: "%@ %.1f:1", label, ratio)) }
    }
    if options.fillStyle == .gradient {
        for step in 0...10 {
            check("Gradient",qrInkColor(options,x:Double(step)/10,y:Double(step)/10))
        }
    } else { check("QR", options.color) }
    if !options.above.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { check("Above text", options.above.textColor) }
    if !options.below.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { check("Below text", options.below.textColor) }
    var warnings: [String] = []
    if !low.isEmpty { warnings.append("Low contrast: " + low.joined(separator: "; ") + ". Aim for at least 1.5:1. Scan checks still run on save.") }
    else if luminance(qrInkColor(options,x:0.5,y:0.5)) >= luminance(options.background) {
        warnings.append("QR dots are lighter than the background. Dark dots on a light background work with more scanners.")
    }
    return warnings
}

func shapeMosaicRect(cell: CGRect, coverage: Double, centroidX: Double, centroidY: Double, strength: Double) -> CGRect {
    let amount=CGFloat(max(0,min(1,strength)))
    let diameter=1-amount*0.32*CGFloat(1-max(0,min(1,coverage)))
    let margin=(1-diameter)/2
    let dx=max(-margin,min(margin,CGFloat(centroidX-0.5)*0.36*amount))
    let dy=max(-margin,min(margin,CGFloat(centroidY-0.5)*0.36*amount))
    return CGRect(x:cell.midX+dx*cell.width-cell.width*diameter/2,
        y:cell.midY+dy*cell.height-cell.height*diameter/2,
        width:cell.width*diameter,height:cell.height*diameter)
}

func readableColor(_ color: NSColor, on background: NSColor, minimum: Double = 4.5) -> NSColor {
    let rgb = color.usingColorSpace(.sRGB) ?? .black
    if contrastRatio(rgb, background) >= minimum { return rgb }
    let end: CGFloat = luminance(background) > 0.179 ? 0 : 1
    func blend(_ amount: CGFloat) -> NSColor {
        NSColor(srgbRed: rgb.redComponent*(1-amount)+end*amount,
            green: rgb.greenComponent*(1-amount)+end*amount,
            blue: rgb.blueComponent*(1-amount)+end*amount, alpha: 1)
    }
    var low: CGFloat = 0, high: CGFloat = 1
    for _ in 0..<14 { let mid = (low+high)/2; if contrastRatio(blend(mid), background) >= minimum { high=mid } else { low=mid } }
    return blend(high)
}

func encodePNG(_ image: CGImage) throws -> Data {
    let data = NSMutableData()
    let destination = try require(CGImageDestinationCreateWithData(data,
        UTType.png.identifier as CFString, 1, nil), "Cannot prepare the PNG.")
    CGImageDestinationAddImage(destination, image,
        [kCGImagePropertyDPIWidth: 300, kCGImagePropertyDPIHeight: 300] as CFDictionary)
    guard CGImageDestinationFinalize(destination) else { throw MakerError(message: "Cannot encode the PNG.") }
    return data as Data
}

final class AlphaCoverage {
    let width: Int
    let height: Int
    let sums: [Int32]

    init(image: CGImage) throws {
        width = image.width
        height = image.height
        let bitmap = try require(CGContext(data: nil, width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue),
            "Cannot read the logo outline.")
        bitmap.clear(CGRect(x: 0, y: 0, width: width, height: height))
        bitmap.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        let pixels = bitmap.data!.assumingMemoryBound(to: UInt8.self)
        let stride = width + 1
        var integral = [Int32](repeating: 0, count: stride * (height + 1))
        for y in 0..<height {
            var rowTotal: Int32 = 0
            for x in 0..<width {
                if pixels[(y * width + x) * 4 + 3] > 0 { rowTotal += 1 }
                integral[(y + 1) * stride + x + 1] = integral[y * stride + x + 1] + rowTotal
            }
        }
        sums = integral
    }

    func intersects(_ rect: CGRect, imageRect: CGRect) -> Bool {
        let sx = CGFloat(width) / imageRect.width
        let sy = CGFloat(height) / imageRect.height
        // Source rows run from the top. Include interpolation neighbors at the silhouette edge.
        let x0 = max(0, Int(floor((rect.minX - imageRect.minX) * sx)) - 2)
        let x1 = min(width, Int(ceil((rect.maxX - imageRect.minX) * sx)) + 2)
        let y0 = max(0, Int(floor((imageRect.maxY - rect.maxY) * sy)) - 2)
        let y1 = min(height, Int(ceil((imageRect.maxY - rect.minY) * sy)) + 2)
        if x0 >= x1 || y0 >= y1 { return false }
        let stride = width + 1
        return sums[y1 * stride + x1] - sums[y0 * stride + x1]
            - sums[y1 * stride + x0] + sums[y0 * stride + x0] > 0
    }
}

final class QRRenderer {
    let url: String
    let photo: CGImage
    let hasPhoto: Bool
    let transparentLogo: Bool
    let alphaCoverage: AlphaCoverage?
    let raw: CGImage
    let darkModules: [Bool]
    let finderModules: [Bool]
    let structuralModules: [Bool]
    let dataModules: Int
    let moduleSize: Int
    let size: Int
    let previewSize: Int

    lazy var croppedMosaicPhoto: CGImage = (try? trimTransparentMargins(photo)) ?? photo
    let minimumVersion: Int
    let wordByCell: [Int]
    let blockByWord: [Int]
    let eccPerBlock: Int
    let blockCount: Int

    init(url: String, photoPath: String? = nil, minimumVersion: Int = 1, mask: Int = -1) throws {
        self.url = url
        hasPhoto = photoPath != nil
        if let path = photoPath { photo = try loadPhoto(path) }
        else { photo = try canvas(1).makeImage()! }
        transparentLogo = hasPhoto ? try containsTransparency(photo) : false
        alphaCoverage = transparentLogo ? try AlphaCoverage(image: photo) : nil
        var modules = [UInt8](repeating:0,count:177*177)
        var functions = modules
        var words = [Int32](repeating:-1,count:177*177)
        var blocks = [Int32](repeating:-1,count:3706)
        var ecc: Int32 = 0, count: Int32 = 0
        let bytes = Array(url.utf8)
        let n = Int(qrdesign_encode(bytes,bytes.count,Int32(minimumVersion),Int32(mask),
            &modules,&functions,&words,&blocks,&ecc,&count))
        guard n > 0 else { throw MakerError(message:"This URL is too long to fit. Try a shorter URL.") }
        self.minimumVersion = minimumVersion
        dataModules = n
        eccPerBlock = Int(ecc); blockCount = Int(count)
        blockByWord = blocks.map(Int.init)
        let side = n+2
        var dark = [Bool](repeating:false,count:side*side)
        var structure = [Bool](repeating:true,count:side*side)
        var finder = [Bool](repeating:false,count:side*side)
        var mappedWords = [Int](repeating:-1,count:side*side)
        let bitmap = try canvas(side)
        bitmap.setFillColor(NSColor.white.cgColor);bitmap.fill(CGRect(x:0,y:0,width:side,height:side))
        bitmap.setFillColor(NSColor.black.cgColor)
        for y in 0..<n { for x in 0..<n {
            let i=(y+1)*side+x+1
            dark[i]=modules[y*n+x] != 0
            structure[i]=functions[y*n+x] != 0
            finder[i]=(x<7 && y<7) || (x>=n-7 && y<7) || (x<7 && y>=n-7)
            mappedWords[i]=Int(words[y*n+x])
            if dark[i] { bitmap.fill(CGRect(x:x+1,y:n-y,width:1,height:1)) }
        }}
        darkModules=dark;structuralModules=structure;finderModules=finder;wordByCell=mappedWords
        raw=try require(bitmap.makeImage(),"Cannot render the QR pattern.")
        moduleSize = max(12, min(40, 2400 / (side + 6)))
        size = (side + 6) * moduleSize
        previewSize = min(size, max(650, (side + 6) * 8))
    }

    func logoRect(percent: Double) -> CGRect {
        let area = CGFloat(dataModules * moduleSize) * percent / 100
        let factor = min(area / CGFloat(photo.width), area / CGFloat(photo.height))
        let width = CGFloat(photo.width) * factor
        let height = CGFloat(photo.height) * factor
        return CGRect(x: (CGFloat(size) - width) / 2, y: (CGFloat(size) - height) / 2, width: width, height: height)
    }

    func removesModule(_ moduleRect: CGRect, logoRect: CGRect) -> Bool {
        let padding = CGFloat(moduleSize) / 2
        let overlap = moduleRect.insetBy(dx: -padding, dy: -padding).intersection(logoRect)
        if overlap.isNull || overlap.isEmpty { return false }
        return alphaCoverage?.intersects(overlap, imageRect: logoRect) ?? true
    }

    func mosaicColors(_ options: DesignOptions) throws -> [NSColor] {
        guard (10...100).contains(options.mosaicPercent) else { throw MakerError(message: "Choose mosaic coverage from 10% to 100%.") }
        let n = raw.width
        let c = CGContext(data: nil, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue)!
        c.clear(CGRect(x:0,y:0,width:n,height:n))
        let box = CGFloat(dataModules) * options.mosaicPercent / 100
        let scale = box / CGFloat(max(photo.width, photo.height))
        let w = CGFloat(photo.width) * scale, h = CGFloat(photo.height) * scale
        c.interpolationQuality = .high
        c.draw(photo, in: CGRect(x: (CGFloat(n)-w)/2, y: (CGFloat(n)-h)/2, width: w, height: h))
        let pixels = c.data!.assumingMemoryBound(to: UInt8.self)
        return (0..<(n*n)).map { i in
            let alpha=CGFloat(pixels[i*4+3])/255
            let ink=qrInkColor(options,x:Double(i%n)/Double(n-1),y:Double(n-1-i/n)/Double(n-1),forMosaic:true).usingColorSpace(.sRGB)!
            if alpha<0.01 { return ink }
            let sample=NSColor(srgbRed:CGFloat(pixels[i*4])/255+ink.redComponent*(1-alpha),
                green:CGFloat(pixels[i*4+1])/255+ink.greenComponent*(1-alpha),
                blue:CGFloat(pixels[i*4+2])/255+ink.blueComponent*(1-alpha),alpha:1)
            return readableColor(sample,on:options.background,minimum:2.2)
        }
    }

    struct MosaicArtwork {
        let rectangles: [CGRect]
        let modules: [Bool]
        let colors: [NSColor]
        let changedWordsPerBlock: [Int]
        let changedCells: Int
    }

    func mosaicArtwork(_ options: DesignOptions) throws -> MosaicArtwork {
        guard options.mosaicStrength.isFinite, (0...100).contains(options.mosaicStrength),
              options.mosaicPercent.isFinite, (10...100).contains(options.mosaicPercent),
              options.mosaicDetail.isFinite, (0...100).contains(options.mosaicDetail) else {
            throw MakerError(message: "Use shape strength and logo detail from 0–100%, and coverage from 10–100%.")
        }
        let samples=8, n=raw.width, side=n*samples
        let c = CGContext(data:nil,width:side,height:side,bitsPerComponent:8,bytesPerRow:side*4,
            space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue)!
        c.clear(CGRect(x:0,y:0,width:side,height:side))
        let artwork=croppedMosaicPhoto
        let box=CGFloat(dataModules*samples)*options.mosaicPercent/100
        let scale=box/CGFloat(max(artwork.width,artwork.height))
        let w=CGFloat(artwork.width)*scale,h=CGFloat(artwork.height)*scale
        let imageRect=CGRect(x:(CGFloat(side)-w)/2,y:(CGFloat(side)-h)/2,width:w,height:h)
        c.interpolationQuality = .high;c.draw(artwork,in:imageRect)
        let pixels=c.data!.assumingMemoryBound(to:UInt8.self)
        let bg=options.background.usingColorSpace(.sRGB) ?? .white
        let ink=readableColor(options.color,on:options.background)
        let strength=options.mosaicStrength/100
        let geometryStrength=strength*min(1,pow(57.0/Double(dataModules),4))
        var rectangles=[CGRect](), colors=[NSColor](), desired=darkModules
        var scores=[Double](repeating:0,count:blockByWord.count)
        var eligible=[Bool](repeating:false,count:n*n)
        var originalColors=[NSColor](repeating:ink,count:n*n)
        var alphaCoverage=[Double](repeating:0,count:n*n)
        var coverageMap=[Double](repeating:0,count:n*n)
        for y in 0..<n { for x in 0..<n {
            let index=y*n+x
            let cellInk=qrInkColor(options,x:Double(x)/Double(n-1),y:Double(n-1-y)/Double(n-1),forMosaic:true)
            let cell=CGRect(x:(x+3)*moduleSize,y:(n-1-y+3)*moduleSize,width:moduleSize,height:moduleSize)
            var total=0.0,weightedX=0.0,weightedY=0.0,alphaSum=0.0,rSum=0.0,gSum=0.0,bSum=0.0
            for j in 0..<samples { for i in 0..<samples {
                let offset=((y*samples+j)*side+x*samples+i)*4
                let alpha=Double(pixels[offset+3])/255
                if alpha == 0 { continue }
                let r=Double(pixels[offset])/255/alpha,g=Double(pixels[offset+1])/255/alpha,b=Double(pixels[offset+2])/255/alpha
                let distance=max(abs(r-Double(bg.redComponent)),max(abs(g-Double(bg.greenComponent)),abs(b-Double(bg.blueComponent))))
                let weight=alpha*min(1,distance/0.65)
                total += weight;weightedX += weight*(Double(i)+0.5)/Double(samples);weightedY += weight*(Double(j)+0.5)/Double(samples)
                alphaSum += alpha;rSum += r*alpha;gSum += g*alpha;bSum += b*alpha
            }}
            let coverage=total/Double(samples*samples)
            coverageMap[index]=coverage
            alphaCoverage[index]=alphaSum/Double(samples*samples)
            if alphaSum>0 { originalColors[index]=NSColor(srgbRed:rSum/alphaSum,green:gSum/alphaSum,blue:bSum/alphaSum,alpha:1) }
            let inside=imageRect.contains(CGPoint(x:(Double(x)+0.5)*Double(samples),y:(Double(n-1-y)+0.5)*Double(samples)))
            if inside && !structuralModules[index] && wordByCell[index]>=0 {
                eligible[index]=true
                desired[index]=coverage>=0.38
                if desired[index] != darkModules[index] {
                    scores[wordByCell[index]] += desired[index] ? 2+coverage : 0.4*(1-coverage)
                }
            }
            let sampleColor = alphaSum>Double(samples*samples)*0.1
                ? readableColor(NSColor(srgbRed:rSum/alphaSum,green:gSum/alphaSum,blue:bSum/alphaSum,alpha:1),on:options.background,minimum:2.2) : cellInk
            if structuralModules[index] { rectangles.append(cell); colors.append(finderModules[index] ? cellInk : sampleColor);continue }
            // Full-sized foreground dots meet their neighbors, forming the artwork.
            // Smaller background dots retain the QR texture around it.
            let diameter=1-geometryStrength*(coverage>=0.38 ? 0.02 : 0.10)
            let margin=(1-diameter)/2
            let cx=total>0 ? weightedX/total : 0.5,cy=total>0 ? 1-weightedY/total : 0.5
            let dx=max(-margin,min(margin,(cx-0.5)*0.25*geometryStrength))
            let dy=max(-margin,min(margin,(cy-0.5)*0.25*geometryStrength))
            rectangles.append(CGRect(x:cell.midX+dx*cell.width-cell.width*diameter/2,y:cell.midY+dy*cell.height-cell.height*diameter/2,width:cell.width*diameter,height:cell.height*diameter))
            colors.append(sampleColor)
        }}
        // Local contrast is measured before scan-safe color adjustment, which
        // otherwise maps bright neighboring colors to almost the same luminance.
        // Small dark strokes receive priority over broad flat fills.
        let detail=options.mosaicDetail/100
        let tone=originalColors.map { color -> Double in
            let c=color.usingColorSpace(.sRGB)!
            return 0.2126*Double(c.redComponent)+0.7152*Double(c.greenComponent)+0.0722*Double(c.blueComponent)
        }
        let radius=max(2,Int(Double(dataModules)*options.mosaicPercent/100*0.035))
        var detailPriority=[Double](repeating:0,count:n*n)
        if detail>0 {
            for y in 0..<n { for x in 0..<n {
                let index=y*n+x
                guard alphaCoverage[index]>0.2 && !finderModules[index] else { continue }
                var weighted=0.0,weights=0.0
                for j in max(0,y-radius)...min(n-1,y+radius) {
                    for i in max(0,x-radius)...min(n-1,x+radius) where alphaCoverage[j*n+i]>0.2 {
                        let distance=Double((x-i)*(x-i)+(y-j)*(y-j))
                        let weight=exp(-distance/Double(radius*radius))*alphaCoverage[j*n+i]
                        weighted += tone[j*n+i]*weight;weights += weight
                    }
                }
                guard weights>0 else { continue }
                let delta=weighted/weights-tone[index]
                let darkFeature=min(1,max(0,delta/0.06))
                let lightFeature=min(1,max(0,-delta/0.10))
                let amount=darkFeature*detail*0.45
                let base=colors[index].usingColorSpace(.sRGB)!
                let end:CGFloat=luminance(options.background)>0.179 ? 0 : 1
                colors[index]=NSColor(srgbRed:base.redComponent*(1-amount)+end*amount,
                    green:base.greenComponent*(1-amount)+end*amount,
                    blue:base.blueComponent*(1-amount)+end*amount,alpha:1)
                if eligible[index] {
                    if darkFeature>0.2 { desired[index]=true }
                    else if lightFeature*detail>0.65 && coverageMap[index]>0.38 { desired[index]=false }
                    detailPriority[index]=max(darkFeature,lightFeature)*detail
                }
            }}
        }
        scores=Array(repeating:0,count:blockByWord.count)
        for i in eligible.indices where eligible[i] && desired[i] != darkModules[i] {
            scores[wordByCell[i]] += (desired[i] ? 2+coverageMap[i] : 0.4*(1-coverageMap[i])) + 9*detailPriority[i]
        }
        // Reed–Solomon corrects floor(ecc/2) erroneous bytes PER BLOCK.
        // Spend at most 65% of that allowance; retain the rest for scanning noise.
        let budget=Int(floor(Double(eccPerBlock/2)*0.65*strength))
        var used=[Int](repeating:0,count:blockCount), selected=Set<Int>()
        let ranked=scores.indices.filter { scores[$0]>0 }.sorted {
            scores[$0] == scores[$1] ? $0 < $1 : scores[$0] > scores[$1]
        }
        for word in ranked {
            let block=blockByWord[word]
            if block>=0 && used[block]<budget { selected.insert(word);used[block] += 1 }
        }
        var result=darkModules,changed=0
        for i in result.indices where eligible[i] && selected.contains(wordByCell[i]) {
            if result[i] != desired[i] { result[i]=desired[i];changed += 1 }
        }
        return MosaicArtwork(rectangles:rectangles,modules:result,colors:colors,changedWordsPerBlock:used,changedCells:changed)
    }

    func mosaicGeometry(_ options: DesignOptions) throws -> [CGRect] {
        try mosaicArtwork(options).rectangles
    }

    func renderQR(_ options: DesignOptions) throws -> CGImage {
        guard options.logoPercent.isFinite, (5...50).contains(options.logoPercent) else {
            throw MakerError(message: "Choose a logo size from 5% to 50%.")
        }
        let photoRect = logoRect(percent: options.logoPercent)
        let color = try require(options.color.usingColorSpace(.sRGB), "Choose an RGB color.").withAlphaComponent(1)
        let context = try canvas(size)
        context.setFillColor((options.background.usingColorSpace(.sRGB) ?? .white).withAlphaComponent(1).cgColor)
        context.fill(CGRect(x: 0, y: 0, width: size, height: size))
        context.setFillColor(color.cgColor)
        context.setShouldAntialias(options.shape == .circles)
        let artwork = options.imageMode == .mosaic && hasPhoto ? try mosaicArtwork(options) : nil
        let mosaic = try artwork?.colors ?? (options.imageMode == .colorMosaic && hasPhoto ? mosaicColors(options) : nil)
        let geometry = artwork?.rectangles
        let drawnModules = artwork?.modules ?? darkModules
        for y in 0..<raw.height {
            for x in 0..<raw.width where drawnModules[y * raw.width + x] {
                let cell = CGRect(x: (x + 3) * moduleSize, y: (raw.height - 1 - y + 3) * moduleSize,
                    width: moduleSize, height: moduleSize)
                let rect = geometry?[y * raw.width + x] ?? cell
                // Omit the entire QR shape when it touches the visible logo or its padding.
                if hasPhoto && options.imageMode == .center && removesModule(cell, logoRect: photoRect) { continue }
                let baseInk=qrInkColor(options,x:Double(x)/Double(raw.width-1),y:Double(raw.height-1-y)/Double(raw.height-1),forMosaic:mosaic != nil)
                let moduleColor = (mosaic != nil && !finderModules[y*raw.width+x]) ? mosaic![y*raw.width+x] : baseInk
                context.setFillColor(moduleColor.cgColor)
                // Keep the corner detection patterns square in the circle style.
                if options.shape == .circles && !finderModules[y * raw.width + x] {
                    context.fillEllipse(in: rect)
                } else {
                    context.fill(rect)
                }
            }
        }
        context.setShouldAntialias(true)
        context.interpolationQuality = .high
        if hasPhoto && options.imageMode == .center { context.draw(photo, in: photoRect) }
        return try require(context.makeImage(), "Cannot finish the QR image.")
    }

    func render(_ options: DesignOptions) throws -> CGImage {
        try composeLayout(qr: renderQR(options), options: options)
    }

    func verifiedPNG(_ options: DesignOptions) throws -> Data {
        let qr = try renderQR(options)
        guard try decodes(qr, to: url) && decodes(scaled(qr, to: previewSize), to: url) else {
            let advice = options.imageMode == .mosaic
                ? "Lower Shape strength, reduce Mosaic coverage, or switch to Color mosaic."
                : "Try a smaller center logo, a lighter background with dark dots, or square dots."
            throw MakerError(message: "The QR code did not pass its scan check. \(advice) Your settings have been kept. No PNG was saved.")
        }
        let data = try encodePNG(composeLayout(qr: qr, options: options))
        let source = try require(CGImageSourceCreateWithData(data as CFData, nil), "Cannot verify the PNG.")
        let image = try require(CGImageSourceCreateImageAtIndex(source, 0, nil), "Cannot verify the PNG.")
        guard try decodes(image, to: url) && decodes(scaled(image, to: previewSize), to: url) else {
            throw MakerError(message: "The full layout did not pass its scan check. Try shorter text or smaller images above and below, and avoid adding another QR code as an image. Your settings have been kept. No PNG was saved.")
        }
        return data
    }

    func save(_ options: DesignOptions, to directory: URL) throws -> URL {
        for warning in contrastWarnings(options) { print("Warning: \(warning)") }
        let data = try verifiedPNG(options)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd_HH-mm-ss-SSS"
        let name = "QR-\(formatter.string(from: Date()))-\(UUID().uuidString.prefix(6)).png"
        let output = directory.appendingPathComponent(name)
        try data.write(to: output, options: .withoutOverwriting)
        print("Verified the QR code and complete layout at full and reduced sizes; maximum error correction (H).")
        print("Exact URL: \(url)")
        print("Logo size: \(options.logoPercent)% of QR pattern width; color: \(hexFromColor(options.color)); shape: \(options.shape.rawValue).")
        print("Saved: \(output.path)")
        return output
    }
}
func alert(_ title: String, _ text: String) {
    let message = NSAlert()
    message.messageText = title
    message.informativeText = text
    message.addButton(withTitle: "OK")
    message.runModal()
}

func configureMenus() {
    // Supply standard text-editing shortcuts, including Command-V for pasted URLs.
    let menu = NSMenu()
    let applicationItem = NSMenuItem()
    let applicationMenu = NSMenu()
    applicationMenu.addItem(withTitle: "About QRDesign", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
    applicationMenu.addItem(.separator())
    applicationMenu.addItem(withTitle: "Hide QRDesign", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
    applicationMenu.addItem(.separator())
    applicationMenu.addItem(withTitle: "Quit QRDesign", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
    applicationItem.submenu = applicationMenu
    menu.addItem(applicationItem)
    let editItem = NSMenuItem()
    let editMenu = NSMenu(title: "Edit")
    editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
    editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
    editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
    editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
    editItem.submenu = editMenu
    menu.addItem(editItem)
    let windowItem = NSMenuItem()
    let windowMenu = NSMenu(title: "Window")
    windowMenu.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
    windowMenu.addItem(withTitle: "Bring All to Front", action: #selector(NSApplication.arrangeInFront(_:)), keyEquivalent: "")
    windowItem.submenu = windowMenu
    menu.addItem(windowItem)
    NSApplication.shared.windowsMenu = windowMenu
    NSApplication.shared.mainMenu = menu
}

func promptURL() -> String? {
    var previous = ""
    while true {
        let prompt = NSAlert()
        prompt.messageText = "Create a QR code"
        prompt.informativeText = "Enter the full URL to open when scanned. Next, you’ll choose your logo photo."
        prompt.addButton(withTitle: "Choose Photo…")
        prompt.addButton(withTitle: "Cancel")
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 440, height: 26))
        field.stringValue = previous
        field.placeholderString = "https://example.com"
        prompt.accessoryView = field
        prompt.window.initialFirstResponder = field
        guard prompt.runModal() == .alertFirstButtonReturn else { return nil }
        previous = field.stringValue
        do { return try validateURL(previous) }
        catch { alert("Check the URL", error.localizedDescription) }
    }
}

struct LayoutElement {
    let width: CGFloat
    let height: CGFloat
    let image: CGImage?
    let text: NSAttributedString?
}

struct SectionLayout {
    let elements: [LayoutElement]
    let padding: CGFloat
    let qrGap: CGFloat
    let gap: CGFloat
    var height: CGFloat {
        elements.isEmpty ? 0 : ceil(padding + qrGap + elements.reduce(0) { $0 + $1.height } + gap * CGFloat(elements.count - 1))
    }
}

func layoutSection(_ content: SectionContent, width: CGFloat, name: String) throws -> SectionLayout {
    guard content.spacingPercent.isFinite, (0...20).contains(content.spacingPercent) else {
        throw MakerError(message: "Choose spacing from 0% to 20% in the \(name) section.")
    }
    guard content.textPercent.isFinite, (2...9).contains(content.textPercent),
          content.imagePercent.isFinite, (10...65).contains(content.imagePercent) else {
        throw MakerError(message: "Use a text size from 2% to 9% and an image size from 10% to 65% in the \(name) section.")
    }
    var textElement: LayoutElement?
    var imageElement: LayoutElement?
    let text = content.text.trimmingCharacters(in: .whitespacesAndNewlines)
    if !text.isEmpty {
        guard text.utf16.count <= 500 else { throw MakerError(message: "The \(name) section supports up to 500 characters. Shorten the text to fit the layout.") }
        let fontSize = width * content.textPercent / 100
        let selectedFont = try require(NSFont(name: content.fontName, size: fontSize), "The font for the \(name) section is unavailable. Choose another installed font.")
        let font = CTFontCreateWithName(selectedFont.fontName as CFString, fontSize, nil)
        let textColor = try require(content.textColor.usingColorSpace(.sRGB), "Choose an RGB text color.").withAlphaComponent(1)
        var alignment = CTTextAlignment.center
        let paragraph = withUnsafePointer(to: &alignment) { pointer -> CTParagraphStyle in
            var setting = CTParagraphStyleSetting(spec: .alignment, valueSize: MemoryLayout<CTTextAlignment>.size, value: pointer)
            return CTParagraphStyleCreate(&setting, 1)
        }
        let attributed = NSAttributedString(string: text, attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): textColor.cgColor,
            NSAttributedString.Key(kCTParagraphStyleAttributeName as String): paragraph
        ])
        let framesetter = CTFramesetterCreateWithAttributedString(attributed)
        let textWidth = width * 0.84
        let measured = CTFramesetterSuggestFrameSizeWithConstraints(framesetter,
            CFRange(location: 0, length: attributed.length), nil,
            CGSize(width: textWidth, height: .greatestFiniteMagnitude), nil)
        let height = ceil(measured.height + fontSize * 0.20 + 2)
        guard height <= width * 0.55 else {
            throw MakerError(message: "The \(name) text is too tall at this size. Shorten it, remove some line breaks, or reduce its text size.")
        }
        textElement = LayoutElement(width: textWidth, height: height, image: nil, text: attributed)
    }
    if let image = content.image {
        let longestSide = width * content.imagePercent / 100
        let scale = longestSide / CGFloat(max(image.width, image.height))
        imageElement = LayoutElement(width: CGFloat(image.width) * scale, height: CGFloat(image.height) * scale,
            image: image, text: nil)
    }
    let ordered = content.imageFirst ? [imageElement, textElement] : [textElement, imageElement]
    return SectionLayout(elements: ordered.compactMap { $0 }, padding: ceil(width * 0.035), qrGap: ceil(width * content.spacingPercent / 100), gap: ceil(width * 0.022))
}

func drawSection(_ layout: SectionLayout, in context: CGContext, originY: CGFloat, canvasWidth: CGFloat, above: Bool) throws {
    var top = originY + layout.height - (above ? layout.padding : layout.qrGap)
    for element in layout.elements {
        top -= element.height
        let rect = CGRect(x: (canvasWidth - element.width) / 2, y: top, width: element.width, height: element.height)
        if let image = element.image {
            context.interpolationQuality = .high
            context.draw(image, in: rect)
        } else if let text = element.text {
            let framesetter = CTFramesetterCreateWithAttributedString(text)
            let path = CGPath(rect: rect, transform: nil)
            let frame = CTFramesetterCreateFrame(framesetter, CFRange(location: 0, length: text.length), path, nil)
            guard CTFrameGetVisibleStringRange(frame).length == text.length else {
                throw MakerError(message: "Some text does not fit. Reduce its text size or shorten it.")
            }
            context.saveGState()
            context.textMatrix = .identity
            CTFrameDraw(frame, context)
            context.restoreGState()
        }
        top -= layout.gap
    }
}

func composeLayout(qr: CGImage, options: DesignOptions) throws -> CGImage {
    let width = CGFloat(qr.width)
    let above = try layoutSection(options.above, width: width, name: "above")
    let below = try layoutSection(options.below, width: width, name: "below")
    if above.height == 0 && below.height == 0 { return qr }
    let totalHeight = qr.height + Int(above.height + below.height)
    let context = try canvas(width: qr.width, height: totalHeight)
    context.setFillColor((options.background.usingColorSpace(.sRGB) ?? .white).withAlphaComponent(1).cgColor)
    context.fill(CGRect(x: 0, y: 0, width: qr.width, height: totalHeight))
    // The complete QR image, including its four-module quiet zone, stays untouched.
    context.interpolationQuality = .none
    context.draw(qr, in: CGRect(x: 0, y: below.height, width: CGFloat(qr.width), height: CGFloat(qr.height)))
    try drawSection(above, in: context, originY: below.height + CGFloat(qr.height), canvasWidth: width, above: true)
    try drawSection(below, in: context, originY: 0, canvasWidth: width, above: false)
    return try require(context.makeImage(), "Cannot finish the layout.")
}

final class SectionEditor: NSObject, NSTextViewDelegate {
    let view = NSView(frame: NSRect(x: 0, y: 0, width: 280, height: 420))
    let textView = NSTextView(frame: NSRect(x: 0, y: 0, width: 252, height: 64))
    let textSlider = NSSlider(value: 5, minValue: 2, maxValue: 9, target: nil, action: nil)
    let fontMenu = NSPopUpButton(frame: NSRect(x: 12, y: 260, width: 194, height: 30))
    let textColorWell = NSColorWell(frame: NSRect(x: 214, y: 260, width: 54, height: 30))
    static let fontChoices: [(name: String, title: String)] = {
        NSFontManager.shared.availableFonts.filter { !$0.hasPrefix(".") }.compactMap { name in
            NSFont(name: name, size: 13).map { (name: name, title: $0.displayName ?? name) }
        }.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }()
    let spacingSlider = NSSlider(value: 3.5, minValue: 0, maxValue: 20, target: nil, action: nil)
    let spacingLabel = NSTextField(labelWithString: "3.5%")
    let textSizeLabel = NSTextField(labelWithString: "5%")
    let imageSlider = NSSlider(value: 35, minValue: 10, maxValue: 65, target: nil, action: nil)
    let imageSizeLabel = NSTextField(labelWithString: "35%")
    let imageLabel = NSTextField(labelWithString: "No image selected")
    let removeButton = NSButton(title: "Remove", target: nil, action: nil)
    let orderMenu = NSPopUpButton(frame: NSRect(x: 12, y: 25, width: 256, height: 32))
    var content = SectionContent()
    let sectionName: String
    var onChange: ((SectionContent) -> Void)?

    init(name: String) {
        sectionName = name
        super.init()
        addLabel("Text (optional)", y: 388, bold: true)
        let scroll = NSScrollView(frame: NSRect(x: 12, y: 320, width: 256, height: 64))
        scroll.borderType = .bezelBorder
        scroll.hasVerticalScroller = true
        textView.isRichText = false
        textView.font = NSFont.systemFont(ofSize: 13)
        textView.textColor = .textColor
        textView.backgroundColor = .textBackgroundColor
        textView.textContainerInset = NSSize(width: 6, height: 6)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.containerSize = NSSize(width: 252, height: CGFloat.greatestFiniteMagnitude)
        textView.delegate = self
        textView.setAccessibilityLabel("\(name) text")
        scroll.documentView = textView
        view.addSubview(scroll)
        addLabel("Font", y: 294)
        let colorTitle = NSTextField(labelWithString: "Color")
        colorTitle.frame = NSRect(x: 214, y: 294, width: 54, height: 22)
        colorTitle.font = NSFont.systemFont(ofSize: 13)
        view.addSubview(colorTitle)
        for choice in Self.fontChoices {
            fontMenu.addItem(withTitle: choice.title)
            fontMenu.lastItem?.representedObject = choice.name
        }
        if let index = fontMenu.itemArray.firstIndex(where: { ($0.representedObject as? String) == content.fontName }) {
            fontMenu.selectItem(at: index)
        }
        fontMenu.target = self
        fontMenu.action = #selector(fontChanged)
        fontMenu.setAccessibilityLabel("\(name) font")
        view.addSubview(fontMenu)
        textColorWell.color = content.textColor
        textColorWell.target = self
        textColorWell.action = #selector(textColorChanged)
        textColorWell.setAccessibilityLabel("\(name) text color")
        view.addSubview(textColorWell)
        addLabel("Text size", y: 234)
        textSlider.frame = NSRect(x: 12, y: 208, width: 200, height: 24)
        textSlider.target = self
        textSlider.action = #selector(textSizeChanged)
        textSlider.isContinuous = true
        textSlider.setAccessibilityLabel("\(name) text size")
        view.addSubview(textSlider)
        textSizeLabel.frame = NSRect(x: 217, y: 209, width: 50, height: 22)
        textSizeLabel.alignment = .right
        view.addSubview(textSizeLabel)
        addLabel("Image (optional)", y: 177, bold: true)
        let choose = NSButton(title: "Choose Image…", target: self, action: #selector(chooseImage))
        choose.frame = NSRect(x: 12, y: 143, width: 160, height: 30)
        choose.bezelStyle = .rounded
        view.addSubview(choose)
        removeButton.frame = NSRect(x: 177, y: 143, width: 92, height: 30)
        removeButton.bezelStyle = .rounded
        removeButton.target = self
        removeButton.action = #selector(removeImage)
        removeButton.isEnabled = false
        view.addSubview(removeButton)
        imageLabel.frame = NSRect(x: 12, y: 119, width: 256, height: 20)
        imageLabel.lineBreakMode = .byTruncatingMiddle
        imageLabel.textColor = .secondaryLabelColor
        imageLabel.font = NSFont.systemFont(ofSize: 11)
        view.addSubview(imageLabel)
        addLabel("Image size", y: 95)
        imageSlider.frame = NSRect(x: 12, y: 70, width: 200, height: 24)
        imageSlider.target = self
        imageSlider.action = #selector(imageSizeChanged)
        imageSlider.isContinuous = true
        imageSlider.isEnabled = false
        imageSlider.setAccessibilityLabel("\(name) image size")
        view.addSubview(imageSlider)
        imageSizeLabel.frame = NSRect(x: 217, y: 70, width: 50, height: 22)
        imageSizeLabel.alignment = .right
        view.addSubview(imageSizeLabel)
        orderMenu.addItems(withTitles: ["Text above image", "Image above text"])
        orderMenu.target = self
        orderMenu.action = #selector(orderChanged)
        view.addSubview(orderMenu)
        // Keep spacing pinned below the scrolling text/image controls.
        let document = NSView(frame:NSRect(x:0,y:0,width:280,height:420))
        for child in view.subviews { child.removeFromSuperview(); document.addSubview(child) }
        let controlsScroll = NSScrollView(frame:NSRect(x:0,y:84,width:280,height:336))
        controlsScroll.hasVerticalScroller = true;controlsScroll.autohidesScrollers = false
        controlsScroll.drawsBackground = false;controlsScroll.documentView = document
        view.addSubview(controlsScroll)
        document.scroll(NSPoint(x:0,y:420))
        addLabel("\(name) gap to QR code", y: 48, bold: true)
        spacingSlider.frame = NSRect(x: 12, y: 19, width: 200, height: 24)
        spacingSlider.isContinuous = true; spacingSlider.target = self
        spacingSlider.action = #selector(spacingChanged)
        spacingSlider.setAccessibilityLabel("\(name) spacing from the QR code")
        spacingSlider.toolTip = "Extra space between this text/image section and the QR code, as a percentage of QR width. The scan margin is preserved."
        view.addSubview(spacingSlider)
        spacingLabel.frame = NSRect(x: 215, y: 20, width: 53, height: 24)
        spacingLabel.alignment = .right; view.addSubview(spacingLabel)
    }

    func addLabel(_ text: String, y: CGFloat, bold: Bool = false) {
        let label = NSTextField(labelWithString: text)
        label.frame = NSRect(x: 12, y: y, width: 256, height: 25)
        label.font = NSFont.systemFont(ofSize: 13, weight: bold ? .semibold : .regular)
        view.addSubview(label)
    }

    func textDidChange(_ notification: Notification) {
        content.text = textView.string
        onChange?(content)
    }

    @objc func fontChanged() {
        guard let name = fontMenu.selectedItem?.representedObject as? String else { return }
        content.fontName = name
        onChange?(content)
    }

    @objc func textColorChanged() {
        content.textColor = textColorWell.color.withAlphaComponent(1)
        onChange?(content)
    }

    @objc func spacingChanged() {
        content.spacingPercent = (spacingSlider.doubleValue * 2).rounded()/2
        spacingSlider.doubleValue = content.spacingPercent
        spacingLabel.stringValue = String(format: "%g%%", content.spacingPercent)
        onChange?(content)
    }

    @objc func textSizeChanged() {
        content.textPercent = (textSlider.doubleValue * 2).rounded() / 2
        textSlider.doubleValue = content.textPercent
        textSizeLabel.stringValue = String(format: "%g%%", content.textPercent)
        onChange?(content)
    }

    @objc func imageSizeChanged() {
        content.imagePercent = imageSlider.doubleValue.rounded()
        imageSlider.doubleValue = content.imagePercent
        imageSizeLabel.stringValue = "\(Int(content.imagePercent))%"
        onChange?(content)
    }

    @objc func orderChanged() {
        content.imageFirst = orderMenu.indexOfSelectedItem == 1
        onChange?(content)
    }

    func setImage(path: String) throws {
        let image = try loadPhoto(path)
        _ = try containsTransparency(image)
        content.image = image
        content.imageName = URL(fileURLWithPath: path).lastPathComponent
        imageLabel.stringValue = content.imageName
        removeButton.isEnabled = true
        imageSlider.isEnabled = true
        onChange?(content)
    }

    @objc func chooseImage() {
        NSColorPanel.shared.close()
        let chooser = NSOpenPanel()
        chooser.title = "Choose an image for the \(sectionName.lowercased()) section"
        chooser.allowedContentTypes = [.image]
        chooser.canChooseDirectories = false
        chooser.allowsMultipleSelection = false
        chooser.prompt = "Add Image"
        guard chooser.runModal() == .OK, let selected = chooser.url else { return }
        do { try setImage(path: selected.path) }
        catch { alert("Cannot use that image", error.localizedDescription) }
    }

    @objc func removeImage() {
        content.image = nil
        content.imageName = ""
        imageLabel.stringValue = "No image selected"
        imageSlider.isEnabled = false
        removeButton.isEnabled = false
        onChange?(content)
    }
}

final class DesignEditor: NSObject, NSWindowDelegate, NSApplicationDelegate, NSTextFieldDelegate, NSMenuItemValidation {
    var renderer: QRRenderer?
    var photoPath: String?
    var renderedURL = ""
    var refreshTimer: Timer?
    let urlField = NSTextField(string: "")
    let imageName = NSTextField(labelWithString: "No image selected")
    let modeMenu = NSPopUpButton(frame: NSRect(x: 12, y: 238, width: 256, height: 32))
    let mosaicSlider = NSSlider(value: 80, minValue: 10, maxValue: 100, target: nil, action: nil)
    let strengthSlider = NSSlider(value: 100, minValue: 0, maxValue: 100, target: nil, action: nil)
    let strengthLabel = NSTextField(labelWithString: "100%")
    let detailSlider = NSSlider(value:85,minValue:0,maxValue:100,target:nil,action:nil)
    let detailLabel = NSTextField(labelWithString:"85%")
    let mosaicLabel = NSTextField(labelWithString: "80%")
    let photoPreview = NSImageView(frame: NSRect(x: 60, y: 308, width: 160, height: 102))
    let emptyLabel = NSTextField(wrappingLabelWithString: "Your design starts here\n\nEnter a URL above to see your QR code.\nAn image is optional.")
    let saveButton = NSButton(title: "Export PNG…", target: nil, action: nil)
    let view = NSView(frame: NSRect(x: 0, y: 0, width: 760, height: 520))
    let preview = NSImageView(frame: NSRect(x: 0, y: 46, width: 440, height: 470))
    let tabs = NSTabView(frame: NSRect(x: 452, y: 46, width: 304, height: 470))
    let slider = NSSlider(value: 22, minValue: 5, maxValue: 50, target: nil, action: nil)
    let sizeLabel = NSTextField(labelWithString: "22%")
    let colorWell = NSColorWell(frame: NSRect(x: 12, y: 192, width: 65, height: 36))
    let backgroundWell = NSColorWell(frame: NSRect(x: 12, y: 112, width: 65, height: 36))
    let backgroundLabel = NSTextField(labelWithString: "#FFFFFF")
    var editorWindow: NSWindow?
    var outputDirectory: URL?
    var savedURL: URL?
    var running = false
    let colorLabel = NSTextField(labelWithString: "#000000")
    let fillMenu=NSPopUpButton()
    let gradientMenu=NSPopUpButton()
    let directionMenu=NSPopUpButton()
    let gradientPreview=GradientSwatch()
    let gradientColorWells=(0..<3).map { _ in NSColorWell() }
    let gradientColorLabels=["Start","Middle","End"].map { NSTextField(labelWithString:$0) }
    let shapeMenu = NSPopUpButton(frame: NSRect(x: 12, y: 274, width: 256, height: 32))
    let status = NSTextField(wrappingLabelWithString: "")
    let aboveEditor = SectionEditor(name: "Above")
    let belowEditor = SectionEditor(name: "Below")
    var options = DesignOptions()

    override init() {
        super.init()
        preview.imageScaling = .scaleProportionallyUpOrDown
        preview.setAccessibilityLabel("Live preview of the complete QR layout")
        view.addSubview(preview)
        tabs.font = .systemFont(ofSize:12)
        view.addSubview(tabs)
        let qrControls = NSView(frame: NSRect(x: 0, y: 0, width: 280, height: 420))
        addTab("Style", content: qrControls)
        let imageControls = NSView(frame: NSRect(x: 0, y: 0, width: 280, height: 420))
        addTab("Image", content: imageControls)
        photoPreview.frame = NSRect(x:60,y:342,width:160,height:68)
        photoPreview.imageScaling = .scaleProportionallyUpOrDown
        imageControls.addSubview(photoPreview)
        let choose = NSButton(title: "Choose Image…", target: self, action: #selector(chooseMainImage))
        choose.frame = NSRect(x: 12, y: 308, width: 160, height: 30); choose.bezelStyle = .rounded
        imageControls.addSubview(choose)
        let remove = NSButton(title: "Remove", target: self, action: #selector(removeMainImage))
        remove.frame = NSRect(x: 177, y: 308, width: 92, height: 30); remove.bezelStyle = .rounded
        imageControls.addSubview(remove)
        modeMenu.frame.origin.y = 268
        modeMenu.addItems(withTitles: ["Center logo", "Shape mosaic", "Color mosaic"])
        modeMenu.target = self; modeMenu.action = #selector(imageModeChanged)
        imageControls.addSubview(modeMenu)
        imageName.frame = NSRect(x: 12, y: 241, width: 256, height: 22)
        imageName.lineBreakMode = .byTruncatingMiddle; imageName.font = .systemFont(ofSize: 11)
        imageControls.addSubview(imageName)
        addLabel("Mosaic coverage", to: imageControls, y: 204, bold: true)
        mosaicSlider.frame = NSRect(x: 12, y: 174, width: 200, height: 26)
        mosaicSlider.target = self; mosaicSlider.action = #selector(mosaicChanged); mosaicSlider.isContinuous = true
        imageControls.addSubview(mosaicSlider)
        mosaicLabel.frame = NSRect(x: 218, y: 177, width: 50, height: 22)
        imageControls.addSubview(mosaicLabel)
        addLabel("Shape strength", to: imageControls, y: 136, bold: true)
        strengthSlider.frame = NSRect(x: 12, y: 106, width: 200, height: 24)
        strengthSlider.target = self; strengthSlider.action = #selector(strengthChanged); strengthSlider.isContinuous = true
        imageControls.addSubview(strengthSlider)
        strengthLabel.frame = NSRect(x: 218, y: 107, width: 50, height: 22)
        imageControls.addSubview(strengthLabel)
        addLabel("Logo detail",to:imageControls,y:74,bold:true)
        detailSlider.frame=NSRect(x:12,y:44,width:200,height:24)
        detailSlider.target=self;detailSlider.action=#selector(detailChanged);detailSlider.isContinuous=false
        detailSlider.setAccessibilityLabel("Logo detail")
        detailSlider.toolTip="Uses a finer grid and emphasizes small features such as eyes, lettering and outlines."
        imageControls.addSubview(detailSlider)
        detailLabel.frame=NSRect(x:218,y:45,width:50,height:22);imageControls.addSubview(detailLabel)
        let help=NSTextField(wrappingLabelWithString:"Preserve fine features. Every export is scan-checked.")
        help.frame=NSRect(x:12,y:4,width:256,height:34);help.font = .systemFont(ofSize:11);help.textColor = .secondaryLabelColor
        imageControls.addSubview(help)
        emptyLabel.frame = NSRect(x: 38, y: 205, width: 365, height: 150)
        emptyLabel.alignment = .center; emptyLabel.font = .systemFont(ofSize: 17); emptyLabel.textColor = .secondaryLabelColor
        view.addSubview(emptyLabel)
        addTab("Above", content: aboveEditor.view)
        addTab("Below", content: belowEditor.view)
        aboveEditor.onChange = { [weak self] content in self?.options.above = content; self?.refresh() }
        belowEditor.onChange = { [weak self] content in self?.options.below = content; self?.refresh() }
        addLabel("Center logo size", to: qrControls, y: 381, bold: true)
        sizeLabel.frame = NSRect(x: 212, y: 381, width: 56, height: 22)
        sizeLabel.alignment = .right
        qrControls.addSubview(sizeLabel)
        slider.frame = NSRect(x: 12, y: 346, width: 256, height: 26)
        slider.isContinuous = true
        slider.target = self
        slider.action = #selector(sizeChanged)
        slider.setAccessibilityLabel("Center logo size")
        qrControls.addSubview(slider)
        addLabel("Dot shape", to: qrControls, y: 311, bold: true)
        shapeMenu.addItems(withTitles: ["Squares", "Circles"])
        shapeMenu.target = self
        shapeMenu.action = #selector(styleChanged)
        qrControls.addSubview(shapeMenu)
        let colorControls=NSView(frame:NSRect(x:0,y:0,width:280,height:420))
        addTab("Color",content:colorControls)
        addLabel("QR fill",to:colorControls,y:388,bold:true)
        fillMenu.frame=NSRect(x:12,y:350,width:256,height:32)
        fillMenu.addItems(withTitles:["Solid color","Gradient"])
        fillMenu.target=self;fillMenu.action=#selector(fillChanged)
        fillMenu.setAccessibilityLabel("QR fill style");colorControls.addSubview(fillMenu)
        colorWell.frame=NSRect(x:12,y:302,width:65,height:36)
        colorWell.color = .black;colorWell.target=self;colorWell.action=#selector(colorChanged)
        colorControls.addSubview(colorWell)
        colorLabel.frame=NSRect(x:88,y:308,width:180,height:24)
        colorLabel.font = NSFont.monospacedSystemFont(ofSize:13,weight:.regular)
        colorControls.addSubview(colorLabel)
        gradientMenu.frame=NSRect(x:12,y:304,width:256,height:32)
        gradientMenu.addItems(withTitles:GradientPalette.presets.map{$0.name} + ["Custom colors"])
        gradientMenu.target=self;gradientMenu.action=#selector(gradientChanged)
        gradientMenu.setAccessibilityLabel("Gradient preset");colorControls.addSubview(gradientMenu)
        for index in gradientColorWells.indices {
            let well=gradientColorWells[index],label=gradientColorLabels[index]
            well.frame=NSRect(x:12+88*index,y:260,width:80,height:32)
            well.tag=index;well.target=self;well.action=#selector(gradientColorChanged(_:))
            well.setAccessibilityLabel("Gradient \(label.stringValue.lowercased()) color")
            well.toolTip="Click to choose your own \(label.stringValue.lowercased()) color."
            label.frame=NSRect(x:12+88*index,y:239,width:80,height:18)
            label.alignment = .center;label.font = .systemFont(ofSize:11)
            colorControls.addSubview(well);colorControls.addSubview(label)
        }
        addLabel("Gradient direction",to:colorControls,y:207,bold:true)
        directionMenu.frame=NSRect(x:12,y:175,width:256,height:32)
        directionMenu.addItems(withTitles:GradientDirection.allCases.map{$0.title})
        directionMenu.selectItem(at:GradientDirection.allCases.firstIndex(of:options.gradientDirection)!)
        directionMenu.target=self;directionMenu.action=#selector(directionChanged)
        directionMenu.setAccessibilityLabel("Gradient direction");colorControls.addSubview(directionMenu)
        gradientPreview.frame=NSRect(x:12,y:132,width:256,height:32)
        gradientPreview.setAccessibilityLabel("QR color preview");colorControls.addSubview(gradientPreview)
        addLabel("Background color",to:colorControls,y:96,bold:true)
        backgroundWell.frame=NSRect(x:12,y:57,width:65,height:36)
        backgroundWell.color = .white;backgroundWell.target=self;backgroundWell.action=#selector(backgroundChanged)
        backgroundWell.setAccessibilityLabel("Background color");colorControls.addSubview(backgroundWell)
        backgroundLabel.frame=NSRect(x:88,y:63,width:180,height:24)
        backgroundLabel.font = NSFont.monospacedSystemFont(ofSize:13,weight:.regular)
        colorControls.addSubview(backgroundLabel)
        let colorHelp=NSTextField(wrappingLabelWithString:"Click a gradient color to customize it. Light colors adjust for scanning. Photo mosaics keep their own colors.")
        colorHelp.frame=NSRect(x:12,y:3,width:256,height:48);colorHelp.font = .systemFont(ofSize:11)
        colorHelp.textColor = .secondaryLabelColor;colorControls.addSubview(colorHelp)
        addLabel("Error correction: maximum (H)",to:qrControls,y:230,bold:true)
        addLabel("Choose a solid fill or gradient in Color.\nAdd an optional logo or mosaic in Image.",to:qrControls,y:160,height:58)
        status.frame = NSRect(x: 0, y: 0, width: 752, height: 40)
        status.font = NSFont.systemFont(ofSize: 12)
        status.textColor = .secondaryLabelColor
        view.addSubview(status)
        NSColorPanel.shared.showsAlpha = false
        NSColorPanel.shared.worksWhenModal = true
        refresh()
    }

    func addTab(_ title: String, content: NSView) {
        let item = NSTabViewItem(identifier: title)
        item.label = title
        if content.frame.height > 420 {
            let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 280, height: 420))
            scroll.hasVerticalScroller = true; scroll.autohidesScrollers = true
            scroll.drawsBackground = false; scroll.documentView = content
            content.scroll(NSPoint(x: 0, y: content.bounds.height))
            item.view = scroll
        } else { item.view = content }
        if title == "Color" { tabs.insertTabViewItem(item,at:1) } else { tabs.addTabViewItem(item) }
    }

    func addLabel(_ text: String, to parent: NSView, y: CGFloat, height: CGFloat = 26, bold: Bool = false) {
        let label = NSTextField(wrappingLabelWithString: text)
        label.frame = NSRect(x: 12, y: y, width: 256, height: height)
        label.font = NSFont.systemFont(ofSize: 13, weight: bold ? .semibold : .regular)
        parent.addSubview(label)
    }

    func updatePreview() throws {
        let entered = urlField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !entered.isEmpty else {
            renderer = nil; renderedURL = ""; preview.image = nil; emptyLabel.isHidden = false
            saveButton.isEnabled = false
            status.stringValue = "Enter a URL to begin. Add an optional logo or photo mosaic in Image."
            status.textColor = .secondaryLabelColor
            return
        }
        let url = try validateURL(entered)
        let minimumVersion = options.imageMode == .mosaic && photoPath != nil ? options.mosaicMinimumVersion : 1
        if renderer == nil || renderedURL != url || renderer?.minimumVersion != minimumVersion {
            renderer = try QRRenderer(url: url, photoPath: photoPath, minimumVersion: minimumVersion); renderedURL = url
        }
        guard let renderer = renderer else { return }
        let image = try renderer.render(options)
        emptyLabel.isHidden = true; saveButton.isEnabled = true
        slider.isEnabled = photoPath != nil && options.imageMode == .center
        mosaicSlider.isEnabled = photoPath != nil && options.imageMode != .center
        strengthSlider.isEnabled = photoPath != nil && options.imageMode == .mosaic
        detailSlider.isEnabled = photoPath != nil && options.imageMode == .mosaic
        preview.image = NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
        sizeLabel.stringValue = "\(Int(options.logoPercent))%"
        colorLabel.stringValue = hexFromColor(options.color)
        backgroundLabel.stringValue = hexFromColor(options.background)
        let warnings = contrastWarnings(options)
        status.textColor = warnings.isEmpty ? .secondaryLabelColor : .systemRed
        status.stringValue = warnings.isEmpty
            ? (options.imageMode == .mosaic && renderer.dataModules > 57
                ? "Shape mosaic uses a larger grid and clustered dots. Scan checks run before saving."
                : "Preview updates live. The QR code and full layout are scan-checked before saving.")
            : warnings.joined(separator: " ")
        status.toolTip = "The contrast warning appears below 1.5:1. Scan verification is still required before saving."
    }

    func refresh() {
        let gradient=options.fillStyle == .gradient
        colorWell.isHidden=gradient;colorLabel.isHidden=gradient
        gradientMenu.isHidden = !gradient;directionMenu.isEnabled=gradient
        gradientMenu.selectItem(at:options.usesCustomGradient ? GradientPalette.presets.count : options.gradientPreset)
        for index in gradientColorWells.indices {
            gradientColorWells[index].isHidden = !gradient
            gradientColorLabels[index].isHidden = !gradient
            gradientColorWells[index].color=options.gradientColors[index]
        }
        gradientPreview.design=options
        do { try updatePreview() }
        catch { saveButton.isEnabled = false; preview.image = nil; emptyLabel.isHidden = false; status.textColor = .systemRed; status.stringValue = error.localizedDescription }
    }

    func controlTextDidChange(_ notification: Notification) {
        refreshTimer?.invalidate()
        saveButton.isEnabled = false
        refreshTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: false) { [weak self] _ in self?.refresh() }
    }
    func setMainImage(path: String) throws {
        let image = try loadPhoto(path); _ = try containsTransparency(image)
        photoPath = path; renderer = nil
        photoPreview.image = NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
        imageName.stringValue = URL(fileURLWithPath: path).lastPathComponent
        refresh()
    }
    @objc func chooseMainImage() {
        let chooser = NSOpenPanel(); chooser.allowedContentTypes = [.image]
        chooser.canChooseDirectories = false; chooser.allowsMultipleSelection = false
        chooser.prompt = "Use Image"
        guard chooser.runModal() == .OK, let url = chooser.url else { return }
        do { try setMainImage(path: url.path) } catch { alert("Cannot use that image", error.localizedDescription) }
    }
    @objc func removeMainImage() {
        photoPath = nil; renderer = nil; photoPreview.image = nil; imageName.stringValue = "No image selected"; refresh()
    }
    @objc func imageModeChanged() {
        options.imageMode = modeMenu.indexOfSelectedItem == 1 ? .mosaic : (modeMenu.indexOfSelectedItem == 2 ? .colorMosaic : .center)
        if options.imageMode != .center { options.shape = .circles; shapeMenu.selectItem(at: 1) }
        refresh()
    }
    @objc func detailChanged() { options.mosaicDetail=detailSlider.doubleValue.rounded();detailLabel.stringValue="\(Int(options.mosaicDetail))%";refresh() }
    @objc func strengthChanged() { options.mosaicStrength = strengthSlider.doubleValue.rounded(); strengthLabel.stringValue = "\(Int(options.mosaicStrength))%"; refresh() }
    @objc func mosaicChanged() { options.mosaicPercent = mosaicSlider.doubleValue.rounded(); mosaicLabel.stringValue = "\(Int(options.mosaicPercent))%"; refresh() }

    @objc func sizeChanged() {
        options.logoPercent = slider.doubleValue.rounded()
        slider.doubleValue = options.logoPercent
        refresh()
    }
    @objc func styleChanged() { options.shape = shapeMenu.indexOfSelectedItem == 1 ? .circles : .squares; refresh() }
    @objc func fillChanged() { options.fillStyle=fillMenu.indexOfSelectedItem==1 ? .gradient : .solid;refresh() }
    @objc func gradientChanged() {
        let index=gradientMenu.indexOfSelectedItem
        if index == GradientPalette.presets.count {
            if options.customGradientColors == nil { options.customGradientColors=options.gradientColors }
            options.usesCustomGradient=true
        } else if GradientPalette.presets.indices.contains(index) {
            options.gradientPreset=index;options.usesCustomGradient=false
        }
        refresh()
    }
    @objc func gradientColorChanged(_ sender:NSColorWell) {
        guard gradientColorWells.indices.contains(sender.tag) else { return }
        var colors=options.gradientColors
        colors[sender.tag]=sender.color.withAlphaComponent(1)
        options.customGradientColors=colors;options.usesCustomGradient=true
        refresh()
    }
    @objc func directionChanged() { options.gradientDirection=GradientDirection.allCases[directionMenu.indexOfSelectedItem];refresh() }
    @objc func backgroundChanged() { options.background = backgroundWell.color.withAlphaComponent(1); refresh() }
    @objc func colorChanged() { options.color = colorWell.color.withAlphaComponent(1); refresh() }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        menuItem.action == #selector(saveDesign) ? saveButton.isEnabled : true
    }

    func prepareWindow(outputDirectory: URL) -> NSWindow {
        self.outputDirectory = outputDirectory
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 700),
            styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
        window.title = "QRDesign"
        window.isReleasedWhenClosed = false
        window.delegate = self
        let content = window.contentView!
        let title = NSTextField(labelWithString: "QRDesign")
        title.font = .systemFont(ofSize: 22, weight: .semibold)
        title.frame = NSRect(x: 20, y: 650, width: 180, height: 30)
        content.addSubview(title)
        let subtitle = NSTextField(labelWithString: "Make it yours. Keep it scannable.")
        subtitle.textColor = .secondaryLabelColor; subtitle.frame = NSRect(x: 210, y: 654, width: 500, height: 24)
        content.addSubview(subtitle)
        let urlTitle = NSTextField(labelWithString: "URL")
        urlTitle.frame = NSRect(x: 20, y: 612, width: 40, height: 24); content.addSubview(urlTitle)
        urlField.frame = NSRect(x: 64, y: 607, width: 716, height: 30)
        urlField.placeholderString = "https://example.com"; urlField.delegate = self
        urlField.font = .systemFont(ofSize: 14); urlField.setAccessibilityLabel("Destination URL")
        content.addSubview(urlField)
        view.frame.origin = NSPoint(x: 20, y: 80)
        content.addSubview(view)
        let hint = NSTextField(labelWithString: "⌘S to export · ⌘M to minimize · Everything is created locally")
        hint.frame = NSRect(x: 20, y: 54, width: 760, height: 22)
        hint.font = NSFont.systemFont(ofSize: 12)
        hint.textColor = .secondaryLabelColor
        content.addSubview(hint)
        let cancel = NSButton(title: "Close", target: self, action: #selector(cancelEditing))
        cancel.frame = NSRect(x: 470, y: 16, width: 110, height: 32)
        cancel.bezelStyle = .rounded
        cancel.keyEquivalent = "\u{1b}"
        content.addSubview(cancel)
        let save = saveButton
        save.target = self; save.action = #selector(saveDesign)
        save.frame = NSRect(x: 590, y: 16, width: 190, height: 32)
        save.bezelStyle = .rounded
        content.addSubview(save)
        if let menu = NSApplication.shared.mainMenu {
            let item = NSMenuItem()
            let file = NSMenu(title: "File")
            let export = NSMenuItem(title: "Export PNG…", action: #selector(saveDesign), keyEquivalent: "s")
            export.target = self
            file.addItem(export)
            item.submenu = file
            menu.insertItem(item, at: 1)
        }
        editorWindow = window
        return window
    }

    func finishEditing() {
        guard running else { return }
        running = false
        NSColorPanel.shared.close()
        editorWindow?.orderOut(nil)
        NSApplication.shared.stop(nil)
        if let event = NSEvent.otherEvent(with: .applicationDefined, location: .zero,
            modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, subtype: 0, data1: 0, data2: 0) {
            NSApplication.shared.postEvent(event, atStart: true)
        }
    }

    @objc func cancelEditing() { savedURL = nil; finishEditing() }
    func windowWillClose(_ notification: Notification) { cancelEditing() }
    func windowWillMiniaturize(_ notification: Notification) { NSColorPanel.shared.orderOut(nil) }

    @objc func saveDesign() {
        refreshTimer?.invalidate()
        NSColorPanel.shared.close()
        do {
            try updatePreview()
            guard let renderer = renderer, saveButton.isEnabled else { return }
            let data = try renderer.verifiedPNG(options)
            let panel = NSSavePanel()
            panel.title = "Export your QR design"
            panel.allowedContentTypes = [.png]
            panel.canCreateDirectories = true
            panel.nameFieldStringValue = "QRDesign.png"
            panel.prompt = "Export PNG"
            guard panel.runModal() == .OK, let destination = panel.url else { return }
            try writeExport(data, to: destination)
        } catch { alert("Adjust your design", error.localizedDescription) }
    }

    func writeExport(_ data: Data, to destination: URL) throws {
        try data.write(to: destination, options: .atomic)
        savedURL = destination
        status.textColor = .secondaryLabelColor
        status.stringValue = "Saved \(destination.lastPathComponent). Your design passed the scan checks."
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        editorWindow?.deminiaturize(nil)
        editorWindow?.makeKeyAndOrderFront(nil)
        return true
    }

    func run(outputDirectory: URL) -> URL? {
        let window = prepareWindow(outputDirectory: outputDirectory)
        NSApplication.shared.delegate = self
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApplication.shared.activate(ignoringOtherApps: true)
        running = true
        NSApplication.shared.run()
        NSApplication.shared.delegate = nil
        return savedURL
    }

}
func runProgram() throws {
    let arguments = Array(CommandLine.arguments.dropFirst())
    let interactive = arguments.isEmpty
    if arguments == ["--help"] {
        print("Open QRDesign.app, enter a URL, and choose a photo. No Terminal window is needed.")
        print("Optional command-line usage: QRDesign URL PHOTO_PATH [OUTPUT_FOLDER] [--size 22] [--color '#173B57'] [--background '#FFF6E5'] [--shape circles]")
        print("Gradient options: --gradient Sunset|Ocean|Aurora|Berry|Forest|Ember or --gradient-colors '#173A8A,#087E9C,#087F6D' (start,middle,end); --gradient-direction bottom-left-top-right (eight compass directions supported)")
        print("Mosaic options: --image-mode center|mosaic|color-mosaic --mosaic-size 80 --shape-strength 100 --logo-detail 85. Spacing: --above-spacing 3.5 --below-spacing 3.5")
        print("Extra options: --above-text TEXT --below-text TEXT --above-image PATH --below-image PATH --above-text-size 5 --below-text-size 5 --above-image-size 35 --below-image-size 35 --above-order image-first --below-order text-first --above-font Georgia --below-font Helvetica --above-text-color '#173B57' --below-text-color '#B33A1B'")
        print("Size: 5–50% of QR pattern width. Shape: squares or circles. Error correction is always at maximum (H).")
        return
    }
    let outputBase = Bundle.main.bundleURL.pathExtension == "app"
        ? Bundle.main.bundleURL.deletingLastPathComponent()
        : URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
    let defaultOutput = outputBase.appendingPathComponent("Generated-QRs", isDirectory: true)
    if interactive {
        NSApplication.shared.setActivationPolicy(.regular)
        configureMenus()
        NSApplication.shared.activate(ignoringOtherApps: true)
        let editor = DesignEditor()
        _ = editor.run(outputDirectory: defaultOutput)
    } else {
        guard arguments.count >= 2 else { throw MakerError(message: "Provide a URL and photo path, or use --help.") }
        let url = try validateURL(arguments[0])
        let photoPath = arguments[1]
        var outputDirectory = defaultOutput
        var options = DesignOptions()
        var index = 2
        if arguments.count > index && !arguments[index].hasPrefix("--") {
            outputDirectory = URL(fileURLWithPath: arguments[index], isDirectory: true)
            index += 1
        }
        while index < arguments.count {
            let flag = arguments[index]
            guard index + 1 < arguments.count else { throw MakerError(message: "Missing value for \(flag).") }
            let value = arguments[index + 1]
            switch flag {
            case "--image-mode": options.imageMode = try require(ImageMode(rawValue: value), "Use center, mosaic, or color-mosaic.")
            case "--above-spacing": options.above.spacingPercent = try require(Double(value), "Spacing must be a number.")
            case "--below-spacing": options.below.spacingPercent = try require(Double(value), "Spacing must be a number.")
            case "--logo-detail": options.mosaicDetail = try require(Double(value), "Logo detail must be a number.")
            case "--shape-strength": options.mosaicStrength = try require(Double(value), "Shape strength must be a number.")
            case "--mosaic-size": options.mosaicPercent = try require(Double(value), "Mosaic size must be a number.")
            case "--size":
                options.logoPercent = try require(Double(value), "Size must be a number from 5 to 50.")
            case "--gradient":
                let index=try require(GradientPalette.presets.firstIndex{$0.name.lowercased()==value.lowercased()},"Choose Sunset, Ocean, Aurora, Berry, Forest or Ember.")
                options.gradientPreset=index;options.usesCustomGradient=false;options.fillStyle = .gradient
            case "--gradient-colors":
                let colors=try value.split(separator:",",omittingEmptySubsequences:false).map { try colorFromHex(String($0).trimmingCharacters(in:.whitespacesAndNewlines)) }
                guard colors.count == 3 else { throw MakerError(message:"Provide three colors, separated by commas: start,middle,end.") }
                options.customGradientColors=colors;options.usesCustomGradient=true;options.fillStyle = .gradient
            case "--gradient-direction": options.gradientDirection=try require(GradientDirection(rawValue:value),"Use left-right, right-left, bottom-top, top-bottom, bottom-left-top-right, top-right-bottom-left, bottom-right-top-left or top-left-bottom-right.")
            case "--color":
                options.color = try colorFromHex(value)
            case "--background":
                options.background = try colorFromHex(value)
            case "--shape":
                options.shape = try require(ModuleShape(rawValue: value.lowercased()), "Shape must be squares or circles.")
            case "--above-font": options.above.fontName = value
            case "--below-font": options.below.fontName = value
            case "--above-text-color": options.above.textColor = try colorFromHex(value)
            case "--below-text-color": options.below.textColor = try colorFromHex(value)
            case "--above-text": options.above.text = value
            case "--below-text": options.below.text = value
            case "--above-image", "--below-image":
                let image = try loadPhoto(value)
                _ = try containsTransparency(image)
                if flag == "--above-image" { options.above.image = image }
                else { options.below.image = image }
            case "--above-text-size": options.above.textPercent = try require(Double(value), "Text size must be a number.")
            case "--below-text-size": options.below.textPercent = try require(Double(value), "Text size must be a number.")
            case "--above-image-size": options.above.imagePercent = try require(Double(value), "Image size must be a number.")
            case "--below-image-size": options.below.imagePercent = try require(Double(value), "Image size must be a number.")
            case "--above-order", "--below-order":
                guard ["image-first", "text-first"].contains(value) else { throw MakerError(message: "Order must be image-first or text-first.") }
                if flag == "--above-order" { options.above.imageFirst = value == "image-first" }
                else { options.below.imageFirst = value == "image-first" }
            default:
                throw MakerError(message: "Unknown option: \(flag). Use --help for options.")
            }
            index += 2
        }
        let renderer = try QRRenderer(url: url, photoPath: photoPath, minimumVersion: options.imageMode == .mosaic ? options.mosaicMinimumVersion : 1)
        _ = try renderer.save(options, to: outputDirectory)
    }
}

// Program entry point.
do { try runProgram() }
catch {
    fputs("Error: \(error.localizedDescription)\n", stderr)
    if CommandLine.arguments.count == 1 { alert("Could not create the QR code", error.localizedDescription) }
    exit(1)
}
