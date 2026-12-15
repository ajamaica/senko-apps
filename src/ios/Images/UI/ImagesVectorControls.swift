import SwiftUI

struct ImagesPathControls: View {
    @Bindable var model: ImagesEditorModel
    @State private var savedName = ""
    var body: some View {
        VStack(alignment:.leading,spacing:12) {
            Text("Tap to add anchors. Drag an anchor or its handles to reshape the path. Drag a new point to make a curve.")
                .senkoType(.footnote).foregroundStyle(SenkoColor.secondary).fixedSize(horizontal:false,vertical:true)
            HStack {
                Label("Path", systemImage:"point.topleft.down.to.point.bottomright.curvepath")
                Spacer(minLength:8)
                Picker("Path",selection:$model.pathName) {
                    if model.snapshot.document?.vectorPaths?.contains(where:{$0.name == "work"}) != true { Text("Work Path").tag("work") }
                    ForEach(model.snapshot.document?.vectorPaths ?? []) { path in Text(path.label).tag(path.name) }
                }.labelsHidden().onChange(of:model.pathName) { model.selectedKnot = nil; model.anchorVersion = nil }
            }.frame(minHeight:44)
            HStack(spacing:8) {
                Button("New work path", systemImage:"plus") { Task { model.pathName = "work";model.selectedKnot = nil;await model.replacePath(.work) } }
                Button("Anchor at center", systemImage:"plus.viewfinder") {
                    let point = CGPoint(x:Double(model.snapshot.width)/2,y:Double(model.snapshot.height)/2)
                    Task {await model.pathGesture(from:point,to:point,path:model.vectorPath,hit:nil,expected:model.snapshot.version)}
                }.accessibilityLabel("Add anchor at center")
            }
            if !model.vectorPath.path.subpaths.isEmpty {
                Button(model.vectorPath.path.subpaths.last?.closed == true ? "Open contour" : "Close contour",
                       systemImage:model.vectorPath.path.subpaths.last?.closed == true ? "point.topleft.down.to.point.bottomright.curvepath" : "point.topleft.down.to.point.bottomright.filled.curvepath") {
                    Task {
                        var path = model.vectorPath; let i = path.path.subpaths.count-1
                        path.path.subpaths[i].closed.toggle();await model.replacePath(path)
                    }
                }
                section("Anchors")
                LazyVStack(alignment:.leading,spacing:2) {
                    ForEach(model.vectorPath.path.subpaths.indices,id:\.self) { s in
                        ForEach(model.vectorPath.path.subpaths[s].knots.indices,id:\.self) { k in
                            let selected = model.selectedKnot?.subpath == s && model.selectedKnot?.knot == k
                            Button { model.selectKnot(.init(subpath:s,knot:k,handle:"anchor")) } label: {
                                // The anchor being edited: ember on its tone fill.
                                Label("Contour \(s+1), anchor \(k+1)", systemImage:"smallcircle.filled.circle").senkoType(.body)
                                    .foregroundStyle(selected ? SenkoColor.ember : SenkoColor.ink)
                                    .padding(.horizontal,SenkoSpace.s12).frame(maxWidth:.infinity,minHeight:44,alignment:.leading)
                                    .background(selected ? SenkoColor.ember.opacity(SenkoOpacity.toneFill) : .clear,
                                                in:RoundedRectangle(cornerRadius:SenkoRadius.md))
                                    .contentShape(Rectangle())
                            }
                                .buttonStyle(.plain)
                                .accessibilityAddTraits(selected ? .isSelected : [])
                                .accessibilityIdentifier("images.path.anchor.\(s).\(k)")
                        }
                    }
                }
                if model.selectedKnot != nil {
                    HStack(spacing:8) {
                        coordinate("X (px)",$model.anchorX,label:"Anchor X")
                        coordinate("Y (px)",$model.anchorY,label:"Anchor Y")
                    }
                    Button("Move anchor", systemImage:"arrow.up.and.down.and.arrow.left.and.right") { Task { await model.moveAnchor() } }
                        .disabled(model.anchorVersion != model.snapshot.version)
                    HStack(spacing:8) {
                        Button("Corner", systemImage:"chevron.up") { Task { await model.editAnchor("corner") } }
                        Button("Smooth", systemImage:"point.topleft.down.curvedto.point.bottomright.up") { Task { await model.editAnchor("smooth") } }
                    }
                    HStack(spacing:8) {
                        Button("Insert after", systemImage:"plus.circle") { Task { await model.editAnchor("path.addAnchor") } }
                            .accessibilityLabel("Insert anchor after")
                        Button("Delete anchor", systemImage:"trash", role:.destructive) { Task { await model.editAnchor("path.deleteAnchor") } }
                    }
                }
                section("Use the path")
                HStack(spacing:8) {
                    action("Make selection","path.toSelection",symbol:"rectangle.dashed")
                    action("Fill path","path.fill",["color":.string(model.colorHex)],symbol:"drop.fill")
                }
                HStack(spacing:8) {
                    action("Stroke path","path.stroke",["color":.string(model.colorHex),"size":.number(model.brushSize),"hardness":.number(model.brushHardness),"opacity":.number(model.brushOpacity*100)],symbol:"scribble")
                    Button("Create shape layer", systemImage:"square.on.circle") { Task { await model.createPathShape() } }
                }
                section("Save")
                HStack(spacing:8) {
                    SenkoField("Saved path name", showsLabel: false) { TextField("Saved path name",text:$savedName) }
                    Button("Save path", systemImage:"square.and.arrow.down") { Task { await model.savePath(savedName) } }
                        .fixedSize().disabled(savedName.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
                }
            }
        }.buttonStyle(.senkoTool)
    }
    private func action(_ label:LocalizedStringKey,_ command:String,_ extra:[String:ImagesJSON] = [:],symbol:String) -> some View {
        Button(label, systemImage:symbol) { Task { await model.run(command,model.vectorPath.target.merging(extra,uniquingKeysWith:{$1})) } }
    }
    private func section(_ title:LocalizedStringKey) -> some View {
        Text(title).senkoType(.footnote, emphasis: true).foregroundStyle(SenkoColor.secondary).padding(.top,SenkoSpace.s4).accessibilityAddTraits(.isHeader)
    }
    private func coordinate(_ title:LocalizedStringKey,_ value:Binding<String>,label:LocalizedStringKey) -> some View {
        SenkoField(title) {
            TextField(title,text:value).keyboardType(.numbersAndPunctuation).keepsLeftToRight().monospacedDigit().accessibilityLabel(label)
        }
    }
}

struct ImagesEditingOverlay: View {
    let model: ImagesEditorModel
    let scale: CGFloat
    let origin: CGPoint
    var body: some View {
        Canvas { context,_ in
            func screen(_ p:CGPoint) -> CGPoint { CGPoint(x:origin.x+p.x*scale,y:origin.y+p.y*scale) }
            if model.selectedTool == .paths {
                for (s,subpath) in model.vectorPath.path.subpaths.enumerated() {
                    var line = Path()
                    if let first = subpath.knots.first { line.move(to:screen(ImagesVectorPath.Knot.point(first.anchor))) }
                    var pairs = Array(zip(subpath.knots,subpath.knots.dropFirst()))
                    if subpath.closed,let first = subpath.knots.first,let last = subpath.knots.last { pairs.append((last,first)) }
                    for (a,b) in pairs { line.addCurve(to:screen(ImagesVectorPath.Knot.point(b.anchor)),control1:screen(ImagesVectorPath.Knot.point(a.outside)),control2:screen(ImagesVectorPath.Knot.point(b.inside))) }
                    // style: exception (Document and canvas content: the path's white halo and ember stroke, drawn over the image)
                    context.stroke(line,with:.color(.white),lineWidth:4);context.stroke(line,with:.color(SenkoColor.ember),lineWidth:2)
                    for (k,knot) in subpath.knots.enumerated() {
                        let anchor = screen(ImagesVectorPath.Knot.point(knot.anchor))
                        if model.selectedKnot?.subpath == s,model.selectedKnot?.knot == k {
                            for values in [knot.inside,knot.outside] {
                                let handle = screen(ImagesVectorPath.Knot.point(values));var line = Path();line.move(to:anchor);line.addLine(to:handle)
                                // style: exception (Document and canvas content: an anchor's handle line, drawn over the image)
                                context.stroke(line,with:.color(SenkoColor.ember),lineWidth:1)
                                context.fill(Path(ellipseIn:CGRect(x:handle.x-5,y:handle.y-5,width:10,height:10)),with:.color(SenkoColor.ember))
                            }
                        }
                        context.fill(Path(CGRect(x:anchor.x-6,y:anchor.y-6,width:12,height:12)),with:.color(SenkoColor.ember))
                    }
                }
            }
        }.allowsHitTesting(false).accessibilityHidden(true)
    }
}
