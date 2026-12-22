import ImageIO
import UniformTypeIdentifiers
import Foundation
import GlyphCore

typealias Obj = [String:Any]
let enc = JSONEncoder(), dec = JSONDecoder()
func encode<T: Encodable>(_ value: T) -> Any {
    (try? JSONSerialization.jsonObject(with:enc.encode(value),options:[.fragmentsAllowed])) ?? NSNull()
}
func string(_ q: Obj,_ k: String) -> String { q[k] as? String ?? "" }
func ids(_ q: Obj,_ k: String) -> Set<UUID> { Set((q[k] as? [String] ?? []).compactMap(UUID.init(uuidString:))) }
func int(_ q: Obj,_ k: String,_ value: Int = 0) -> Int { q[k] as? Int ?? value }
func flag(_ q: Obj,_ k: String) -> Bool { q[k] as? Bool ?? false }
func cell(_ v: Any?) -> Cell {
    guard let p = v as? [Int], p.count == 2 else { return .zero }
    return Cell(clamp(p[0],-990_000,990_000),clamp(p[1],-990_000,990_000))
}
func clamp<T:Comparable>(_ v: T,_ low: T,_ high: T) -> T { min(high,max(low,v)) }
func box(_ v: Any?,maxSize: Int = 4096) -> Box? {
    guard let p = v as? [Int], p.count == 4 else { return nil }
    return Box(clamp(p[0],-990_000,990_000),clamp(p[1],-990_000,990_000),clamp(p[2],1,maxSize),clamp(p[3],1,maxSize))
}
func compact(_ b: Box) -> [Int] { [b.x,b.y,b.width,b.height] }
func compact(_ c: Cell) -> [Int] { [c.x,c.y] }

// Decode an external reference image to an upload buffer for Rune. This does
// not draw or composite the image; placement and opacity are Rune primitives.
func pngReference(_ input: Data) -> Data? {
    guard let source = CGImageSourceCreateWithData(input as CFData,nil),
          let image = CGImageSourceCreateThumbnailAtIndex(source,0,[
            kCGImageSourceCreateThumbnailFromImageAlways:true,
            kCGImageSourceCreateThumbnailWithTransform:true,
            kCGImageSourceThumbnailMaxPixelSize:2400
          ] as CFDictionary) else { return nil }
    let data = NSMutableData()
    guard let dest = CGImageDestinationCreateWithData(data,UTType.png.identifier as CFString,1,nil) else { return nil }
    CGImageDestinationAddImage(dest,image,nil)
    return CGImageDestinationFinalize(dest) ? data as Data : nil
}

final class Session {
    var project = Project()
    var saved = Project()
    var path: URL?
    var title = "Untitled"
    var selection = Set<UUID>()
    var isolate = Set<UUID>()
    var undo: [(Project,Set<UUID>)] = []
    var redo: [(Project,Set<UUID>)] = []
    var preview: Project?
    var marquee: Box?
    var hover = Cell.zero
    var magnetic = Cell(Int.min,Int.min)
    var gesture: Gesture?
    var library: [String:Project] = [:]
    var presets: [String:ShapeStyle] = [:]
    var imageCache: [UUID:(Data, String)] = [:]
    var notes = ""
    enum Gesture {
        case create(Element,Cell)
        case move(Cell,Box)
        case marquee(Cell,Set<UUID>)
        case resize(UUID,Cell)
        case anchor(UUID,Bool)
        case waypoint(UUID,Int)
        case paint(Project,UUID,Cell,[Cell:String],String)
    }
    let libraryURL: URL = {
        if let loc = ProcessInfo.processInfo.environment["GLYPHGRID_LIBRARY"] { return URL(fileURLWithPath:loc) }
        return FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0]
            .appendingPathComponent("GlyphGrid",isDirectory:true)
    }()
    init() { readLibraries() }
    func readLibraries() {
        if let data = try? Data(contentsOf:libraryURL.appendingPathComponent("snippets.json")), data.count <= 16_000_000,
            let values = try? dec.decode([String:Project].self,from:data) {
            library = values.filter { (try? $0.value.validate()) != nil }
        }
        if let data = try? Data(contentsOf:libraryURL.appendingPathComponent("styles.json")), data.count <= 2_000_000,
            let styles = try? dec.decode([String:ShapeStyle].self,from:data) { presets = styles }
    }
    func writeLibrary<T:Encodable>(_ val: T,_ name: String) throws {
        let data = try enc.encode(val)
        guard data.count < 16_000_000 else { throw ProjectError.invalid("The library would exceed 16 MB.") }
        try FileManager.default.createDirectory(at:libraryURL,withIntermediateDirectories:true)
        try data.write(to:libraryURL.appendingPathComponent(name),options:.atomic)
    }

    var p: Project { preview ?? project }
    var selected: [Element] { p.layers().filter { selection.contains($0.id) } }
    var editable: [Element] { selected.filter { !p.isLocked($0.id) } }
    func visible(_ p: Project) -> Project {
        if isolate.isEmpty { return p }
        var copy = p
        let ok = p.descendants(isolate).union(isolate.flatMap { p.chain($0).map(\.id) })
        for i in copy.elements.indices where !ok.contains(copy.elements[i].id) && project.element(copy.elements[i].id) != nil { copy.elements[i].hidden = true }
        return copy
    }
    func eBounds(_ e: Element,_ doc: Project) -> Box {
        var b = doc.bounds(of:e)
        if e.kind == .line { for c in doc.route(e) { b = b.union(Box(c.x,c.y,1,1)) } }
        return b
    }
    func bounds(_ es: [Element],_ doc: Project) -> Box? {
        es.map { eBounds($0,doc) }.reduce(nil as Box?) { $0?.union($1) ?? $1 }
    }
    func push(_ draft: Project,_ next: Set<UUID>? = nil) throws {
        if draft != project {
            try draft.validate()
            undo.append((project,selection)); if undo.count > 150 { undo.removeFirst() }
            redo = []; project = draft
        }
        if let next { selection = next }
        isolate.formIntersection(project.elements.map(\.id))
    }
    func insert(_ part: Project,_ center: Cell,offset: Cell? = nil) throws {
        var draft = project
        let b = part.exportBounds() ?? part.elements.first?.box ?? Box(0,0,1,1)
        let ids = draft.insert(part,offset:offset ?? center-b.center)
        try push(draft,ids)
    }
    func load(_ new: Project,title: String,url: URL? = nil) {
        project = new; saved = new; path = url; self.title = title
        undo = []; redo = []; selection = []; isolate = []; preview = nil; gesture = nil
    }
    func open(_ name: String) throws {
        let url = URL(fileURLWithPath:name), ext = url.pathExtension.lowercased()
        if ObjectTableImport.extensions.contains(ext) {
            let imported = try ObjectTableImport.read(url)
            load(imported.project,title:url.deletingPathExtension().lastPathComponent)
            notes = imported.notes.joined(separator:"\n")
        } else {
            let data = try Data(contentsOf:url,options:.mappedIfSafe)
            if ["glyphgrid","json"].contains(ext) {
                load(try Project.decode(data),title:url.deletingPathExtension().lastPathComponent,url:ext == "glyphgrid" ? url : nil)
            } else {
                guard data.count < 1_000_000, let text = String(data:data,encoding:.utf8) else { throw invalid("Use a UTF-8 text file under 1 MB.") }
                var p = Project(); p.elements = [try Project.plainText(text)]
                load(p,title:url.deletingPathExtension().lastPathComponent)
            }
        }
    }
    func addImage(_ data: Data,_ name: String,_ c: Cell) throws {
        guard data.count < 24_000_000, let source = CGImageSourceCreateWithData(data as CFData,nil),
              let attrs = CGImageSourceCopyPropertiesAtIndex(source,0,nil) as? [CFString:Any],
              let width = attrs[kCGImagePropertyPixelWidth] as? Int,
              let height = attrs[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0, width <= 50_000, height <= 50_000 else {
            throw invalid("Choose a valid PNG, JPEG, GIF, TIFF, HEIC, or WebP image under 24 MB.")
        }
        let w = 40, h = Int(clamp(Double(height)/Double(width)*23.2,2,100))
        var e = Element(.image,Box(c.x-w/2,c.y-h/2,w,h),name:name)
        e.image = data
        var p = project; p.elements.append(e); try push(p,[e.id])
    }
    func addText(_ text: String,_ name: String,_ c: Cell) throws {
        guard text.utf8.count < 1_000_000 else { throw invalid("Text exceeds 1 MB.") }
        var e = try Project.plainText(text)
        e.name = name
        e.box.origin = c-Cell(e.box.width/2,e.box.height/2)
        var p = project; p.elements.append(e); try push(p,[e.id])
    }
    func invalid(_ message: String) -> ProjectError { .invalid(message) }
    func change(_ draft: inout Project,_ q: Obj) throws {
        guard let field = q["field"] as? String, let value = q["value"] else { return }
        let keys = field.split(separator:".").map(String.init)
        guard let first = keys.first, !["kind","parent","id","image","marks"].contains(first), !editable.isEmpty else { return }
        let requested = ids(q,"ids")
        let targets = requested.isEmpty ? editable : editable.filter { requested.contains($0.id) }
        for e in targets {
            guard var o = encode(e) as? Obj else { continue }
            func replace(_ o: inout Obj,_ k: ArraySlice<String>) {
                guard let key = k.first else { return }
                if k.count == 1 { o[key] = value }
                else if var n = o[key] as? Obj { replace(&n,k.dropFirst()); o[key] = n }
            }
            replace(&o,keys[...])
            let normalized = try dec.decode(Element.self,from:JSONSerialization.data(withJSONObject:o))
            draft.update(e.id) { $0 = normalized }
        }
    }
    func action(_ q: Obj,_ viewport: Box) throws -> Obj {
        let op = string(q,"op"), center = cell(q["center"])
        var draft = project
        var extra: Obj = [:]
        switch op {
        case "info","frame": break
        case "new": load(Project(),title:"Untitled")
        case "example":
            let i = clamp(int(q,"index"),0,3)
            load(Project.example(i),title:["Request Pipeline","Database Relationship","Mind Map","FIGlet Banner"][i])
        case "open": try open(string(q,"path"))
        case "recover":
            try project.encoded().write(to:URL(fileURLWithPath:string(q,"path")),options:.atomic)
        case "save":
            let supplied = string(q,"path")
            let dest = supplied.isEmpty ? path : URL(fileURLWithPath:supplied)
            guard let dest else { throw invalid("Choose a file name.") }
            try project.validate(); try project.encoded().write(to:dest,options:.atomic)
            path = dest; saved = project; title = dest.deletingPathExtension().lastPathComponent
        case "select":
            let requested = ids(q,"ids")
            if flag(q,"toggle") { selection.formSymmetricDifference(requested) }
            else { selection = requested }
        case "selectAll":
            let shown = visible(project)
            selection = Set(shown.children(of:nil).filter { !shown.isHidden($0.id) }.map(\.id))
        case "nudge":
            draft.move(selection,by:cell(q["delta"])); try push(draft)
        case "group":
            if let id = draft.group(selection) { try push(draft,[id]) }
        case "ungroup":
            let next = draft.ungroup(selection); try push(draft,next)
        case "delete":
            let remove = Set(editable.filter { e in !project.descendants([e.id]).contains(where:project.isLocked) }.map(\.id))
            draft.remove(remove); try push(draft,selection.subtracting(project.descendants(remove)))
        case "duplicate":
            try insert(project.fragment(selection),center,offset:Cell(2,2))
        case "undo":
            if let (prev,ids) = undo.popLast() { redo.append((project,selection)); project = prev; selection = ids }
        case "redo":
            if let (next,ids) = redo.popLast() { undo.append((project,selection)); project = next; selection = ids }
        case "focus":
            if !isolate.isEmpty { isolate = [] } else { isolate = selection }
        case "hide","lock":
            let requested = ids(q,"ids"), keys = requested.isEmpty ? selection : requested
            let elements = p.elements.filter { keys.contains($0.id) }
            let value = op == "hide" ? elements.contains { !$0.hidden } : elements.contains { !$0.locked }
            for id in keys { draft.update(id) { if op == "hide" { $0.hidden = value } else { $0.locked = value } } }
            try push(draft)
        case "order":
            reorder(&draft,string(q,"where")); try push(draft)
        case "moveLayer":
            guard let source = UUID(uuidString:string(q,"id")), let dest = UUID(uuidString:string(q,"target")),
                  let target = p.element(dest), !p.isLocked(dest) else { break }
            let moving = p.roots(selection.contains(source) ? selection : [source])
            guard !p.descendants(moving).contains(dest), !moving.contains(where:p.isLocked) else { break }
            let items = draft.elements.filter { moving.contains($0.id) }.map { e in var copy = e; copy.parent = target.parent; return copy }
            draft.elements.removeAll { moving.contains($0.id) }
            if let i = draft.elements.firstIndex(where: { $0.id == dest }) { draft.elements.insert(contentsOf:items,at:i+1); try push(draft) }
        case "align":
            align(&draft,string(q,"where")); try push(draft)
        case "distribute":
            guard let axis = DistributionAxis(rawValue:string(q,"axis")) else {
                throw invalid("Choose horizontal or vertical distribution.")
            }
            try draft.distribute(selection,along:axis); try push(draft)
        case "set":
            try change(&draft,q); try push(draft)
        case "setMany":
            for field in q["fields"] as? [Obj] ?? [] { try change(&draft,field) }
            try push(draft)
        case "editText":
            if let id = UUID(uuidString:string(q,"id")), !project.isLocked(id) {
                let value = string(q,"text")
                draft.update(id) { e in
                    e.text = value
                    if flag(q,"fit"), e.kind != .line {
                        let rows = e.kind == .banner ? ((try? Figlet.render(value,font:e.style.font,layout:e.style.figLayout,custom:project.fonts)) ?? []) :
                            normalizedText(value).components(separatedBy:"\n")
                        let inset = 2*(e.style.padding+(e.style.border == .none ? 0 : 1))
                        let length = (rows.map(displayWidth).max() ?? 1)+inset, count = rows.count+inset
                        let column = [.down,.up].contains(e.style.sweep)
                        e.box.width = clamp(column ? count : length,1,4096); e.box.height = clamp(column ? length : count,1,4096)
                    }
                }
                try push(draft)
            }
        case "guide":
            let coord = int(q,"coordinate")
            draft.guides.append(Guide(vertical:flag(q,"vertical"),coordinate:coord))
            try push(draft)
        case "removeGuide":
            if let id = UUID(uuidString:string(q,"id")) { draft.guides.removeAll { $0.id == id } }
            else { draft.guides = [] }
            try push(draft)
        case "setGuide":
            if let id = UUID(uuidString:string(q,"id")), let i = draft.guides.firstIndex(where:{ $0.id == id }) {
                draft.guides[i].coordinate = int(q,"coordinate"); try push(draft)
            }
        case "point":
            if let e = editable.first, ![.image,.line,.group].contains(e.kind) {
                let index = int(q,"index",-1)
                let old = e.anchors.indices.contains(index) ? e.anchors[index] : nil
                var a = old ?? Anchor("Point \(e.anchors.count+1)",.east)
                if let name = q["name"] as? String { a.name = name }
                if let side = Side(rawValue:string(q,"side")) { a.side = side }
                if let offset = q["offset"] as? Double { a.offset = clamp(offset,0,1) }
                draft.update(e.id) {
                    if let _ = old { if flag(q,"remove") { $0.anchors.remove(at:index) } else { $0.anchors[index] = a } }
                    else { $0.anchors.append(a) }
                }
                if flag(q,"remove"), let old {
                    for i in draft.elements.indices where draft.elements[i].kind == .line {
                        if draft.elements[i].start.target == e.id, draft.elements[i].start.anchor == old.id {
                            draft.elements[i].start.anchor = nil; draft.elements[i].start.side = old.side; draft.elements[i].start.offset = old.offset
                        }
                        if draft.elements[i].end.target == e.id, draft.elements[i].end.anchor == old.id {
                            draft.elements[i].end.anchor = nil; draft.elements[i].end.side = old.side; draft.elements[i].end.offset = old.offset
                        }
                    }
                }
                try push(draft)
            }
        case "attach":
            if let line = editable.first, line.kind == .line {
                let start = flag(q,"start")
                let old = start ? line.start : line.end
                var end = Endpoint(project.resolved(old).cell)
                if let id = UUID(uuidString:string(q,"target")), let e = project.element(id), ![.line,.group].contains(e.kind) {
                    let a = e.anchors.first { $0.id.uuidString == string(q,"anchor") }
                    let side = a?.side ?? Side(rawValue:string(q,"side")) ?? .east
                    end = Endpoint(Anchor("",side,a?.offset ?? 0.5).position(on:e.box),target:id,anchor:a?.id,side:side,offset:a?.offset ?? 0.5)
                }
                draft.update(line.id) { if start { $0.start = end } else { $0.end = end } }; try push(draft)
            }
        case "importText":
            let url = URL(fileURLWithPath:string(q,"path"))
            try addText(String(contentsOf:url,encoding:.utf8),url.deletingPathExtension().lastPathComponent,center)
        case "paste":
            if let data = Data(base64Encoded:string(q,"fragment")), let project = try? Project.decode(data) { try insert(project,center) }
            else if let data = Data(base64Encoded:string(q,"image")), !data.isEmpty { try addImage(data,"Pasted Reference",center) }
            else if !string(q,"text").isEmpty { try addText(string(q,"text"),"Pasted Text",center) }
        case "copy","cut":
            let part = selection.isEmpty ? visible(project) : project.fragment(selection)
            extra["text"] = try part.renderForExport().text()
            if !flag(q,"textOnly") && !selection.isEmpty { extra["fragment"] = try part.encoded().base64EncodedString() }
            if op == "cut" { _ = try action(["op":"delete"],viewport) }
        case "importImage":
            let url = URL(fileURLWithPath:string(q,"path"))
            try addImage(Data(contentsOf:url,options:.mappedIfSafe),url.lastPathComponent,center)
        case "importFont":
            let url = URL(fileURLWithPath:string(q,"path"))
            let data = try Figlet.fontSource(Data(contentsOf:url))
            try Figlet.validateFont(data)
            let base = url.deletingPathExtension().lastPathComponent
            var name = base, i = 2
            while Figlet.builtins.contains(name) || (draft.fonts[name] != nil && draft.fonts[name] != data) { name = "\(base) (\(i))"; i += 1 }
            draft.fonts[name] = data
            for e in editable where e.kind == .banner { draft.update(e.id) { $0.style.font = name } }
            try push(draft)
        case "fontPreview":
            extra["text"] = try Figlet.render(string(q,"text"),font:string(q,"font"),layout:string(q,"layout").isEmpty ? "Default" : string(q,"layout"),custom:project.fonts).joined(separator:"\n")
        case "snippet":
            readLibraries()
            let name = string(q,"name"), how = string(q,"mode")
            switch how {
            case "recover":
            try project.encoded().write(to:URL(fileURLWithPath:string(q,"path")),options:.atomic)
        case "save":
                guard !selection.isEmpty else { throw invalid("Select layers to save a snippet.") }
                guard !name.isEmpty else { throw invalid("Name the snippet first.") }
                library[name] = project.fragment(selection)
                try writeLibrary(library,"snippets.json")
            case "delete": library.removeValue(forKey:name); try writeLibrary(library,"snippets.json")
            case "import":
                let url = URL(fileURLWithPath:string(q,"path"))
                let part = ObjectTableImport.extensions.contains(url.pathExtension.lowercased()) ? try ObjectTableImport.read(url).project : try Project.decode(Data(contentsOf:url))
                library[url.deletingPathExtension().lastPathComponent] = part; try writeLibrary(library,"snippets.json")
            case "export":
                if let part = library[name] { try part.encoded().write(to:URL(fileURLWithPath:string(q,"path")),options:.atomic) }
            default:
                if let part = library[name] { try insert(part,center) }
                else if let i = q["index"] as? Int { try insert(Project.example(clamp(i,0,3)),center) }
            }
        case "stylePreset":
            readLibraries()
            let name = string(q,"name")
            if string(q,"mode") == "save", let s = editable.first?.style { presets[name] = s; try writeLibrary(presets,"styles.json") }
            else if string(q,"mode") == "delete" { presets.removeValue(forKey:name); try writeLibrary(presets,"styles.json") }
            else if let s = presets[name] { for e in editable { draft.update(e.id) { $0.style = s } }; try push(draft) }
        case "pointer": extra = try pointer(q,viewport)
        case "export","exportPreview","exportScene":
            var o = ExportOptions()
            o.ascii = flag(q,"ascii"); o.trim = q["trim"] as? Bool ?? true
            o.prefix = string(q,"prefix"); o.suffix = string(q,"suffix")
            o.scale = clamp(int(q,"scale",2),1,4); o.padding = clamp(int(q,"padding",16),0,512)
            o.foreground = string(q,"foreground"); o.background = string(q,"background"); o.grid = string(q,"grid")
            o.transparent = flag(q,"transparent")
            o.region = box(q["region"],maxSize:8192)
            let f = Output(rawValue:string(q,"format")) ?? .text
            let part = flag(q,"selection") && !selection.isEmpty ? project.fragment(selection) : visible(project)
            if op == "exportScene" {
                extra["imageScene"] = try part.pngScene(options:o)
            } else if op == "export" {
                let data = try part.export(f,options:o)
                try data.write(to:URL(fileURLWithPath:string(q,"path")),options:.atomic)
            } else {
                let data = try part.export([.png,.svg].contains(f) ? .text : f,options:o)
                extra["text"] = String(decoding:data.prefix(flag(q,"full") ? 16_000_000 : 11_000),as:UTF8.self)
            }
        default: throw invalid("Unrecognized command.")
        }
        return extra
    }
    func pixels(_ raster: Raster) -> [[Any]] {
        raster.pixels.filter { $0.value.span > 0 }.sorted { ($0.key.y,$0.key.x) < ($1.key.y,$1.key.x) }.map { p,v in
            [p.x,p.y,v.glyph,v.ink,v.span]
        }
    }
    func scene(_ vp: Box,_ q: Obj) -> Obj {
        let doc = p, v = visible(doc), panel = v.layers()
        let selected = self.selection
        let showing = Set(panel.filter { !v.isHidden($0.id) }.map(\.id))
        let byParent = Dictionary(grouping:doc.elements,by:\.parent)
        var layers: [Obj] = []
        func visit(_ parent: UUID?,_ depth: Int) {
            for e in (byParent[parent] ?? []).reversed() {
                layers.append(["id":e.id.uuidString,"name":e.name,"kind":e.kind.rawValue,"hidden":e.hidden,
                               "invisible":!showing.contains(e.id),"locked":e.locked,"blocked":doc.isLocked(e.id),
                               "depth":depth,"parent":e.parent?.uuidString as Any])
                if depth < 65 { visit(e.id,depth+1) }
            }
        }
        visit(nil,0)
        var controls: [Obj] = []
        for e in panel where selected.contains(e.id) && showing.contains(e.id) {
            let handles = e.kind == .line ? [doc.resolved(e.start).cell,doc.resolved(e.end).cell]+e.waypoints : []
            controls.append(["id":e.id.uuidString,"box":compact(eBounds(e,doc)),"kind":e.kind.rawValue,
                             "locked":doc.isLocked(e.id),"handles":handles.map(compact)])
        }
        let regions: [[Any]] = panel.filter { e in
            flag(q,"attachmentPoints") && showing.contains(e.id) && ![.line,.group,.image].contains(e.kind) &&
                (selected.contains(e.id) || e.box.expanded(by:1).contains(hover))
        }.flatMap { e in
            (e.anchors + Side.allCases.map { Anchor("",$0) }).map { a in compact(a.position(on:e.box)).map { $0 as Any } }
        }
        let activeImages = Set(panel.filter { $0.kind == .image }.map(\.id))
        imageCache = imageCache.filter { activeImages.contains($0.key) }
        let known = Set(q["knownImages"] as? [String] ?? [])
        let images: [Obj] = panel.filter { $0.kind == .image && showing.contains($0.id) && vp.intersection($0.box) != nil }.compactMap { e in
            guard let bytes = e.image else { return nil }
            var i: Obj = ["id":e.id.uuidString,"box":compact(e.box),"alpha":e.opacity]
            if !known.contains(e.id.uuidString) {
                if let found = imageCache[e.id], found.0 == bytes { i["data"] = found.1 }
                else if let png = pngReference(bytes), png.count < 24_000_000 {
                    let encoded = png.base64EncodedString(); imageCache[e.id] = (bytes,encoded); i["data"] = encoded
                }
            }
            return i
        }
        let selectedObjects = self.selected.prefix(24).compactMap { e -> Obj? in
            var o = encode(e) as? Obj
            o?.removeValue(forKey:"image"); o?.removeValue(forKey:"marks")
            o?["blocked"] = doc.isLocked(e.id)
            return o
        }
        let bounds = v.exportBounds() ?? bounds(panel.filter { showing.contains($0.id) && $0.kind == .image },v)
        return ["title":title,"path":path?.path as Any,"dirty":project != saved,"undo":!undo.isEmpty,"redo":!redo.isEmpty,
                "bounds":bounds.map(compact) as Any,"selectionBounds":self.bounds(self.selected,doc).map(compact) as Any,
                "layers":layers,"selected":Array(selected.map(\.uuidString)).sorted(),"objects":selectedObjects,
                "guides":encode(doc.guides),"pixels":pixels(v.rendered(in:vp)),"controls":controls,"attachments":regions,
                "images":images,"marquee":marquee.map(compact) as Any,"magnetic":[magnetic.x,magnetic.y],
                "focused":!isolate.isEmpty,"fonts":(Set(Figlet.builtins).union(doc.fonts.keys)).sorted(),
                "snippets":library.keys.sorted(),"presets":presets.keys.sorted(),"note":notes]
    }
    func reorder(_ draft: inout Project,_ order: String) {
        let selected = project.roots(Set(editable.map(\.id)))
        let parents = Set(project.elements.filter { selected.contains($0.id) }.map(\.parent))
        for parent in parents {
            let slots = draft.elements.indices.filter { draft.elements[$0].parent == parent }
            var values = slots.map { draft.elements[$0] }
            switch order {
            case "front": values = values.filter { !selected.contains($0.id) }+values.filter { selected.contains($0.id) }
            case "back": values = values.filter { selected.contains($0.id) }+values.filter { !selected.contains($0.id) }
            case "up":
                for i in values.indices.reversed().dropFirst() where selected.contains(values[i].id) && !selected.contains(values[i+1].id) { values.swapAt(i,i+1) }
            default:
                for i in values.indices.dropFirst() where selected.contains(values[i].id) && !selected.contains(values[i-1].id) { values.swapAt(i,i-1) }
            }
            for (i,e) in zip(slots,values) { draft.elements[i] = e }
        }
    }
    func align(_ draft: inout Project,_ kind: String) {
        let selected = project.roots(Set(editable.map(\.id))), elements = project.elements.filter { selected.contains($0.id) }
        guard let b = bounds(elements,project) else { return }
        for e in elements {
            let r = eBounds(e,project)
            let d: Cell = switch kind {
            case "left":Cell(b.x-r.x,0); case "center":Cell(b.center.x-r.center.x,0); case "right":Cell(b.right-r.right,0)
            case "top":Cell(0,b.y-r.y); case "middle":Cell(0,b.center.y-r.center.y); default:Cell(0,b.bottom-r.bottom)
            }
            draft.move([e.id],by:d)
        }
    }
}

extension Session {
    func hit(_ c: Cell,_ doc: Project) -> Element? {
        doc.layers().reversed().first { e in
            guard e.kind != .group, !doc.isHidden(e.id) else { return false }
            if e.kind != .line { return e.box.contains(c) }
            if !doc.routeCells(e,clip:Box(c.x,c.y,1,1)).isEmpty { return true }
            guard !e.text.isEmpty else { return false }
            let pos = doc.lineLabel(e), rows = normalizedText(e.text).components(separatedBy:"\n")
            return Box(pos.x,pos.y,max(1,rows.map(displayWidth).max() ?? 0),max(1,rows.count)).contains(c)
        }
    }
    func link(_ c: Cell,_ doc: Project) -> Endpoint {
        let excluded: [Kind] = [.line,.group,.image]
        for e in doc.layers().reversed() where !excluded.contains(e.kind) && !doc.isHidden(e.id) && e.box.expanded(by:1).contains(c) {
            for a in e.anchors where a.position(on:e.box) == c { return Endpoint(c,target:e.id,anchor:a.id,side:a.side,offset:a.offset) }
            let b = e.box, x = Double(c.x-b.x)/Double(max(1,b.width-1)), y = Double(c.y-b.y)/Double(max(1,b.height-1))
            let list: [(Side,Int,Double)] = [(.north,abs(c.y-b.y),x),(.east,abs(c.x-b.right),y),(.south,abs(c.y-b.bottom),x),(.west,abs(c.x-b.x),y)]
            if let (side,distance,fraction) = list.min(by:{ $0.1 < $1.1 }), distance <= 1 {
                return Endpoint(c,target:e.id,side:side,offset:clamp(fraction,0,1))
            }
        }
        return Endpoint(c)
    }
    func pointer(_ req: Obj,_ vp: Box) throws -> Obj {
        let phase = string(req,"phase"), tool = string(req,"tool"), c = cell(req["cell"])
        let shift = flag(req,"shift"), alt = flag(req,"alt"), cmd = flag(req,"command")
        hover = c
        if phase == "hover" { return [:] }
        if phase == "cancel" {
            gesture = nil; preview = nil; marquee = nil; magnetic = Cell(Int.min,Int.min)
            return [:]
        }
        let shown = visible(project)
        if phase == "down" {
            let target = hit(c,shown)
            switch tool {
            case "Picker":
                let raster = shown.rendered(in:Box(c.x-1,c.y,3,1))
                return ["picked":raster.pixels[c]?.glyph ?? raster.pixels[c-Cell(1,0)]?.glyph ?? ""]
            case "Pencil","Eraser","Fill":
                let glyph = tool == "Eraser" ? "" : normalizedText(string(req,"brush")).first.map(String.init) ?? "█"
                let surface = editable.last { $0.kind == .surface && $0.box.expanded(by:1).contains(c) }
                let hit = target?.kind == .image ? surface : target ?? surface
                if let hit, shown.isLocked(hit.id) { return [:] }
                var draft = project
                let layer: Element
                if let hit, tool != "Fill" { layer = hit }
                else {
                    if glyph.isEmpty && hit == nil { return [:] }
                    layer = Element(.surface,Box(c.x,c.y,1,1),name:tool == "Fill" ? "Fill" : "Ink")
                    draft.elements.append(layer)
                }
                if tool == "Fill" {
                    let region = hit.map { $0.kind == .line ? vp : $0.box } ?? vp
                    let raster = shown.rendered(in:region)
                    let old = raster.pixels[c]?.glyph ?? ""
                    if old != glyph {
                        guard let cells = flood(from:c,in:region,matching:{ (raster.pixels[$0]?.glyph ?? "") == old }) else {
                            throw invalid("Fill area is too large. Zoom in or draw a boundary first.")
                        }
                        mark(&draft,layer.id,Dictionary(uniqueKeysWithValues:cells.map { ($0,glyph) }))
                        try push(draft,[layer.id])
                    }
                } else {
                    gesture = .paint(draft,layer.id,c,[c:glyph],glyph)
                    mark(&draft,layer.id,[c:glyph]); preview = draft
                }
                return [:]
            case "Rectangle","Ellipse","Diamond","Text","Banner","Surface","Connector":
                let kind = tool == "Connector" ? Kind.line : Kind(rawValue:tool) ?? .rectangle
                var e = Element(kind,Box(c.x,c.y,1,1))
                if let template = selected.last, template.kind == kind {
                    e.style = template.style; e.routing = template.routing; e.startTip = template.startTip
                    e.endTip = template.endTip; e.crowStyle = template.crowStyle; e.automatic = template.automatic
                }
                if kind == .line { e.start = link(c,shown); e.end = Endpoint(c) }
                gesture = .create(e,c); selection = []
            default:
                if selection.count == 1, let e = editable.first, !shown.isHidden(e.id) {
                    if e.kind == .line {
                        if shown.resolved(e.start).cell == c { gesture = .anchor(e.id,true); return [:] }
                        if shown.resolved(e.end).cell == c { gesture = .anchor(e.id,false); return [:] }
                        if let i = e.waypoints.firstIndex(of:c) {
                            if alt {
                                var draft = project; draft.update(e.id) { $0.waypoints.remove(at:i) }; try push(draft)
                            } else { gesture = .waypoint(e.id,i) }
                            return [:]
                        }
                        if alt && target?.id == e.id, e.waypoints.count < 128 {
                            let pts = [shown.resolved(e.start).cell]+e.waypoints+[shown.resolved(e.end).cell]
                            let best = zip(pts,pts.dropFirst()).enumerated().min {
                                distance(c,$0.element.0,$0.element.1) < distance(c,$1.element.0,$1.element.1)
                            }?.offset ?? 0
                            var draft = project; draft.update(e.id) { $0.waypoints.insert(c,at:best) }; try push(draft)
                            return [:]
                        }
                    }
                    if ![.line,.group].contains(e.kind), !shift && !cmd, flag(req,"resize") {
                        let b = e.box
                        let fixed = [Cell(b.right,b.bottom),Cell(b.x,b.bottom),b.origin,Cell(b.right,b.y)]
                        let corner = clamp(int(req,"corner"),0,3)
                        gesture = .resize(e.id,fixed[corner]); return [:]
                    }
                }
                if let target {
                    let chain = shown.chain(target.id)
                    let isDouble = int(req,"clicks",1) == 2
                    let pick = (cmd || isDouble ? target : chain.first { selection.contains($0.id) } ?? chain.last) ?? target
                    if shift { selection.formSymmetricDifference([pick.id]); return [:] }
                    if !selection.contains(pick.id) { selection = [pick.id] }
                    if isDouble && !shown.isLocked(target.id) && ![.image,.group].contains(target.kind) {
                        return ["edit":target.id.uuidString]
                    }
                    if !shown.isLocked(pick.id) { gesture = .move(c,bounds(selected,project) ?? pick.box) }
                } else {
                    let keep: Set<UUID> = shift ? selection : []
                    selection = keep; gesture = .marquee(c,keep)
                }
            }
        }
        guard let g = gesture else { return [:] }
        let done = phase == "up"
        var draft = project
        var extra: Obj = [:]
        magnetic = Cell(Int.min,Int.min)
        switch g {
        case .create(var e,let start):
            if e.kind == .line {
                e.end = alt ? Endpoint(c) : link(c,shown)
                if done, shown.resolved(e.start).cell == shown.resolved(e.end).cell { e.end = Endpoint(start+Cell(10,0)) }
            } else {
                var c = c
                if shift {
                    let diff = c-start, n = max(abs(diff.x),abs(diff.y))
                    c = start+Cell(diff.x < 0 ? -n : n,diff.y < 0 ? -n : n)
                }
                var b = Box(from:start,to:c)
                if alt { let d = c-start; b = Box(start.x-abs(d.x),start.y-abs(d.y),1+2*abs(d.x),1+2*abs(d.y)) }
                if done, start == c {
                    let size = e.kind == .banner ? Cell(48,9) : e.kind == .text ? Cell(24,4) : Cell(16,6)
                    b = Box(start.x,start.y,size.x,size.y)
                }
                e.box = limited(b)
            }
            draft.elements.append(e)
            if done {
                try push(draft,[e.id]); extra["created"] = e.id.uuidString
                if [.text,.banner].contains(e.kind) { extra["edit"] = e.id.uuidString }
            } else { preview = draft; selection = [e.id] }
        case .move(let start,let area):
            var d = c-start
            if shift { d = abs(d.x) >= abs(d.y) ? Cell(d.x,0) : Cell(0,d.y) }
            if flag(req,"snap") && !alt && d != .zero {
                let new = area.origin+d
                let moved = Box(new.x,new.y,area.width,area.height)
                var n = snap(moved,shown,vp,excluding:shown.descendants(selection),threshold:clamp(int(req,"threshold",1),0,4))
                if shift { if d.x == 0 { n.x = 0 }; if d.y == 0 { n.y = 0 } }
                d = d+n
            }
            draft.move(selection,by:d)
            if done { try push(draft) } else { preview = draft }
        case .marquee(let start,let before):
            let b = Box(from:start,to:c)
            marquee = b
            let matches = shown.layers().filter { e in e.kind != .group && !shown.isHidden(e.id) && eBounds(e,shown).intersection(b) != nil }
                .map { shown.chain($0.id).last?.id ?? $0.id }
            selection = before.union(matches)
        case .resize(let id,let fixed):
            var c = c
            if shift {
                let d = c-fixed, n = max(abs(d.x),abs(d.y))
                c = fixed+Cell(d.x < 0 ? -n : n,d.y < 0 ? -n : n)
            }
            let b = limited(Box(from:fixed,to:c))
            draft.update(id) { e in
                let old = e.box
                if e.style.border != .none && [.rectangle,.text,.banner,.surface].contains(e.kind) {
                    for i in e.marks.indices {
                        if e.marks[i].cell.x == old.width-1 { e.marks[i].cell.x = b.width-1 }
                        if e.marks[i].cell.y == old.height-1 { e.marks[i].cell.y = b.height-1 }
                    }
                }
                e.box = b
            }
            if done { try push(draft) } else { preview = draft }
        case .anchor(let id,let start):
            let ep = alt ? Endpoint(c) : link(c,shown)
            draft.update(id) { if start { $0.start = ep } else { $0.end = ep } }
            if done { try push(draft) } else { preview = draft }
        case .waypoint(let id,let index):
            draft.update(id) { $0.waypoints[index] = c }
            if done { try push(draft) } else { preview = draft }
        case .paint(let before,let id,let prior,var marks,let glyph):
            if marks.count < 150_000 {
                for point in stepped(prior,c,diagonal:true,limit:10_000) { marks[point] = glyph }
            }
            draft = before; mark(&draft,id,marks)
            if done { try push(draft,[id]) }
            else { preview = draft; gesture = .paint(before,id,c,marks,glyph) }
        }
        if done { gesture = nil; preview = nil; marquee = nil; magnetic = Cell(Int.min,Int.min) }
        return extra
    }
    func mark(_ draft: inout Project,_ id: UUID,_ marks: [Cell:String]) {
        draft.update(id) { e in
            let old = e.box.origin
            if e.kind == .surface && e.text.isEmpty && e.style.border == .none {
                let box = marks.keys.reduce(e.box) { $0.union(Box($1.x,$1.y,1,1)) }
                if box.width <= Project.maxSize && box.height <= Project.maxSize { e.box = box }
            }
            let offset = old-e.box.origin
            var all: [Cell:String] = [:]
            for m in e.marks { all[m.cell+offset] = m.glyph }
            for (c,g) in marks { all[c-e.box.origin] = g }
            e.marks = all.sorted { ($0.key.y,$0.key.x) < ($1.key.y,$1.key.x) }.map { Mark($0.key,$0.value) }
        }
    }
    func limited(_ b: Box) -> Box { Box(clamp(b.x,-990_000,990_000),clamp(b.y,-990_000,990_000),min(4096,b.width),min(4096,b.height)) }
    func distance(_ p: Cell,_ a: Cell,_ b: Cell) -> Double {
        let d = b-a, q = p-a, norm = max(1,Double(d.x*d.x+d.y*d.y))
        let t = clamp(Double(q.x*d.x+q.y*d.y)/norm,0,1)
        return hypot(Double(q.x)-t*Double(d.x),Double(q.y)-t*Double(d.y))
    }
    func snap(_ b: Box,_ doc: Project,_ vp: Box,excluding: Set<UUID>,threshold: Int) -> Cell {
        let other = doc.layers().filter {
            !excluding.contains($0.id) && ![.line,.group,.image].contains($0.kind) &&
            !doc.isHidden($0.id) && $0.box.intersection(vp.expanded(by:10)) != nil
        }.map(\.box)
        let xs = other.flatMap { [$0.x,$0.center.x,$0.right+1] }+doc.guides.filter(\.vertical).map(\.coordinate)
        let ys = other.flatMap { [$0.y,$0.center.y,$0.bottom+1] }+doc.guides.filter { !$0.vertical }.map(\.coordinate)
        func best(_ from: [Int],_ to: [Int]) -> (Int,Int) {
            var result = (0,Int.min), distance = threshold+1
            for a in from { for b in to where abs(b-a) < distance { result = (b-a,b); distance = abs(b-a) } }
            return result
        }
        let x = best([b.x,b.center.x,b.right+1],xs), y = best([b.y,b.center.y,b.bottom+1],ys)
        magnetic = Cell(x.1,y.1)
        return Cell(x.0,y.0)
    }
}

if CommandLine.arguments.count > 1 && CommandLine.arguments[1] == "--rasterize" {
    // CLI-side just-in-time frame export. All GPU drawing happens in the Rune frontend.
    do {
        let bytes = FileHandle.standardInput.readDataToEndOfFile()
        let input = try JSONSerialization.jsonObject(with:bytes) as? Obj ?? [:]
        let session = Session()
        try session.open(string(input,"path"))
        var q = input; q["op"] = "exportScene"
        let output = try session.action(q,Box(0,0,1,1))
        try FileHandle.standardOutput.write(contentsOf:JSONSerialization.data(withJSONObject:output))
    } catch {
        FileHandle.standardError.write(Data("glyphgrid: \(error.localizedDescription)\n".utf8)); exit(1)
    }
} else {
    let session = Session()
    while let line = readLine() {
        var response: Obj = [:]
        do {
            guard let q = try JSONSerialization.jsonObject(with:Data(line.utf8)) as? Obj else {
                throw ProjectError.invalid("Expected a command object.")
            }
            let viewport = box(q["viewport"],maxSize:800) ?? Box(0,0,100,48)
            response = try session.action(q,viewport)
            if !flag(q,"only") { response["scene"] = session.scene(viewport,q) }
            response["ok"] = true
        } catch { response = ["ok":false,"error":error.localizedDescription] }
        if let data = try? JSONSerialization.data(withJSONObject:response), let json = String(data:data,encoding:.utf8) {
            FileHandle.standardOutput.write(Data((json+"\n").utf8))
        } else {
            FileHandle.standardOutput.write(Data("{\"ok\":false,\"error\":\"Could not encode diagram.\"}\n".utf8))
        }
    }
}
