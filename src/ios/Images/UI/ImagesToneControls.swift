import SwiftUI

/// Local adjustment drafts become one native command when the user taps Apply.
struct ImagesToneControls: View {
    let kind: String
    let mode: String
    @Binding var parameters: [String: ImagesJSON]
    /// The channel ("" is all of them) and the curve point being edited; the caller keeps them, as it keeps `parameters`.
    @Binding var channel: String
    @Binding var selectedPoint: Int
    @State private var dragging: Int?
    private var channels: [String] {
        let mode = mode.lowercased()
        if mode.contains("cmyk") { return ["", "cyan", "magenta", "yellow", "black"] }
        if mode.contains("lab") { return ["", "a", "b"] }
        if mode.contains("gray") { return [""] }
        return ["", "red", "green", "blue"]
    }
    private var curveKey: String { channel.isEmpty ? "points" : channel }
    private var points: [[Double]] {
        guard case .array(let rows) = parameters[curveKey] else { return [[0,0], [255,255]] }
        let parsed = rows.compactMap { row -> [Double]? in
            guard case .array(let pair) = row, pair.count == 2,
                  case .number(let x) = pair[0], case .number(let y) = pair[1] else { return nil }
            return [x,y]
        }
        return parsed.count >= 2 ? parsed : [[0,0], [255,255]]
    }
    var body: some View {
        VStack(alignment: .leading, spacing: SenkoSpace.s12) {
            ImagesPickerRow(selection:Binding(get:{ channel }, set:{ channel = $0; selectedPoint = 0; dragging = nil })) {
                ForEach(channels, id:\.self) { channelName($0).tag($0) }
            } label: { Label("Channel", systemImage:"circle.lefthalf.filled") }
            if kind == "curves" {
                graph
                ImagesPickerRow(selection:$selectedPoint, id:"images.tone.point") {
                    ForEach(points.indices, id:\.self) { Text("\(Int(points[$0][0])) → \(Int(points[$0][1]))").tag($0) }
                } label: { Label("Control point", systemImage:"smallcircle.filled.circle") }
                number("Input", value:pointBinding(0), range:inputRange)
                number("Output", value:pointBinding(1), range:0...255)
                HStack(spacing: SenkoSpace.s8) {
                    Button("Add point", systemImage:"plus", action:addPoint).disabled(points.count >= 19)
                    Button("Remove point", systemImage:"minus") {
                        var next = points; next.remove(at:selectedPoint); write(next); selectedPoint = max(0,selectedPoint-1)
                    }.disabled(points.count <= 2 || selectedPoint >= points.count)
                }
            } else {
                number("Input black", value:level("inBlack",fallback:0), range:0...253)
                number("Gamma", value:level("gamma",fallback:1), range:0.01...9.99)
                number("Input white", value:level("inWhite",fallback:255), range:2...255)
                number("Output black", value:level("outBlack",fallback:0), range:0...255)
                number("Output white", value:level("outWhite",fallback:255), range:0...255)
            }
            Button("Reset channel", systemImage:"arrow.counterclockwise") {
                if kind == "curves" { write([[0,0],[255,255]]); selectedPoint = 0 }
                else {
                    let defaults: [String:ImagesJSON] = ["inBlack":.number(0),"gamma":.number(1),"inWhite":.number(255),"outBlack":.number(0),"outWhite":.number(255)]
                    if channel.isEmpty { parameters.merge(defaults) { _, value in value } }
                    else { parameters[channel] = .object(defaults) }
                }
            }
        }.buttonStyle(.senkoTool)
    }
    /// The curve chart's height where `room` of the form shows: drags on the chart move its points, so in a short panel it
    /// leaves a row's height, beside its own margins, to scroll by.
    static func chartHeight(room: CGFloat) -> CGFloat {
        min(220, max(SenkoControl.hitArea * 2, room - SenkoControl.hitArea - SenkoSpace.s8 * 2))
    }
    private var graph: some View {
        GeometryReader { geometry in
            let extent = geometry.size
            ZStack {
                Path { path in
                    for i in 0...4 {
                        let f = CGFloat(i)/4
                        path.move(to:CGPoint(x:extent.width*f,y:0)); path.addLine(to:CGPoint(x:extent.width*f,y:extent.height))
                        path.move(to:CGPoint(x:0,y:extent.height*f)); path.addLine(to:CGPoint(x:extent.width,y:extent.height*f))
                    }
                // style: exception (Document and canvas content: the curve chart's grid)
                }.stroke(SenkoColor.secondary.opacity(0.2),lineWidth:1)
                Path { path in
                    for (index,point) in ImagesCurveGraph.samples(points).enumerated() {
                        let position = CGPoint(x:CGFloat(point[0])/255*extent.width,y:(1-CGFloat(point[1])/255)*extent.height)
                        if index == 0 { path.move(to:position) } else { path.addLine(to:position) }
                    }
                // style: exception (Document and canvas content: the tone curve itself, drawn on its chart)
                }.stroke(SenkoColor.ember,lineWidth:2)
                ForEach(points.indices,id:\.self) { index in
                    Circle().fill(index == selectedPoint ? SenkoColor.ember : SenkoColor.ink)
                        .frame(width:12,height:12)
                        .position(x:CGFloat(points[index][0])/255*extent.width,y:(1-CGFloat(points[index][1])/255)*extent.height)
                }
            }.contentShape(Rectangle()).gesture(DragGesture(minimumDistance:0).onChanged { event in
                let x = min(255,max(0,Double(event.location.x/extent.width)*255))
                let y = min(255,max(0,Double(1-event.location.y/extent.height)*255))
                if dragging == nil {
                    let index = points.indices.min(by:{ hypot(points[$0][0]-x,points[$0][1]-y) < hypot(points[$1][0]-x,points[$1][1]-y) }) ?? 0
                    dragging = index; selectedPoint = index
                }
                var next = points
                guard next.indices.contains(selectedPoint) else { return }
                next[selectedPoint] = [min(inputRange.upperBound,max(inputRange.lowerBound,x)),y]; write(next)
            }.onEnded { _ in dragging = nil })
            .accessibilityElement(children:.ignore).accessibilityLabel("Curve control points")
            .accessibilityHint("Use the control point picker and Input and Output sliders to edit the curve.")
        }
        .containerRelativeFrame(.vertical) { room, _ in Self.chartHeight(room: room) }
        .keepsLeftToRight().padding(8).background(SenkoColor.surface) // a chart: input runs left to right
    }
    private var inputRange: ClosedRange<Double> {
        let p = points, index = min(selectedPoint,points.count-1)
        let low = index == 0 ? 0 : min(255,p[index-1][0]+1)
        let high = index == p.count-1 ? 255 : max(low,p[index+1][0]-1)
        return low...high
    }
    private func write(_ rows: [[Double]]) { parameters[curveKey] = .array(rows.map { .array($0.map(ImagesJSON.number)) }) }
    private func pointBinding(_ coordinate: Int) -> Binding<Double> {
        Binding(get:{ points[min(selectedPoint,points.count-1)][coordinate] },set:{ value in
            var next = points; next[min(selectedPoint,next.count-1)][coordinate] = value; write(next)
        })
    }
    private func addPoint() {
        var next = points
        guard let interval = (0..<next.count-1).max(by:{ next[$0+1][0]-next[$0][0] < next[$1+1][0]-next[$1][0] }), next[interval+1][0]-next[interval][0] >= 2 else { return }
        let point = [(next[interval][0]+next[interval+1][0])/2,(next[interval][1]+next[interval+1][1])/2]
        next.insert(point,at:interval+1); write(next); selectedPoint = interval+1
    }
    private func level(_ key: String, fallback: Double) -> Binding<Double> {
        Binding(get:{
            let value: ImagesJSON?
            if channel.isEmpty { value = parameters[key] }
            else if case .object(let group) = parameters[channel] { value = group[key] }
            else { value = nil }
            if case .number(let number) = value { return number }; return fallback
        },set:{ value in
            if channel.isEmpty { parameters[key] = .number(value) }
            else {
                var group: [String:ImagesJSON] = [:]
                if case .object(let current) = parameters[channel] { group = current }
                group[key] = .number(value); parameters[channel] = .object(group)
            }
        })
    }
    /// The channel as people read it: the catalog's colour names; Lab's "a" and "b" are the letters themselves.
    private func channelName(_ channel: String) -> Text {
        if channel.isEmpty { return mode.lowercased().contains("lab") ? Text("Lightness") : Text("Composite") }
        if channel.count == 1 { return Text(verbatim: channel.uppercased()) }
        return Text(LocalizedStringKey(channel.capitalized))
    }
    private func number(_ label: LocalizedStringKey, value: Binding<Double>, range: ClosedRange<Double>) -> some View {
        let format = { (v: Double) in v.formatted(.number.precision(.fractionLength(0...2))) }
        return Group {
            if range.upperBound > range.lowerBound {
                SenkoSliderRow(label, value: value, in: range, format: format).withTextRole(.headline, plain: true)
            } else {
                HStack {
                    Text(label).senkoType(.headline, plain: true)
                    Spacer()
                    Text(verbatim: format(value.wrappedValue)).senkoType(.headline, plain: true).monospacedDigit()
                }
            }
        }
    }
}

/// PhotoCraft's natural cubic curve, sampled from the same 4096-entry LUT.
/// Port of photocraft-compose::adjust::curve_lut (v0.7.0, MIT OR Apache-2.0).
enum ImagesCurveGraph {
    static func samples(_ points: [[Double]]) -> [[Double]] {
        let table = lut(points)
        return (0...256).map { index in
            let k = index * 4095 / 256
            return [Double(k)/4095*255,Double(table[k])*255]
        }
    }
    static func lut(_ points: [[Double]]) -> [Float] {
        let sorted = points.filter { $0.count == 2 && $0.allSatisfy(\.isFinite) }
            .map { [Float($0[0]/255),Float($0[1]/255)] }.sorted { $0[0] < $1[0] }
        var p: [[Float]] = []
        for point in sorted where p.last.map({ abs($0[0]-point[0]) >= 0.000001 }) ?? true { p.append(point) }
        guard p.count >= 2 else { return (0..<4096).map { Float($0)/4095 } }
        let n = p.count
        var second = [Double](repeating:0,count:n),c = second,d = second
        if n > 2 {
            for i in 1..<(n-1) {
                let h0 = Double(p[i][0])-Double(p[i-1][0]),h1 = Double(p[i+1][0])-Double(p[i][0])
                let a = h0/6,denom = (h0+h1)/3-a*c[i-1]
                let rhs = (Double(p[i+1][1])-Double(p[i][1]))/h1-(Double(p[i][1])-Double(p[i-1][1]))/h0
                c[i] = h1/6/denom; d[i] = (rhs-a*d[i-1])/denom
            }
            for i in stride(from:n-2,through:1,by:-1) { second[i] = d[i]-c[i]*second[i+1] }
        }
        return (0..<4096).map { k in
            let x = Float(k)/4095
            if x <= p[0][0] { return min(1,max(0,p[0][1])) }
            if x >= p[n-1][0] { return min(1,max(0,p[n-1][1])) }
            let i = (0..<(n-1)).first { x <= p[$0+1][0] } ?? n-2
            let h = Double(p[i+1][0])-Double(p[i][0])
            let a = (Double(p[i+1][0])-Double(x))/h,b = (Double(x)-Double(p[i][0]))/h
            let y = a*Double(p[i][1])+b*Double(p[i+1][1])+((a*a*a-a)*second[i]+(b*b*b-b)*second[i+1])*h*h/6
            return min(1,max(0,Float(y)))
        }
    }
}
