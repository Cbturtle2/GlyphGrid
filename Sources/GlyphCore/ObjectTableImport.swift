import Foundation
import GlyphCompression

/// Imports JSON object tables from diagram files and snippet packages.
/// The result pairs editable geometry with notes about any approximations.
public struct ObjectTableImport {
    public let project: Project
    public let notes: [String]
    public static let extensions = ["monojson","monopic","monosnippet"]

    public static func read(_ url: URL) throws -> ObjectTableImport {
        let input = url.pathExtension.lowercased() == "monosnippet" ?
            url.appendingPathComponent("snippet-content.json") : url
        return try decode(Data(contentsOf:input,options:.mappedIfSafe))
    }
    public static func decode(_ input: Data) throws -> ObjectTableImport {
        let header = Data([0xff,0x4d,0x4f,0x4e,0x4f,0x50,0x49,0x43])
        guard input.count < 80_000_000 else { throw ProjectError.invalid("The diagram must be smaller than 80 MB.") }
        let data = input.starts(with:header) ? try gunzip(input.dropFirst(9)) : input
        guard let root = try JSONSerialization.jsonObject(with:data) as? [String:Any],
              let objects = root["objects"] as? [String:[String:Any]], objects.count <= 150_000,
              let version = (root["header"] as? [String:Any])?["v"] as? Int, (1...2).contains(version) else {
            throw ProjectError.invalid("Unsupported diagram format. Try a .monojson copy or import the diagram as text.")
        }
        return try Converter(objects).make()
    }
}

private func gunzip(_ data: Data) throws -> Data {
    let bad = ProjectError.invalid("The compressed diagram is incomplete, invalid, or exceeds 80 MB when opened.")
    var strm = z_stream()
    guard inflateInit2_(&strm,31,ZLIB_VERSION,Int32(MemoryLayout<z_stream>.size)) == Z_OK else { throw bad }
    defer { inflateEnd(&strm) }
    return try data.withUnsafeBytes { raw in
        guard let ptr = raw.bindMemory(to:UInt8.self).baseAddress else { throw bad }
        strm.next_in = UnsafeMutablePointer(mutating:ptr)
        strm.avail_in = UInt32(raw.count)
        var result = Data(), chunk = [UInt8](repeating:0,count:65_536)
        repeat {
            let status = chunk.withUnsafeMutableBytes { buf -> Int32 in
                strm.next_out = buf.bindMemory(to:UInt8.self).baseAddress
                strm.avail_out = 65_536
                return inflate(&strm,Z_NO_FLUSH)
            }
            guard [Z_OK,Z_STREAM_END].contains(status) else { throw bad }
            result.append(contentsOf:chunk.prefix(65_536-Int(strm.avail_out)))
            guard result.count <= 80_000_000 else { throw bad }
            if status == Z_STREAM_END { return result }
        } while true
    }
}

private final class Converter {
    typealias Obj = [String:Any]
    let objects: [String:Obj]
    var notes = Set<String>()
    var p = Project()
    var seen = Set<String>()
    var deferred: [(String,Obj,Cell,UUID?)] = []
    var byPosition: [String:(UUID,Side,Double,UUID?)] = [:]
    var shapePositions: [String:(UUID,Double,Double)] = [:]
    var fixedPlacements: [UUID:String] = [:]
    var linePositions: [String:(UUID,Double)] = [:]
    init(_ objects: [String:Obj]) { self.objects = objects }
    func obj(_ ref: Any?) -> Obj { (ref as? String).flatMap { objects[$0] } ?? [:] }
    func point(_ raw: Any?) -> Cell {
        guard let s = raw as? String else { return .zero }
        let nums = s.split(separator:",").map { Int($0) }
        guard nums.count == 2, let x = nums[0], let y = nums[1],
              (-1_000_000...1_000_000).contains(x), (-1_000_000...1_000_000).contains(y) else { return .zero }
        return Cell(x,y)
    }
    func glyph(_ value: Any?,fallback: String = "") -> String {
        guard let s = value as? String, let c = normalizedText(s).first, c != "\n" else { return fallback }
        return String(c)
    }
    func id(_ name: String) -> UUID {
        // Preserve object identity across repeated conversions of the same document.
        let a = name.utf8.reduce(UInt64(0xcbf29ce484222325)) { ($0 ^ UInt64($1)) &* 0x100000001b3 }
        return UUID(uuidString:String(format:"676c7970-6867-4272-%04llx-%012llx",(a>>48)&0xffff,a&0xffffffffffff))!
    }
    func make() throws -> ObjectTableImport {
        let refs = Set(objects.values.flatMap { $0["subshape_refs"] as? [String] ?? [] })
        let docCanvases = objects.values.first { $0["type_id"] as? Int == 0 }?["canvas_refs"] as? [String]
        let roots = docCanvases ?? objects.keys.sorted().filter { !refs.contains($0) && objects[$0]?["shape_type"] != nil }
        guard !roots.isEmpty else { throw ProjectError.invalid("No canvas or snippet was found in this file.") }
        for ref in roots.reversed() { try visit(ref,parent:nil,translation:.zero,depth:0) }
        var didPlace = Set<UUID>()
        func position(_ id: UUID, _ trail: Set<UUID> = []) {
            guard !didPlace.contains(id), !trail.contains(id), trail.count < 60,
                  let ref = fixedPlacements[id], let (shape,x,y) = shapePositions[ref], shape != id else { return }
            position(shape,trail.union([id]))
            guard let b = p.element(shape)?.box else { return }
            didPlace.insert(id)
            let q = b.origin + Cell(Int((x*Double(b.width-1)).rounded()),Int((y*Double(b.height-1)).rounded()))
            p.update(id) { $0.box.origin = $0.box.origin + q }
        }
        for id in fixedPlacements.keys { position(id) }
        let lines = Dictionary(uniqueKeysWithValues:deferred.map { ref,o,origin,parent in (id(ref),line(ref,o,origin,parent)) })
        p.elements = p.elements.compactMap { e in e.kind == .line ? lines[e.id] ?? e : e }
        for (id,ref) in fixedPlacements where !didPlace.contains(id) {
            if let (line,fraction) = linePositions[ref], var e = p.element(line) {
                e.labelPosition = fraction; e.labelOffset = .zero
                let q = p.lineLabel(e)
                p.update(id) { $0.box.origin = $0.box.origin + q }
                didPlace.insert(id)
            }
        }
        if !fixedPlacements.isEmpty {
            notes.insert(didPlace.count == fixedPlacements.count ?
                "Some relative placements were converted to fixed layer positions." :
                "Some relative placements could not be resolved exactly.")
        }
        if p.elements.isEmpty { notes.insert("The imported canvas was empty.") }
        try p.validate()
        return ObjectTableImport(project:p,notes:notes.sorted())
    }
    func visit(_ ref: String,parent: UUID?,translation: Cell,depth: Int) throws {
        guard depth < 60, p.elements.count < 10_000, seen.insert(ref).inserted else {
            throw ProjectError.invalid("The imported document has a circular reference or exceeds the layer limit.")
        }
        guard let o = objects[ref], let type = o["type_id"] as? Int else {
            notes.insert("One or more missing layers were skipped."); return
        }
        let origin = point(o["origin"])+translation
        let children = o["subshape_refs"] as? [String] ?? []
        let name = o["name"] as? String
        var next = parent
        switch type {
        case 1: break
        case 3:
            var e = Element(.group,Box(origin.x,origin.y,1,1),name:name)
            e.id = id(ref); e.parent = parent; flags(&e,o)
            p.elements.append(e); next = e.id
        case 5:
            for key in o["position_refs"] as? [String] ?? [] {
                let q = obj(key)
                if q["type_id"] as? Int == 24 {
                    linePositions[key] = (id(ref),max(0,min(1,q["line_pt_rel"] as? Double ?? 0.5)))
                }
            }
            var e = Element(.line,Box(origin.x,origin.y,1,1),name:name); e.id = id(ref)
            p.elements.append(e); deferred.append((ref,o,origin,parent))
        case 20,21,28:
            var e = shape(ref,o,origin,parent); anchors(&e,o,ref:ref); p.elements.append(e); next = parent
        default:
            if let img = (o["image_data"] ?? o["image"]) as? String, let data = Data(base64Encoded:img), data.count <= 24_000_000 {
                let dims = point(o["frame_size"])
                var e = Element(.image,Box(origin.x,origin.y,max(1,min(dims.x,4096)),max(1,min(dims.y,4096))),name:name)
                e.id = id(ref); e.parent = parent; e.image = data; flags(&e,o)
                p.elements.append(e)
            } else {
                notes.insert("Skipped an unsupported layer (type \(type)).")
            }
        }
        for child in children.reversed() { try visit(child,parent:next,translation:origin,depth:depth+1) }
    }
    func flags(_ e: inout Element,_ o: Obj) {
        e.hidden = o["hidden"] as? Bool ?? false; e.locked = o["locked"] as? Bool ?? false
    }
    func shape(_ ref: String,_ o: Obj,_ origin: Cell,_ parent: UUID?) -> Element {
        let type = o["type_id"] as? Int ?? 20
        let model = obj(o["model_text"] ?? o["model_text_ref"])
        let hasText = model["enabled"] as? Bool == true
        let fig = (model["letter_font_name"] as? String)?.trimmingCharacters(in:.whitespaces)
        let hasBorder = o["rectangular_border_enabled"] as? Bool == true
        let kind: Kind = type == 21 ? .diamond : type == 28 ? .ellipse :
            fig != nil && hasText ? .banner : hasBorder ? .rectangle : hasText ? .text : .surface
        let radius = min(1024,max(0,o["radius"] as? Int ?? 0))
        let size = type == 21 ? Cell(2*radius+1,2*radius+1) : point(o["frame_size"])
        let w = max(1,min(4096,size.x)), h = max(1,min(4096,size.y))
        let anchorRef = (o["frame_anchor_ref"] ?? o["anchor_point"]) as? String
        let anchored = obj(anchorRef)
        var base = origin + point(anchored["point"]) + point(o["frame_offset"])
        let frameCorner = o["frame_corner"] as? Int ?? (type == 21 ? 5 : 1)
        if (1...9).contains(frameCorner) {
            base = base-Cell(((frameCorner-1)%3)*(w-1)/2,((frameCorner-1)/3)*(h-1)/2)
        }
        if anchored["point"] == nil, let anchorRef { fixedPlacements[id(ref)] = anchorRef }
        var e = Element(kind,Box(base.x,base.y,w,h),name:o["name"] as? String)
        e.id = id(ref); e.parent = parent; flags(&e,o)
        e.style.border = hasBorder ? border(o["rectangular_border"] as? Int ?? 4) : .none
        if o["background_enabled"] as? Bool == true {
            switch o["background_type"] as? Int ?? 2 {
            case 2: e.style.opaque = true
            case 3: e.style.fill = glyph(o["background_tixel"],fallback:"░")
            case 4: e.style.fill = "█"
            default: break
            }
        }
        if o["shadow_enabled"] as? Bool == true {
            e.style.shadow = glyph(o["shadow_tixel"],fallback:"░"); e.style.shadowOffset = point(o["shadow_offset"])
        }
        if o["border_dash"] as? Bool == true {
            applyDash(&e.style,o["border_dash_enabled"])
        }
        if hasText {
            e.text = model["text"] as? String ?? ""
            e.style.horizontal = select([.left,.center,.right],model["alignment"],default:.left)
            e.style.vertical = select([.top,.center,.bottom],model["position"],default:.top)
            e.style.sweep = select([.across,.reverse,.down,.up],model["sweep"],default:.across)
            e.style.padding = min(256,max(0,model["inset_left"] as? Int ?? 0))
            if let fig {
                let separator = fig.components(separatedBy:" - ")
                let fonts = [fig,separator.reversed().joined(separator:" "),separator.last ?? fig]
                if let found = Figlet.builtins.first(where:{font in fonts.contains(where:{ $0.caseInsensitiveCompare(font) == .orderedSame })}) { e.style.font = found }
                else { notes.insert("Used Standard for missing FIGlet font “\(fig)”.") }
            }
        }
        e.marks = marks(o["content_tixels"],offset:point(o["content_offset"]))
        e.marks += marks(o["border_tixels"],offset:.zero)
        let names = ["border_tixel_tl","border_tixel_tr","border_tixel_bl","border_tixel_br"]
        let corners = [Cell.zero,Cell(w-1,0),Cell(0,h-1),Cell(w-1,h-1)]
        for (name,c) in zip(names,corners) { if let raw = o[name] as? String, !raw.isEmpty { e.marks.append(Mark(c,glyph(raw))) } }
        for (name,count,shift,axis) in [("border_tixel_ts",w,Cell.zero,Cell(1,0)),
                                       ("border_tixel_bs",w,Cell(0,h-1),Cell(1,0)),
                                       ("border_tixel_ls",h,Cell.zero,Cell(0,1)),
                                       ("border_tixel_rs",h,Cell(w-1,0),Cell(0,1))] {
            if let raw = o[name] as? String, !raw.isEmpty && count > 2 {
                for i in 1..<(count-1) { e.marks.append(Mark(shift+Cell(axis.x*i,axis.y*i),glyph(raw))) }
            }
        }
        return e
    }
    func marks(_ ref: Any?,offset: Cell) -> [Mark] {
        guard let t = obj(ref)["tixels"] as? Obj,
              let pts = t["text_points"] as? [String], let text = t["text_content"] as? [String] else { return [] }
        return zip(pts.prefix(500_000),text).map { Mark(point($0)+offset,glyph($1)) }
    }
    func anchors(_ e: inout Element,_ o: Obj,ref: String) {
        let refs = o["position_refs"] as? [String] ?? []
        for a in refs.prefix(128) {
            let ob = obj(a), type = ob["type_id"] as? Int ?? 0
            let side: Side
            var fraction = 0.5, custom = false
            if type == 17 {
                let c = point(ob["content_point"]), w = max(1,e.box.width-1), h = max(1,e.box.height-1)
                let sides: [(Side,Int,Double)] = [(.north,abs(c.y),Double(c.x)/Double(w)),
                    (.south,abs(c.y-h),Double(c.x)/Double(w)),(.east,abs(c.x-w),Double(c.y)/Double(h)),
                    (.west,abs(c.x),Double(c.y)/Double(h))]
                let closest = sides.min { $0.1 < $1.1 }!
                side = closest.0; fraction = max(0,min(1,closest.2)); custom = true
            } else if type == 12 {
                let pos = ob["rect_position"] as? Int ?? 0
                switch pos {
                case 1...9:
                    shapePositions[a] = (e.id,Double((pos-1)%3)/2,Double((pos-1)/3)/2)
                case 22: shapePositions[a] = (e.id,0,1)
                case 25: shapePositions[a] = (e.id,1,1)
                default: break
                }
                switch pos {
                case 2,12: side = .north
                case 4,15: side = .west
                case 6,16: side = .east
                case 8,19: side = .south
                default: continue
                }
            } else if type == 22 {
                switch ob["dpos"] as? Int ?? 0 {
                case 1: shapePositions[a] = (e.id,0.5,0.5); continue
                case 3: side = .north
                case 5: side = .south
                case 7: side = .west
                case 9: side = .east
                default: continue
                }
            } else { continue }
            var anchorID: UUID?
            if custom {
                var anchor = Anchor("Point \(e.anchors.count+1)",side,fraction)
                anchor.id = id(a); anchorID = anchor.id; e.anchors.append(anchor)
            }
            byPosition[a] = (e.id,side,fraction,anchorID)
            switch side {
            case .north: shapePositions[a] = (e.id,fraction,0)
            case .east: shapePositions[a] = (e.id,1,fraction)
            case .south: shapePositions[a] = (e.id,fraction,1)
            case .west: shapePositions[a] = (e.id,0,fraction)
            }
        }
    }
    func line(_ ref: String,_ o: Obj,_ origin: Cell,_ parent: UUID?) -> Element {
        var e = Element(.line,Box(origin.x,origin.y,1,1),name:o["name"] as? String)
        e.id = id(ref); e.parent = parent; flags(&e,o)
        // Map the source routing modes to editable orthogonal,
        // staircased, and direct diagonal paths with optional waypoints.
        switch o["line_type"] as? Int ?? 3 {
        case 1: e.routing = .staircase
        case 2: e.routing = .diagonal
        default: e.routing = .orthogonal
        }
        e.automatic = o["line_type"] as? Int == 3
        e.style.border = border((o["line_style"] as? Int ?? 3)+1)
        if o["line_dash_enabled"] as? Bool == true { applyDash(&e.style,o["line_dash"]) }
        e.crowStyle = select([.orthogonal,.diagonal,.hat],o["head_notation"],default:.orthogonal)
        let nodes = o["segment_end_refs"] as? [String] ?? []
        func ep(_ node: String) -> Endpoint {
            let n = obj(node), key = n["position_ref"] as? String ?? node
            if let (shape,side,fraction,id) = byPosition[key] {
                return Endpoint(origin,target:shape,anchor:id,side:side,offset:fraction)
            }
            let q = obj(key)
            if q["point"] != nil { return Endpoint(origin+point(q["point"])) }
            notes.insert("Some connector attachments were approximated.")
            return Endpoint(origin)
        }
        if let a = nodes.first { e.start = ep(a); e.startTip = terminal(obj(a)["head_type"]) }
        if let b = nodes.last { e.end = ep(b); e.endTip = terminal(obj(b)["head_type"]) }
        if nodes.count > 2 { e.waypoints = nodes.dropFirst().dropLast().prefix(128).map { p.resolved(ep($0)).cell } }
        e.marks = marks(o["content_tixmap_ref"],offset:.zero)
        if let text = obj(o["label_text_ref"] ?? o["model_text"])["text"] as? String { e.text = text }
        return e
    }
    func select<T>(_ array: [T],_ index: Any?,default fallback: T) -> T {
        if let i = index as? Int, array.indices.contains(i) { return array[i] }; return fallback
    }
    func border(_ index: Int) -> Border {
        switch index { case 1,2: return .ascii; case 5: return .heavy; case 6: return .double; default: return .light }
    }
    func terminal(_ value: Any?) -> Terminal {
        switch value as? Int {
        case 1: return .arrow
        case 2: return .triangle
        case 3: return .diamond
        case 4: return .circle
        case 16: return .one
        case 17: return .optionalOne
        case 18: return .many
        case 19: return .optionalMany
        default: return .none
        }
    }
    func applyDash(_ style: inout ShapeStyle,_ value: Any?) {
        let dash = value as? Obj ?? [:]
        style.dashOn = max(1,min(4096,dash["p"] as? Int ?? 2))
        style.dashOff = max(1,min(4096,dash["u"] as? Int ?? 1))
    }
}
