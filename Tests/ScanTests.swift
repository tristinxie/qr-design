let folder=URL(fileURLWithPath:FileManager.default.currentDirectoryPath).appendingPathComponent("build/test-results/scans")
try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
var passes=0,failures=[String]()
let url="https://example.com/gradient?check=1#colors"
let plain=try QRRenderer(url:url)
for direction in GradientDirection.allCases {
 let (dx,dy)=direction.vector
 precondition(abs(direction.position(x:0.5-dx/2,y:0.5-dy/2))<0.00001)
 precondition(abs(direction.position(x:0.5+dx/2,y:0.5+dy/2)-1)<0.00001)
 for preset in GradientPalette.presets.indices {
  for shape in [ModuleShape.squares,.circles] {
   var o=DesignOptions();o.fillStyle = .gradient;o.gradientPreset=preset;o.gradientDirection=direction;o.shape=shape
   let label="\(GradientPalette.presets[preset].name)-\(direction.rawValue)-\(shape.rawValue)"
   do {
    let data=try plain.verifiedPNG(o);passes += 1
    if direction == .upRight && shape == .circles { try data.write(to:folder.appendingPathComponent(label+".png")) }
   } catch { failures.append(label);print("FAIL",label,error.localizedDescription) }
  }
 }
 print("PASS: direction",direction.title);fflush(stdout)
}
let path=try makeTestLogo(in:folder).path
for mode in [ImageMode.center,.colorMosaic,.mosaic] {
 let renderer=try QRRenderer(url:url,photoPath:path,minimumVersion:mode == .mosaic ? 20 : 1)
 for preset in GradientPalette.presets.indices {
  var o=DesignOptions();o.imageMode=mode;o.fillStyle = .gradient;o.gradientPreset=preset;o.shape = .circles
  o.gradientDirection = .downRight;o.mosaicPercent=85
  let label="combined-\(mode.rawValue)-\(preset)"
  do { _=try renderer.verifiedPNG(o);passes += 1;print("PASS",label) }
  catch { failures.append(label);print("FAIL",label,error.localizedDescription) }
 }
}
// Changing the gradient must not recolor opaque logo pixels or change their shapes.
let renderer=try QRRenderer(url:url,photoPath:path,minimumVersion:20)
var solid=DesignOptions();solid.imageMode = .mosaic
var gradient=solid;gradient.fillStyle = .gradient;gradient.gradientPreset=2
let a=try renderer.mosaicArtwork(solid),b=try renderer.mosaicArtwork(gradient)
precondition(a.modules==b.modules && a.rectangles==b.rectangles)
let count=zip(a.colors,b.colors).filter{hexFromColor($0)==hexFromColor($1)}.count
precondition(count>a.colors.count/4 && count<a.colors.count)
print("PASS: gradient changes the surrounding QR fill independently of mosaic shape and photo colors.")
// Custom colors use the same direction, shape and scan pipeline as presets.
let customPalettes=[
 ["#F98B00","#FFB32E","#D94322"],
 ["#ACDFFF","#F5BBDD","#F4EDB0"],
 ["#173B57","#247354","#752568"]
]
for (index,hex) in customPalettes.enumerated() {
 let colors=try hex.map { try colorFromHex($0) }
 precondition(hexFromColor(GradientPalette.interpolate(colors,at:0))==hex[0])
 precondition(hexFromColor(GradientPalette.interpolate(colors,at:0.5))==hex[1])
 precondition(hexFromColor(GradientPalette.interpolate(colors,at:1))==hex[2])
 for direction in GradientDirection.allCases {
  for shape in [ModuleShape.squares,.circles] {
   var o=DesignOptions();o.fillStyle = .gradient;o.usesCustomGradient=true;o.customGradientColors=colors
   o.gradientDirection=direction;o.shape=shape
   let label="custom-\(index)-\(direction.rawValue)-\(shape.rawValue)"
   do {
    let data=try plain.verifiedPNG(o);passes += 1
    if index==0 && direction == .upRight && shape == .circles { try data.write(to:folder.appendingPathComponent("custom-example.png")) }
   } catch { failures.append(label);print("FAIL",label,error.localizedDescription) }
  }
 }
 print("PASS: custom palette",index,"all directions and shapes");fflush(stdout)
}
for mode in [ImageMode.center,.colorMosaic,.mosaic] {
 let renderer=try QRRenderer(url:url,photoPath:path,minimumVersion:mode == .mosaic ? 20 : 1)
 for shape in [ModuleShape.squares,.circles] {
  var o=DesignOptions();o.imageMode=mode;o.fillStyle = .gradient;o.usesCustomGradient=true
  o.customGradientColors=try customPalettes[0].map { try colorFromHex($0) }
  o.shape=shape;o.gradientDirection = .upLeft;o.mosaicPercent=85
  let label="custom-combined-\(mode.rawValue)-\(shape.rawValue)"
  do { _=try renderer.verifiedPNG(o);passes += 1;print("PASS",label) }
  catch { failures.append(label);print("FAIL",label,error.localizedDescription) }
 }
}

let report:[String:Any]=["passed":passes,"failures":failures]
try JSONSerialization.data(withJSONObject:report,options:[.prettyPrinted,.sortedKeys]).write(to:folder.appendingPathComponent("results.json"))
print("RESULT",passes,"passed",failures.count,"failed")
if !failures.isEmpty { exit(1) }
