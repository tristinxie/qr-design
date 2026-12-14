let folder=URL(fileURLWithPath:FileManager.default.currentDirectoryPath).appendingPathComponent("build/test-results/ui")
try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
NSApplication.shared.setActivationPolicy(.regular)
NSApplication.shared.appearance=NSAppearance(named:.aqua)
configureMenus()
let editor=DesignEditor()
let window=editor.prepareWindow(outputDirectory:folder)
precondition(editor.urlField.stringValue.isEmpty && editor.renderer == nil && !editor.saveButton.isEnabled)
precondition(NSApplication.shared.modalWindow == nil)
print("PASS: opens empty without startup dialogs.")
editor.urlField.stringValue="https://example.com/export-check"
editor.refresh()
window.makeKeyAndOrderFront(nil)
NSApplication.shared.activate(ignoringOtherApps:true)
var panelSeen=false
DispatchQueue.main.asyncAfter(deadline:.now()+0.6) {
    if let panel=NSApplication.shared.modalWindow as? NSSavePanel {
        panelSeen=true
        panel.cancel(nil)
    } else { NSApplication.shared.abortModal() }
}
editor.saveDesign()
precondition(panelSeen && editor.savedURL==nil)
precondition(editor.renderer != nil && editor.saveButton.isEnabled)
print("PASS: canceling the save-location dialog preserves the design and saves nothing.")
let data=try editor.renderer!.verifiedPNG(editor.options)
let destination=folder.appendingPathComponent("Chosen QRDesign.png")
try editor.writeExport(data,to:destination)
precondition(editor.savedURL==destination)
precondition(try! Data(contentsOf:destination)==data)
precondition(window.isVisible && editor.saveButton.isEnabled)
print("PASS: export writes the verified PNG to the chosen filename/location and keeps the editor open.")

func settle() { RunLoop.current.run(until:Date(timeIntervalSinceNow:0.4)) }
func snapshot(_ name:String) throws {
    settle()
    let content=window.contentView!
    content.displayIfNeeded()
    let bitmap=content.bitmapImageRepForCachingDisplay(in:content.bounds)!
    content.cacheDisplay(in:content.bounds,to:bitmap)
    try bitmap.representation(using:.png,properties:[:])!.write(to:folder.appendingPathComponent(name+".png"))
}
try editor.setMainImage(path:try makeTestLogo(in:folder).path)
editor.modeMenu.selectItem(at:1);editor.imageModeChanged()
precondition(editor.options.imageMode == .mosaic && editor.strengthSlider.isEnabled)
editor.strengthSlider.doubleValue=100;editor.strengthChanged()
precondition(editor.options.mosaicStrength == 100)
editor.aboveEditor.textView.string="QRDesign";editor.aboveEditor.textDidChange(Notification(name:NSText.didChangeNotification))
editor.belowEditor.textView.string="Scan to visit";editor.belowEditor.textDidChange(Notification(name:NSText.didChangeNotification))
editor.aboveEditor.spacingSlider.doubleValue=20;editor.aboveEditor.spacingChanged()
editor.belowEditor.spacingSlider.doubleValue=0;editor.belowEditor.spacingChanged()
precondition(editor.options.above.spacingPercent == 20 && editor.options.below.spacingPercent == 0)
editor.tabs.selectTabViewItem(withIdentifier:"Above")
settle()
precondition(editor.aboveEditor.spacingSlider.enclosingScrollView == nil)
precondition(editor.belowEditor.spacingSlider.enclosingScrollView == nil)
precondition(editor.aboveEditor.spacingSlider.visibleRect.height >= 23)
let scroll=editor.aboveEditor.view.subviews.compactMap{$0 as? NSScrollView}.first!
let document=scroll.documentView!
document.scroll(NSPoint(x:0,y:420));settle()
try snapshot("above-top")
precondition(editor.aboveEditor.spacingSlider.visibleRect.height >= 23)
document.scroll(NSPoint(x:0,y:0));settle()
precondition(editor.aboveEditor.spacingSlider.visibleRect.height >= 23)
try snapshot("above-spacing")
editor.tabs.selectTabViewItem(withIdentifier:"Image")
precondition(editor.detailSlider.isEnabled)
editor.detailSlider.doubleValue=100;editor.detailChanged()
precondition(editor.options.mosaicDetail==100 && editor.renderer!.dataModules>=129)
precondition(editor.detailSlider.visibleRect.height>=23)
try snapshot("shape-mosaic")
editor.detailSlider.doubleValue=0;editor.detailChanged()
precondition(editor.renderer!.dataModules==65)
editor.detailSlider.doubleValue=85;editor.detailChanged()
precondition(editor.renderer!.dataModules==97)
print("PASS: visible Logo detail control selects finer grids and can be turned off.")
let qrRenderer=editor.renderer!
let art=try qrRenderer.mosaicArtwork(editor.options)
let geometry=art.rectangles
precondition(qrRenderer.dataModules>=65)
precondition(art.changedCells>50)
var counted=[Set<Int>](repeating:Set<Int>(),count:qrRenderer.blockCount)
for i in art.modules.indices where art.modules[i] != qrRenderer.darkModules[i] {
 precondition(!qrRenderer.structuralModules[i])
 let word=qrRenderer.wordByCell[i],block=qrRenderer.blockByWord[word]
 counted[block].insert(word)
}
for block in counted.indices { precondition(counted[block].count==art.changedWordsPerBlock[block]);precondition(counted[block].count<=Int(Double(qrRenderer.eccPerBlock/2)*0.65)) }
print("PASS: larger grid, actual added/removed dots and per-block correction limits.")
var moved=0, resized=0
for y in 0..<qrRenderer.raw.height { for x in 0..<qrRenderer.raw.width {
    let index=y*qrRenderer.raw.width+x
    let cell=CGRect(x:(x+3)*qrRenderer.moduleSize,y:(qrRenderer.raw.height-1-y+3)*qrRenderer.moduleSize,width:qrRenderer.moduleSize,height:qrRenderer.moduleSize)
    let actual=geometry[index]
    if qrRenderer.structuralModules[index] { precondition(actual == cell) }
    precondition(actual.minX >= cell.minX-0.0001 && actual.maxX <= cell.maxX+0.0001)
    precondition(actual.minY >= cell.minY-0.0001 && actual.maxY <= cell.maxY+0.0001)
    if qrRenderer.darkModules[index] {
        if abs(actual.midX-cell.midX)>0.001 || abs(actual.midY-cell.midY)>0.001 { moved += 1 }
        if actual.width < cell.width { resized += 1 }
    }
}}
precondition(moved>0 && resized>0)
print("PASS: shape mosaic moves and resizes visible dots while preserving structural patterns and cell bounds.")
let before=editor.options.mosaicStrength
window.miniaturize(nil);settle()
precondition(window.isMiniaturized)
window.deminiaturize(nil);settle()
precondition(!window.isMiniaturized && window.isVisible && editor.options.mosaicStrength == before)
print("PASS: independent spacing controls remain reachable; minimize and restore preserve the design.")
editor.urlField.stringValue="not a URL";editor.refresh()
precondition(!editor.saveButton.isEnabled && editor.preview.image == nil)
editor.urlField.stringValue="https://example.com/changed";editor.refresh()
precondition(editor.renderer?.url == "https://example.com/changed" && editor.saveButton.isEnabled)
editor.removeMainImage();precondition(editor.photoPath == nil && editor.renderer?.hasPhoto == false)
print("PASS: URL replacement, invalid URL protection, image removal and shape controls.")

editor.tabs.selectTabViewItem(withIdentifier:"Color")
precondition(editor.fillMenu.visibleRect.height>=30)
editor.fillMenu.selectItem(at:1);editor.fillChanged()
precondition(editor.options.fillStyle == .gradient && editor.directionMenu.isEnabled && !editor.gradientMenu.isHidden && editor.colorWell.isHidden)
precondition(editor.gradientMenu.numberOfItems==7 && editor.directionMenu.numberOfItems==8)
editor.gradientMenu.selectItem(at:2);editor.gradientChanged()
editor.directionMenu.selectItem(at:4);editor.directionChanged()
precondition(editor.options.gradientPreset==2 && editor.options.gradientDirection == .upRight)
precondition(editor.renderer!.hasPhoto==false)
_ = try editor.renderer!.verifiedPNG(editor.options)
try snapshot("gradient-controls")

for well in editor.gradientColorWells { precondition(well.visibleRect.height>=31) }
let aurora=editor.options.gradientColors.map { hexFromColor($0) }
editor.gradientColorWells[0].color=try colorFromHex("#D96512")
precondition(editor.gradientColorWells[0].sendAction(editor.gradientColorWells[0].action,to:editor.gradientColorWells[0].target))
precondition(editor.options.usesCustomGradient && editor.gradientMenu.titleOfSelectedItem=="Custom colors")
precondition(editor.options.gradientColors.map{hexFromColor($0)} == ["#D96512",aurora[1],aurora[2]])
for (index,hex) in ["#D96512","#9C296D","#173B57"].enumerated() {
 editor.gradientColorWells[index].color=try colorFromHex(hex)
 _=editor.gradientColorWells[index].sendAction(editor.gradientColorWells[index].action,to:editor.gradientColorWells[index].target)
}
let custom=editor.options.gradientColors.map { hexFromColor($0) }
precondition(custom==["#D96512","#9C296D","#173B57"])
precondition(editor.options.gradientDirection == .upRight)
_ = try editor.renderer!.verifiedPNG(editor.options)
try snapshot("custom-gradient-controls")
editor.gradientMenu.selectItem(at:1);editor.gradientChanged()
precondition(!editor.options.usesCustomGradient)
precondition(editor.gradientColorWells.map { hexFromColor($0.color) } == GradientPalette.presets[1].hex)
editor.gradientMenu.selectItem(at:6);editor.gradientChanged()
precondition(editor.options.gradientColors.map { hexFromColor($0) }==custom)
editor.fillMenu.selectItem(at:0);editor.fillChanged()
precondition(editor.gradientColorWells.allSatisfy { $0.isHidden })
editor.fillMenu.selectItem(at:1);editor.fillChanged()
precondition(editor.options.usesCustomGradient && editor.options.gradientColors.map { hexFromColor($0) }==custom)
precondition(editor.gradientColorWells.allSatisfy { !$0.isHidden })
print("PASS: three native color pickers, automatic custom selection, visible controls, retained custom colors across presets and solid fill, exact URL export.")

editor.fillMenu.selectItem(at:0);editor.fillChanged()
precondition(editor.options.fillStyle == .solid && !editor.directionMenu.isEnabled && !editor.colorWell.isHidden)
print("PASS: six gradients, eight direction labels, live swatch and gradient mode without a photo.")
window.orderOut(nil)
