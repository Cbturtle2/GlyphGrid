import Foundation

public struct Pixel: Equatable {
    public var glyph: String
    public var ink: String
    public var span: Int
    var mask: Int
    var border: Border
    public init(_ glyph: String, ink: String = "", span: Int = 1) {
        self.glyph = glyph; self.ink = ink; self.span = span; mask = 0; border = .none
    }
}

public struct Raster {
    public var pixels: [Cell: Pixel] = [:]
    public var clip: Box
    var ascii: Bool
    public init(clip: Box, ascii: Bool = false) { self.clip = clip; self.ascii = ascii }

    public var contentBounds: Box? {
        var x1 = Int.max, y1 = Int.max, x2 = Int.min, y2 = Int.min
        for (p,v) in pixels where v.glyph != " " && v.span > 0 {
            x1 = min(x1,p.x); y1 = min(y1,p.y); x2 = max(x2,p.x+v.span-1); y2 = max(y2,p.y)
        }
        return x1 == Int.max ? nil : Box(x1,y1,x2-x1+1,y2-y1+1)
    }
    mutating func clear(_ p: Cell) {
        if let old = pixels.removeValue(forKey: p) {
            if old.span == 2 { pixels.removeValue(forKey: p+Cell(1,0)) }
            if old.span == 0 { pixels.removeValue(forKey: p-Cell(1,0)) }
        }
    }
    mutating func put(_ str: String, _ p: Cell, ink: String, spaces: Bool = false) {
        guard clip.contains(p) else { return }
        guard let char = str.first else { clear(p); return }
        let c = ascii ? asciiGlyph(char) : String(char)
        if c == " " { if spaces { clear(p) }; return }
        let span = c.count == 1 ? cellWidth(c.first!) : 1
        if span == 2 && !clip.contains(p+Cell(1,0)) { return }
        clear(p)
        if span == 2 {
            clear(p+Cell(1,0)); pixels[p+Cell(1,0)] = Pixel("",ink: ink,span: 0)
        }
        pixels[p] = Pixel(c,ink: ink,span: span)
    }
    mutating func stroke(_ p: Cell, mask: Int, border: Border, ink: String, join: Bool = false) {
        guard clip.contains(p) else { return }
        let old = pixels[p]
        let style = ascii ? .ascii : (join && old?.mask != 0 ? old?.border ?? border : border)
        let m = mask | (join ? old?.mask ?? 0 : 0)
        let resolved = style == .none ? .light : style
        clear(p)
        var v = Pixel(strokeGlyph(m,resolved),ink: ink.isEmpty && join ? old?.ink ?? "" : ink)
        v.mask = m; v.border = resolved; pixels[p] = v
    }
    public func text(in box: Box? = nil, trim: Bool = true) -> String {
        guard let b = box ?? contentBounds else { return "" }
        return (b.y...b.bottom).map { y in
            var row = ""
            for x in b.x...b.right {
                row += pixels[Cell(x,y)]?.glyph ?? " "
            }
            if trim { while row.last == " " { row.removeLast() } }
            return row
        }.joined(separator: "\n")
    }
}

// Masks are 1 = north, 2 = east, 4 = south, 8 = west.
private func direction(_ d: Cell) -> Int {
    switch d { case Cell(0,-1): return 1; case Cell(1,0): return 2; case Cell(0,1): return 4; case Cell(-1,0): return 8; default: return 0 }
}
private let palettes: [Border: [Character]] = [
    .light: Array("·│─└││┌├─┘─┴┐┤┬┼"),
    .rounded: Array("·│─╰││╭├─╯─┴╮┤┬┼"),
    .heavy: Array("·┃━┗┃┃┏┣━┛━┻┓┫┳╋"),
    .double: Array("·║═╚║║╔╠═╝═╩╗╣╦╬"),
    .ascii: Array(".|-+||++-+-+++++")
]
private func strokeGlyph(_ mask: Int, _ style: Border) -> String {
    String((palettes[style] ?? palettes[.light]!)[mask & 15])
}
private func asciiGlyph(_ char: Character) -> String {
    if char.isASCII { return String(char) }
    for (style, chars) in palettes where style != .ascii {
        if let index = chars.firstIndex(of: char) { return strokeGlyph(index,.ascii) }
    }
    switch char {
    case "→","▶","❯": return ">"
    case "←","◀","❮": return "<"
    case "↑","▲": return "^"
    case "↓","▼": return "v"
    case "╱": return "/"
    case "╲": return "\\"
    case "●","◆","■","░","▒","▓","█": return "#"
    case "○","◇": return "o"
    case "•","·": return "."
    case "─","━","═","–","—": return "-"
    case "’","‘": return "'"
    case "“","”": return "\""
    default:
        let folded = String(char).folding(options: [.diacriticInsensitive,.widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
        if let c = folded.first, c.isASCII { return String(c) }
        return "?"
    }
}

extension Project {
    public func exportBounds() -> Box? {
        var result: Box?
        for e in layers() where e.kind != .group && e.kind != .image && !isHidden(e.id) {
            var b = bounds(of: e)
            if !e.style.shadow.isEmpty {
                let p = b.origin+e.style.shadowOffset
                b = b.union(Box(p.x,p.y,b.width,b.height))
            }
            if e.kind == .line {
                // Detours and endpoint symbols may extend outside the endpoints' bounding box.
                for p in route(e) { b = b.union(Box(p.x,p.y,1,1)) }
                if !e.text.isEmpty {
                    let label = lineLabel(e)
                    let rows = normalizedText(e.text).components(separatedBy: "\n")
                    b = b.union(Box(label.x,label.y,max(1,rows.map(displayWidth).max() ?? 0),max(1,rows.count)))
                }
            }
            for m in e.marks { let p = e.box.origin + m.cell; b = b.union(Box(p.x,p.y,2,1)) }
            result = result?.union(b) ?? b
        }
        return result
    }
    public func rendered(in box: Box, ascii: Bool = false) -> Raster {
        var r = Raster(clip: box, ascii: ascii)
        let layers = layers()
        for e in layers where ![.group,.image].contains(e.kind) && !isHidden(e.id) {
            if e.kind == .line { drawLine(e,raster: &r) }
            else { drawShape(e,raster: &r) }
        }
        return r
    }
    public func renderForExport(ascii: Bool = false, region: Box? = nil) throws -> Raster {
        let b = region ?? exportBounds() ?? Box(0,0,1,1)
        guard b.width <= 8_192, b.height <= 8_192, b.width * b.height <= 4_000_000 else {
            throw ProjectError.invalid("This export spans too many cells. Export a smaller selection or move distant layers closer together.")
        }
        return rendered(in: b, ascii: ascii)
    }

    private func drawShape(_ e: Element, raster r: inout Raster) {
        let b = e.box, s = e.style, ellipse = e.kind == .ellipse, diamond = e.kind == .diamond
        func inside(_ p: Cell, _ bounds: Box) -> Bool {
            guard bounds.contains(p) else { return false }
            if !ellipse && !diamond { return true }
            let rx = Double(bounds.width)/2, ry = Double(bounds.height)/2
            let x = (Double(p.x-bounds.x)+0.5-rx)/rx, y = (Double(p.y-bounds.y)+0.5-ry)/ry
            return diamond ? abs(x)+abs(y) <= 1 : x*x + y*y <= 1
        }
        let shadow = Box(b.x+s.shadowOffset.x,b.y+s.shadowOffset.y,b.width,b.height)
        if !s.shadow.isEmpty, let c = shadow.intersection(r.clip) {
            for y in c.y...c.bottom { for x in c.x...c.right where inside(Cell(x,y),shadow) && !inside(Cell(x,y),b) {
                r.put(s.shadow,Cell(x,y),ink:s.shadowInk,spaces:true)
            }}
        }
        if let c = r.clip.intersection(b) {
            for y in c.y...c.bottom {
                for x in c.x...c.right {
                    let p = Cell(x,y)
                    guard inside(p,b) else { continue }
                    if s.opaque || !s.fill.isEmpty { r.put(s.fill,p,ink:s.fillInk,spaces:true) }
                    guard s.border != .none else { continue }
                    if diamond {
                        let adjacent = [Cell(0,-1),Cell(1,0),Cell(0,1),Cell(-1,0)]
                        if adjacent.contains(where: { !inside(p+$0,b) }) {
                            if x == b.center.x && (y == b.y || y == b.bottom) { r.put(y == b.y ? "▲" : "▼",p,ink:s.borderInk) }
                            else if y == b.center.y && (x == b.x || x == b.right) { r.put(x == b.x ? "◀" : "▶",p,ink:s.borderInk) }
                            else { r.put((x-b.center.x)*(y-b.center.y) >= 0 ? "╱" : "╲",p,ink:s.borderInk) }
                        }
                    } else if ellipse {
                        let adjacent = [Cell(0,-1),Cell(1,0),Cell(0,1),Cell(-1,0)]
                        if adjacent.contains(where: { !inside(p+$0,b) }) {
                            let dx = Double(x-b.x)+0.5-Double(b.width)/2
                            let dy = Double(y-b.y)+0.5-Double(b.height)/2
                            let horizontal = abs(dx)*Double(b.height) < abs(dy)*Double(b.width)*0.6
                            let vertical = abs(dy)*Double(b.width) < abs(dx)*Double(b.height)*0.6
                            if horizontal || vertical { r.stroke(p,mask: horizontal ? 10 : 5,border:s.border,ink:s.borderInk) }
                            else { r.put(dx*dy >= 0 ? "╱" : "╲",p,ink:s.borderInk) }
                        }
                    } else if x == b.x || x == b.right || y == b.y || y == b.bottom {
                        var m = 0
                        if x == b.x || x == b.right { if y > b.y { m |= 1 }; if y < b.bottom { m |= 4 } }
                        if y == b.y || y == b.bottom { if x > b.x { m |= 8 }; if x < b.right { m |= 2 } }
                        let corner = (x == b.x || x == b.right) && (y == b.y || y == b.bottom)
                        let phase = (y == b.y || y == b.bottom) ? x-b.x : y-b.y
                        if corner || dash(phase,s) { r.stroke(p,mask:m,border:s.border,ink:s.borderInk) }
                    }
                }
            }
            drawText(e,raster:&r)
        }
        for m in e.marks { r.put(m.glyph,e.box.origin+m.cell,ink:s.ink,spaces:true) }
    }

    private func drawText(_ e: Element, raster r: inout Raster) {
        guard !e.text.isEmpty else { return }
        let s = e.style, b = e.box
        let edge = s.padding + (s.border == .none ? 0 : 1)
        let w = b.width-2*edge, h = b.height-2*edge
        guard w > 0, h > 0 else { return }
        let columns = s.sweep == .up || s.sweep == .down
        let capacity = columns ? h : w
        let lines: [String]
        if e.kind == .banner {
            lines = banner(e.text,font:s.font,layout:s.figLayout,width:s.wrap ? capacity : nil,custom: fonts)
        } else {
            let raw = normalizedText(e.text).components(separatedBy: "\n")
            lines = s.wrap ? raw.flatMap { wrapped($0,capacity) } : raw
        }
        let rows = s.reverseRows ? Array(lines.reversed()) : lines
        let rowLimit = columns ? w : h
        let rowStart = switch s.vertical { case .top: 0; case .center: max(0,(rowLimit-rows.count)/2); case .bottom: max(0,rowLimit-rows.count) }
        for (idx,row) in rows.prefix(rowLimit).enumerated() {
            let sequence = s.sweep == .reverse || s.sweep == .up ? Array(row.reversed()) : Array(row)
            let len = displayWidth(row)
            let inset = switch s.horizontal { case .left: 0; case .center: max(0,(capacity-len)/2); case .right: max(0,capacity-len) }
            var col = inset + idx*s.lineShift
            let major = rowStart+idx
            for ch in sequence {
                let width = cellWidth(ch)
                if col >= capacity { break }
                if col >= 0 && col + (columns ? 1 : width) <= capacity && (!columns || major + width <= rowLimit) {
                    let p = columns ? Cell(b.x+edge+major,b.y+edge+col) : Cell(b.x+edge+col,b.y+edge+major)
                    r.put(String(ch),p,ink:s.ink)
                }
                col += columns ? 1 : width
            }
        }
    }

    public func lineLabel(_ e: Element) -> Cell {
        let points = route(e)
        let lengths = zip(points, points.dropFirst()).map { abs($0.x-$1.x)+abs($0.y-$1.y) }
        var remaining = Double(lengths.reduce(0,+))*e.labelPosition
        for (i,len) in lengths.enumerated() where len > 0 {
            if remaining <= Double(len) {
                let a = points[i], b = points[i+1], t = remaining/Double(len)
                return Cell(a.x+Int((Double(b.x-a.x)*t).rounded()),a.y+Int((Double(b.y-a.y)*t).rounded()))+e.labelOffset
            }
            remaining -= Double(len)
        }
        return (points.last ?? .zero)+e.labelOffset
    }
    private func drawLine(_ e: Element, raster r: inout Raster) {
        let points = route(e)
        let start = points.first ?? .zero, end = points.last ?? .zero
        let s = e.style, clip = r.clip.expanded(by: 1)
        var phase = 0
        for (i,pair) in zip(points, points.dropFirst()).enumerated() {
            let (a,b) = pair
            let p = e.routing == .orthogonal || a.x == b.x || a.y == b.y ?
                segment(a,b,clip:clip) : clippedSteps(a,b,diagonal:e.routing == .diagonal,clip:clip)
            for k in p.indices {
                let c = p[k]
                guard dash(phase + abs(c.x-a.x)+abs(c.y-a.y),s) || c == start || c == end else { continue }
                var directions: [Cell] = []
                if k > 0 { directions.append(p[k-1]-c) }
                if k+1 < p.count { directions.append(p[k+1]-c) }
                if c == a && i > 0 { directions.append(unit(points[i-1]-a)) }
                if c == b && i+2 < points.count { directions.append(unit(points[i+2]-b)) }
                let mask = directions.reduce(0) { $0 | direction($1) }
                if mask != 0 { r.stroke(c,mask:mask,border:s.border,ink:s.borderInk,join:true) }
                else if let d = directions.first { r.put(d.x*d.y > 0 ? "╲" : "╱",c,ink:s.borderInk) }
                else { r.stroke(c,mask:0,border:s.border,ink:s.borderInk) }
            }
            phase += abs(b.x-a.x)+abs(b.y-a.y)
        }
        if points.count <= 1 { r.stroke(start,mask:0,border:s.border,ink:s.borderInk) }
        if points.count > 1 {
            let sd = unit(points[1]-start), ed = unit(points[points.count-2]-end)
            let distance = zip(points,points.dropFirst()).reduce(0) { $0 + max(abs($1.0.x-$1.1.x),abs($1.0.y-$1.1.y)) }
            drawTip(e.startTip,start,sd,attached:e.start.target != nil,style:e.crowStyle,ink:s.ink,reach:distance,raster:&r)
            drawTip(e.endTip,end,ed,attached:e.end.target != nil,style:e.crowStyle,ink:s.ink,reach:distance,raster:&r)
        }
        let label = lineLabel(e)
        for (y,row) in normalizedText(e.text).components(separatedBy:"\n").enumerated() {
            var x = 0
            for ch in row { r.put(String(ch), label+Cell(x,y), ink:s.ink,spaces:true); x += cellWidth(ch) }
        }
        for m in e.marks { r.put(m.glyph,e.box.origin+m.cell,ink:s.ink,spaces:true) }
    }
}

private func unit(_ d: Cell) -> Cell { Cell(d.x.signum(),d.y.signum()) }
private func dash(_ phase: Int, _ s: ShapeStyle) -> Bool { s.dashOn == 0 || abs(phase) % max(1,s.dashOn+s.dashOff) < s.dashOn }
private func wrapped(_ line: String, _ width: Int) -> [String] {
    guard displayWidth(line) > width else { return [line] }
    var rows: [String] = [], current: [Character] = [], size = 0
    for c in line {
        let w = cellWidth(c)
        if size+w > width && !current.isEmpty {
            if c == " " { rows.append(String(current)); current = []; size = 0; continue }
            if let i = current.lastIndex(of: " "), i > 0 {
                rows.append(String(current[..<i])); current = Array(current[(i+1)...]); size = displayWidth(String(current))
            }
            if size+w > width && !current.isEmpty { rows.append(String(current)); current = []; size = 0 }
        }
        current.append(c); size += w
    }
    rows.append(String(current)); return rows
}
private func drawTip(_ tip: Terminal, _ p: Cell, _ d: Cell, attached: Bool, style: CrowStyle, ink: String, reach: Int, raster r: inout Raster) {
    guard tip != .none else { return }
    let index = attached ? 1 : 0
    let q = p+Cell(index*d.x,index*d.y)
    let horizontal = d.x != 0
    let arrow = horizontal ? (d.x > 0 ? "←" : "→") : (d.y > 0 ? "↑" : "↓")
    let triangle = horizontal ? (d.x > 0 ? "◀" : "▶") : (d.y > 0 ? "▲" : "▼")
    let bar = horizontal ? "│" : "─"
    let foot: String
    switch style {
    case .orthogonal:
        foot = horizontal ? (d.x > 0 ? "├" : "┤") : (d.y > 0 ? "┬" : "┴")
    case .diagonal:
        foot = horizontal ? (d.x > 0 ? "⟫" : "⟪") : (d.y > 0 ? "⋁" : "⋀")
    case .hat:
        foot = horizontal ? (d.x > 0 ? ">" : "<") : (d.y > 0 ? "v" : "^")
    }
    let second = q+d
    switch tip {
    case .none: break
    case .arrow: r.put(arrow,q,ink:ink)
    case .triangle: r.put(triangle,q,ink:ink)
    case .diamond: r.put("◆",q,ink:ink)
    case .hollowDiamond: r.put("◇",q,ink:ink)
    case .circle: r.put("○",q,ink:ink)
    case .dot: r.put("●",q,ink:ink)
    case .one, .optionalOne, .many, .optionalMany:
        let many = tip == .many || tip == .optionalMany
        let optional = tip == .optionalMany || tip == .optionalOne
        let asciiFoot = horizontal ? (d.x > 0 ? ">" : "<") : (d.y > 0 ? "v" : "^")
        r.put(many ? (r.ascii && style != .orthogonal ? asciiFoot : foot) : bar,q,ink:ink)
        if reach > index+1 { r.put(optional ? "○" : bar,second,ink:ink) }
    }
}
