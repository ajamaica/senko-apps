import Foundation
import CoreGraphics

struct ImagesVectorPath: Decodable, Sendable, Identifiable {
    let name: String
    let label: String
    let kind: String
    let layer: UInt64?
    var path: Geometry
    var id: String { name }
    var target: [String:ImagesJSON] {
        var params: [String:ImagesJSON] = ["name":.string(name)]
        if let layer { params["layer"] = .number(Double(layer)) }
        return params
    }
    struct Knot: Codable, Sendable {
        var anchor: [Double]
        var inside: [Double]
        var outside: [Double]
        var smooth: Bool
        enum CodingKeys: String, CodingKey { case anchor, inside = "in", outside = "out", smooth }
        static func point(_ values:[Double]) -> CGPoint { CGPoint(x:values.first ?? 0,y:values.dropFirst().first ?? 0) }
    }
    struct Subpath: Codable, Sendable { var closed: Bool; var op: String; var knots: [Knot] }
    struct Geometry: Codable, Sendable {
        var subpaths: [Subpath] = []
        var fillRule = "nonzero"
        var inverted = false
        func json() throws -> ImagesJSON { try JSONDecoder().decode(ImagesJSON.self,from:JSONEncoder().encode(self)) }
    }
    static var work: Self { Self(name:"work",label:"Work Path",kind:"work",layer:nil,path:Geometry()) }
    struct Hit: Equatable, Sendable { let subpath: Int; let knot: Int; let handle: String }
    func hit(_ point:CGPoint,radius:CGFloat,selected:Hit?) -> Hit? {
        var best: (CGFloat,Hit)?
        for (s,subpath) in path.subpaths.enumerated() {
            for (k,knot) in subpath.knots.enumerated() {
                var candidates = [("anchor",knot.anchor)]
                if selected?.subpath == s,selected?.knot == k { candidates += [("in",knot.inside),("out",knot.outside)] }
                for (handle,values) in candidates {
                    let p = Knot.point(values),distance = hypot(p.x-point.x,p.y-point.y)
                    if distance <= radius,best == nil || distance < best!.0 { best = (distance,Hit(subpath:s,knot:k,handle:handle)) }
                }
            }
        }
        return best?.1
    }
}

struct ImagesTransformTarget: Decodable, Sendable, Identifiable {
    let key: String
    let label: String
    let kind: String
    let layer: UInt64?
    let index: Int?
    let bounds: [Double]
    var id: String { key }
    var rect: CGRect {
        guard bounds.count == 4 else { return .zero }
        return CGRect(x:bounds[0],y:bounds[1],width:max(1,bounds[2]-bounds[0]),height:max(1,bounds[3]-bounds[1]))
    }
    var target: [String:ImagesJSON] {
        var params: [String:ImagesJSON] = ["target":.string(kind)]
        if let layer { params["layer"] = .number(Double(layer)) }
        if let index { params["target"] = .object(["channel":.number(Double(index))]) }
        return params
    }
    static func matrix(dx:Double,dy:Double,sx:Double,sy:Double,angle:Double,pivot:CGPoint) -> [Double] {
        let r = angle * .pi / 180,a = cos(r)*sx,b = sin(r)*sx,c = -sin(r)*sy,d = cos(r)*sy
        return [a,b,c,d,Double(pivot.x)+dx-a*Double(pivot.x)-c*Double(pivot.y),Double(pivot.y)+dy-b*Double(pivot.x)-d*Double(pivot.y)]
    }
}
