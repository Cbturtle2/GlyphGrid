import Foundation

public struct Cell: Codable, Hashable {
    public var x: Int
    public var y: Int
    public init(_ x: Int, _ y: Int) { self.x = x; self.y = y }
    public static let zero = Cell(0, 0)
    public static func + (a: Self, b: Self) -> Self { Cell(a.x + b.x, a.y + b.y) }
    public static func - (a: Self, b: Self) -> Self { Cell(a.x - b.x, a.y - b.y) }
}

public struct Box: Codable, Equatable {
    public var origin: Cell
    public var width: Int
    public var height: Int
    public init(_ x: Int, _ y: Int, _ width: Int, _ height: Int) {
        origin = Cell(x, y); self.width = width; self.height = height
    }
    public init(from a: Cell, to b: Cell) {
        self.init(min(a.x, b.x), min(a.y, b.y), abs(a.x-b.x)+1, abs(a.y-b.y)+1)
    }
    public var x: Int { origin.x }
    public var y: Int { origin.y }
    public var right: Int { x + width - 1 }
    public var bottom: Int { y + height - 1 }
    public var center: Cell { Cell(x + (width-1)/2, y + (height-1)/2) }
    public func contains(_ p: Cell) -> Bool { x...right ~= p.x && y...bottom ~= p.y }
    public func union(_ b: Box) -> Box {
        Box(from: Cell(min(x,b.x), min(y,b.y)), to: Cell(max(right,b.right), max(bottom,b.bottom)))
    }
    public func intersection(_ b: Box) -> Box? {
        let x1 = max(x,b.x), y1 = max(y,b.y), x2 = min(right,b.right), y2 = min(bottom,b.bottom)
        return x1 <= x2 && y1 <= y2 ? Box(x1,y1,x2-x1+1,y2-y1+1) : nil
    }
    public func expanded(by n: Int) -> Box { Box(x-n, y-n, width+2*n, height+2*n) }
}

public protocol Choice: RawRepresentable, CaseIterable, Codable, Hashable where RawValue == String {}
public enum Kind: String, Choice { case rectangle = "Rectangle", ellipse = "Ellipse", diamond = "Diamond", text = "Text", banner = "Banner", line = "Line", surface = "Surface", image = "Reference image", group = "Group" }
public enum Border: String, Choice { case none = "None", light = "Light", rounded = "Rounded", heavy = "Heavy", double = "Double", ascii = "ASCII" }
public enum Routing: String, Choice { case orthogonal = "Orthogonal", staircase = "Staircase", diagonal = "Diagonal" }
public enum Terminal: String, Choice {
    case none = "None", arrow = "Arrow", triangle = "Triangle", diamond = "Diamond", hollowDiamond = "Hollow diamond", circle = "Circle", dot = "Dot", one = "Exactly one", optionalOne = "Zero or one", many = "One or many", optionalMany = "Zero or many"
}
public enum CrowStyle: String, Choice { case orthogonal = "Orthogonal", diagonal = "Diagonal", hat = "Hat" }
public enum Horizontal: String, Choice { case left = "Left", center = "Center", right = "Right" }
public enum Vertical: String, Choice { case top = "Top", center = "Middle", bottom = "Bottom" }
public enum DistributionAxis: String { case horizontal, vertical }
public enum Sweep: String, Choice { case across = "Across", reverse = "Right to left", down = "Down", up = "Up" }
public enum Side: String, Choice {
    case north = "Top", east = "Right", south = "Bottom", west = "Left"
    public var outward: Cell {
        switch self { case .north: return Cell(0,-1); case .east: return Cell(1,0); case .south: return Cell(0,1); case .west: return Cell(-1,0) }
    }
}

public struct Anchor: Codable, Equatable, Identifiable {
    public var id = UUID()
    public var name: String
    public var side: Side
    public var offset: Double
    public init(_ name: String, _ side: Side, _ offset: Double = 0.5) { self.name = name; self.side = side; self.offset = offset }
    public func position(on b: Box) -> Cell {
        let v = min(1, max(0, offset))
        switch side {
        case .north: return Cell(b.x + Int((v * Double(b.width-1)).rounded()), b.y)
        case .south: return Cell(b.x + Int((v * Double(b.width-1)).rounded()), b.bottom)
        case .west: return Cell(b.x, b.y + Int((v * Double(b.height-1)).rounded()))
        case .east: return Cell(b.right, b.y + Int((v * Double(b.height-1)).rounded()))
        }
    }
}

public struct Endpoint: Codable, Equatable {
    public var cell: Cell
    public var target: UUID?
    public var anchor: UUID?
    public var side: Side
    public var offset: Double
    public init(_ cell: Cell, target: UUID? = nil, anchor: UUID? = nil, side: Side = .east, offset: Double = 0.5) {
        self.cell = cell; self.target = target; self.anchor = anchor; self.side = side; self.offset = offset
    }
}

public struct Mark: Codable, Equatable {
    public var cell: Cell
    public var glyph: String
    public init(_ cell: Cell, _ glyph: String) { self.cell = cell; self.glyph = glyph }
}

public struct ShapeStyle: Codable, Equatable {
    public var border: Border = .none
    public var fill = ""
    public var opaque = false
    public var dashOn = 0
    public var dashOff = 1
    public var shadow = ""
    public var shadowOffset = Cell(1,1)
    public var ink = ""
    public var borderInk = ""
    public var fillInk = ""
    public var shadowInk = ""
    public var horizontal: Horizontal = .left
    public var vertical: Vertical = .top
    public var sweep: Sweep = .across
    public var reverseRows = false
    public var lineShift = 0
    public var padding = 0
    public var wrap = false
    public var font = "Standard"
    public var figLayout = "Default"
    public init() {}
}

public struct Element: Codable, Equatable, Identifiable {
    public var id = UUID()
    public var kind: Kind
    public var name: String
    public var box: Box
    public var parent: UUID?
    public var hidden = false
    public var locked = false
    public var style = ShapeStyle()
    public var text = ""
    public var marks: [Mark] = []
    public var anchors: [Anchor] = []
    public var start = Endpoint(.zero)
    public var end = Endpoint(.zero)
    public var waypoints: [Cell] = []
    public var routing: Routing = .orthogonal
    public var automatic = true
    public var startTip: Terminal = .none
    public var endTip: Terminal = .arrow
    public var crowStyle: CrowStyle = .orthogonal
    public var labelPosition = 0.5
    public var labelOffset = Cell(0, -1)
    public var image: Data?
    public var opacity = 0.42
    public init(_ kind: Kind, _ box: Box, name: String? = nil) {
        self.kind = kind; self.box = box; self.name = name ?? kind.rawValue
        if [.rectangle, .ellipse, .diamond, .line].contains(kind) { style.border = .light }
        if kind == .text { style.wrap = true }
    }
}

public struct Guide: Codable, Equatable, Identifiable {
    public var id = UUID()
    public var vertical: Bool
    public var coordinate: Int
    public init(vertical: Bool, coordinate: Int) { self.vertical = vertical; self.coordinate = coordinate }
}

public struct Project: Codable, Equatable {
    public static let version = 1
    public static let maxCoordinate = 1_000_000
    public static let maxSize = 4096
    public var format = "glyphgrid"
    public var version = Project.version
    public var elements: [Element] = []
    public var guides: [Guide] = []
    public var fonts: [String: String] = [:]
    public init() {}
    public func element(_ id: UUID?) -> Element? { id.flatMap { id in elements.first { $0.id == id } } }
    public func children(of id: UUID?) -> [Element] { elements.filter { $0.parent == id } }
    public func chain(_ id: UUID) -> [Element] {
        var current = element(id), result: [Element] = [], seen: Set<UUID> = []
        while let e = current, seen.insert(e.id).inserted { result.append(e); current = element(e.parent) }
        return result
    }
    public func isHidden(_ id: UUID) -> Bool { chain(id).contains(where: \.hidden) }
    public func isLocked(_ id: UUID) -> Bool { chain(id).contains(where: \.locked) }
    public func descendants(_ ids: Set<UUID>) -> Set<UUID> {
        var result = ids
        var changed = true
        while changed {
            let count = result.count
            for e in elements where e.parent.map(result.contains) == true { result.insert(e.id) }
            changed = result.count != count
        }
        return result
    }
    public func roots(_ ids: Set<UUID>) -> Set<UUID> {
        Set(ids.filter { !chain($0).dropFirst().contains { ids.contains($0.id) } })
    }
    public func layers() -> [Element] {
        let byParent = Dictionary(grouping: elements, by: \.parent)
        var result: [Element] = [], pending = Array((byParent[nil] ?? []).reversed()), seen: Set<UUID> = []
        while let e = pending.popLast() {
            guard seen.insert(e.id).inserted else { continue }
            result.append(e)
            pending.append(contentsOf: (byParent[e.id] ?? []).reversed())
        }
        return result
    }
    public func resolved(_ end: Endpoint) -> (cell: Cell, outward: Cell?) {
        guard let e = element(end.target), ![.line,.group].contains(e.kind) else { return (end.cell, nil) }
        let anchor = e.anchors.first { $0.id == end.anchor } ?? Anchor("", end.side, end.offset)
        return (anchor.position(on: e.box), anchor.side.outward)
    }
    public func bounds(of e: Element) -> Box {
        if e.kind == .line {
            let pts = [resolved(e.start).cell, resolved(e.end).cell] + e.waypoints
            return pts.dropFirst().reduce(Box(from: pts[0], to: pts[0])) { $0.union(Box(from: $1, to: $1)) }
        }
        if e.kind == .group {
            return elements.filter { $0.kind != .group && chain($0.id).dropFirst().contains { $0.id == e.id } }
                .map { bounds(of: $0) }.reduce(nil as Box?) { $0?.union($1) ?? $1 } ?? e.box
        }
        return e.box
    }
    public mutating func update(_ id: UUID, _ action: (inout Element) -> Void) {
        if let i = elements.firstIndex(where: { $0.id == id }) { action(&elements[i]) }
    }
    public mutating func remove(_ ids: Set<UUID>) {
        let ids = descendants(ids)
        for i in elements.indices where elements[i].kind == .line {
            var e = elements[i]
            if let target = e.start.target, ids.contains(target) { e.start = Endpoint(resolved(e.start).cell) }
            if let target = e.end.target, ids.contains(target) { e.end = Endpoint(resolved(e.end).cell) }
            elements[i] = e
        }
        elements.removeAll { ids.contains($0.id) }
    }
    public mutating func move(_ ids: Set<UUID>, by delta: Cell) {
        let ids = descendants(ids)
        for i in elements.indices {
            let id = elements[i].id
            guard ids.contains(id), !isLocked(id), elements[i].kind != .group else { continue }
            var e = elements[i]
            e.box.origin = e.box.origin + delta
            if e.start.target == nil { e.start.cell = e.start.cell + delta }
            if e.end.target == nil { e.end.cell = e.end.cell + delta }
            e.waypoints = e.waypoints.map { $0 + delta }
            elements[i] = e
        }
    }
    public mutating func distribute(_ selection: Set<UUID>, along axis: DistributionAxis) throws {
        func position(_ box: Box) -> Int { axis == .horizontal ? box.x : box.y }
        func length(_ box: Box) -> Int { axis == .horizontal ? box.width : box.height }

        let targets = roots(selection)
        let shapes = elements.compactMap { element -> (id: UUID, box: Box)? in
            guard targets.contains(element.id), element.kind != .line else { return nil }
            if element.kind != .group { return (element.id, element.box) }
            // Route changes should not alter the spacing between groups of shapes.
            let members = descendants([element.id])
            let bounds = elements.lazy.filter { members.contains($0.id) && $0.kind != .line && $0.kind != .group }
                .map(\.box).reduce(nil as Box?) { $0?.union($1) ?? $1 }
            return bounds.map { (element.id, $0) }
        }.sorted {
            (position($0.box), length($0.box), $0.id.uuidString) <
            (position($1.box), length($1.box), $1.id.uuidString)
        }
        guard shapes.count >= 3, let first = shapes.first, let last = shapes.last else {
            throw ProjectError.invalid("Select at least three shapes to distribute.")
        }
        let span = position(last.box) + length(last.box) - position(first.box)
        let free = span - shapes.reduce(0) { $0 + length($1.box) }
        guard free >= 0 else {
            throw ProjectError.invalid("Move the outermost shapes farther apart, then try distributing again.")
        }

        // Preserve the outermost shapes and round cumulative gaps instead of rounding
        // each gap on its own. On an integer grid, any leftover gaps differ by one cell.
        let gaps = shapes.count - 1
        var cursor = position(first.box)
        var moves: [(UUID, Cell)] = []
        for (i, shape) in shapes.enumerated() {
            let offset = cursor + (free * i + gaps / 2) / gaps - position(shape.box)
            cursor += length(shape.box)
            guard offset != 0 else { continue }
            guard !descendants([shape.id]).contains(where: { isLocked($0) }) else {
                throw ProjectError.invalid("Unlock the shapes that need to move, then try distributing again.")
            }
            moves.append((shape.id, axis == .horizontal ? Cell(offset, 0) : Cell(0, offset)))
        }
        for (id, delta) in moves { move([id], by: delta) }
    }
    public func fragment(_ ids: Set<UUID>) -> Project {
        let ids = descendants(ids)
        var copy = Project()
        copy.elements = layers().filter { ids.contains($0.id) }.map { original in
            var e = original
            if e.parent.map(ids.contains) != true { e.parent = nil }
            if e.start.target.map(ids.contains) != true { e.start = Endpoint(resolved(e.start).cell) }
            if e.end.target.map(ids.contains) != true { e.end = Endpoint(resolved(e.end).cell) }
            return e
        }
        let used = Set(copy.elements.filter { $0.kind == .banner }.map { $0.style.font })
        copy.fonts = fonts.filter { used.contains($0.key) }
        return copy
    }
    @discardableResult public mutating func insert(_ fragment: Project, offset: Cell) -> Set<UUID> {
        let ids = Dictionary(uniqueKeysWithValues: fragment.elements.map { ($0.id, UUID()) })
        var roots: Set<UUID> = []
        var fontNames: [String: String] = [:]
        for (name, data) in fragment.fonts.sorted(by: { $0.key < $1.key }) {
            var candidate = name, index = 2
            while let existing = fonts[candidate], existing != data {
                candidate = "\(name) (\(index))"; index += 1
            }
            fonts[candidate] = data; fontNames[name] = candidate
        }
        for original in fragment.elements {
            var e = original
            e.id = ids[original.id]!
            e.parent = original.parent.flatMap { ids[$0] }
            if e.parent == nil { roots.insert(e.id) }
            e.start.target = e.start.target.flatMap { ids[$0] }
            e.end.target = e.end.target.flatMap { ids[$0] }
            e.box.origin = e.box.origin + offset
            e.start.cell = e.start.cell + offset; e.end.cell = e.end.cell + offset
            e.waypoints = e.waypoints.map { $0 + offset }
            if let name = fontNames[e.style.font] { e.style.font = name }
            elements.append(e)
        }
        return roots
    }
    @discardableResult public mutating func group(_ ids: Set<UUID>) -> UUID? {
        let roots = roots(ids)
        guard roots.count >= 2, let last = elements.lastIndex(where: { roots.contains($0.id) }),
              !roots.contains(where: isLocked) else { return nil }
        var g = Element(.group, Box(0,0,1,1))
        let parents = Set(elements.filter { roots.contains($0.id) }.map(\.parent))
        g.parent = parents.count == 1 ? elements[last].parent : nil
        elements.insert(g, at: last+1)
        for id in roots { update(id) { $0.parent = g.id } }
        return g.id
    }
    @discardableResult public mutating func ungroup(_ ids: Set<UUID>) -> Set<UUID> {
        var result: Set<UUID> = []
        for id in roots(ids) {
            guard let g = element(id), g.kind == .group, !isLocked(id) else { result.insert(id); continue }
            let children = children(of: id)
            let prior = elements.prefix { $0.id != id }.filter { $0.parent != id }.count
            elements.removeAll { $0.id == id || $0.parent == id }
            let preceding = min(prior,elements.count)
            elements.insert(contentsOf: children.map { e in var e = e; e.parent = g.parent; return e }, at: preceding)
            result.formUnion(children.map(\.id))
        }
        return result
    }
}

public enum ProjectError: LocalizedError {
    case invalid(String)
    public var errorDescription: String? { if case let .invalid(message) = self { return message }; return nil }
}

extension Project {
    public static func decode(_ data: Data) throws -> Project {
        guard data.count <= 80_000_000 else { throw ProjectError.invalid("This file exceeds the 80 MB document limit.") }
        let p = try JSONDecoder().decode(Project.self, from: data)
        try p.validate()
        return p
    }
    public func encoded() throws -> Data {
        let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try enc.encode(self) + Data([10])
    }
    public func validate() throws {
        func good(_ p: Cell) -> Bool {
            (-Self.maxCoordinate...Self.maxCoordinate).contains(p.x) && (-Self.maxCoordinate...Self.maxCoordinate).contains(p.y)
        }
        guard format == "glyphgrid", version == Self.version else { throw ProjectError.invalid("Unsupported GlyphGrid document format or version.") }
        guard elements.count <= 10_000, Set(elements.map(\.id)).count == elements.count else {
            throw ProjectError.invalid("The document contains too many layers or duplicate layer IDs.")
        }
        let byID = Dictionary(uniqueKeysWithValues: elements.map { ($0.id, $0) })
        for e in elements {
            let s = e.style
            guard good(e.box.origin), (1...Self.maxSize).contains(e.box.width), (1...Self.maxSize).contains(e.box.height),
                  good(e.start.cell), good(e.end.cell), good(s.shadowOffset), good(e.labelOffset),
                  (0...4096).contains(s.dashOn), (0...4096).contains(s.dashOff),
                  (0...256).contains(s.padding), (-256...256).contains(s.lineShift),
                  e.text.utf8.count <= 1_000_000, e.marks.count <= 1_000_000, e.marks.allSatisfy({ good($0.cell) && $0.glyph.count <= 1 }),
                  e.waypoints.count <= 128, e.waypoints.allSatisfy(good),
                  e.anchors.count <= 128, e.anchors.allSatisfy({ (0...1).contains($0.offset) }),
                  (0...1).contains(e.start.offset), (0...1).contains(e.end.offset),
                  (0...1).contains(e.opacity), (0...1).contains(e.labelPosition) else {
                throw ProjectError.invalid("Invalid geometry or settings on layer “\(e.name)”.")
            }
            var parent = e.parent, seen: Set<UUID> = [e.id]
            while let id = parent {
                guard seen.insert(id).inserted, seen.count < 65, let g = byID[id], g.kind == .group else {
                    throw ProjectError.invalid("A layer has an invalid or excessively nested group.")
                }
                parent = g.parent
            }
            for end in [e.start,e.end] {
                if let target = end.target {
                    guard let t = byID[target], ![.line,.group].contains(t.kind) else { throw ProjectError.invalid("A connector refers to a missing shape.") }
                }
            }
        }
        guard guides.count <= 10_000, guides.allSatisfy({ good(Cell($0.coordinate,0)) }),
              fonts.count <= 512, fonts.values.allSatisfy({ $0.utf8.count <= 2_000_000 }) else { throw ProjectError.invalid("Invalid guides or fonts.") }
    }
    public static func plainText(_ string: String, at p: Cell = .zero) throws -> Element {
        let rows = normalizedText(string).components(separatedBy: "\n")
        let width = rows.map(displayWidth).max() ?? 0
        guard width <= maxSize, rows.count <= maxSize else { throw ProjectError.invalid("The imported text exceeds \(maxSize) columns or rows.") }
        var e = Element(.surface, Box(p.x,p.y,max(1,width),max(1,rows.count)), name: "Imported text")
        e.text = rows.joined(separator: "\n")
        return e
    }
}

public func cellWidth(_ char: Character) -> Int {
    guard let scalar = char.unicodeScalars.first else { return 1 }
    if char.unicodeScalars.contains(where: { $0.value == 0xFE0F || $0.value == 0x20E3 }) { return 2 }
    let v = scalar.value
    return (0x1100...0x115F).contains(v) || (0x2E80...0xA4CF).contains(v) ||
        (0xAC00...0xD7A3).contains(v) || (0xF900...0xFAFF).contains(v) ||
        (0xFE10...0xFE6F).contains(v) || (0xFF01...0xFF60).contains(v) ||
        (0xFFE0...0xFFE6).contains(v) || (0x1F1E6...0x1FAFF).contains(v) || (0x20000...0x3FFFD).contains(v) ? 2 : 1
}
public func displayWidth(_ string: String) -> Int { string.reduce(0) { $0 + cellWidth($1) } }
public func normalizedText(_ string: String) -> String {
    let str = string.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
    var result = "", col = 0
    for c in str {
        if c == "\n" { col = 0; result.append(c) }
        else if c == "\t" { let n = 4 - col % 4; result += String(repeating: " ", count: n); col += n }
        else if !c.unicodeScalars.contains(where: { $0.value < 32 || (127...159).contains($0.value) }) {
            result.append(c); col += cellWidth(c)
        }
    }
    return result
}
