import Foundation

public func stepped(_ a: Cell, _ b: Cell, diagonal: Bool = false, limit: Int = 100_000) -> [Cell] {
    let dx = abs(b.x-a.x), dy = abs(b.y-a.y)
    guard dx + dy < limit else { return [] }
    let sx = a.x <= b.x ? 1 : -1, sy = a.y <= b.y ? 1 : -1
    var p = a, err = dx-dy, points = [a]
    while p != b {
        let twice = 2*err
        if twice > -dy {
            err -= dy; p.x += sx
            if !diagonal { points.append(p) }
        }
        if twice < dx { err += dx; p.y += sy }
        if points.last != p { points.append(p) }
    }
    return points
}

func segment(_ a: Cell, _ b: Cell, clip: Box?) -> [Cell] {
    guard a.x == b.x || a.y == b.y else { return [] }
    if a == b { return clip?.contains(a) == false ? [] : [a] }
    let horizontal = a.y == b.y
    let start = horizontal ? a.x : a.y, stop = horizontal ? b.x : b.y
    let range = Box(from: a, to: b)
    let area: Box
    if let clip { guard let c = range.intersection(clip) else { return [] }; area = c } else { area = range }
    let lo = horizontal ? area.x : area.y, hi = horizontal ? area.right : area.bottom
    guard hi-lo < 100_000 else { return [] }
    return stride(from: start <= stop ? lo : hi, through: start <= stop ? hi : lo, by: start <= stop ? 1 : -1)
        .map { horizontal ? Cell($0,a.y) : Cell(a.x,$0) }
}

extension Project {
    public func route(_ e: Element) -> [Cell] {
        let a = resolved(e.start), b = resolved(e.end)
        let lead = a.outward.map { a.cell + $0 } ?? a.cell
        let tail = b.outward.map { b.cell + $0 } ?? b.cell
        let stops = [lead] + e.waypoints + [tail]
        let obstacles = e.routing == .orthogonal && e.automatic ?
            layers().filter { ![.group,.line,.image].contains($0.kind) && !isHidden($0.id) }.map(\.box) : []
        var path = [a.cell]
        for (start, end) in zip(stops, stops.dropFirst()) {
            let part: [Cell]
            switch e.routing {
            case .orthogonal:
                let nearby = Box(from: start,to: end).expanded(by: 24)
                let blockers = obstacles.filter { $0.intersection(nearby) != nil && !$0.contains(start) && !$0.contains(end) }
                let horizontal = Cell(end.x,start.y), vertical = Cell(start.x,end.y)
                let mid = Cell((start.x+end.x)/2,start.y)
                let middle = Cell(mid.x,end.y)
                let candidates = [[start,mid,middle,end], [start,horizontal,end], [start,vertical,end]]
                if let direct = candidates.first(where: { route in
                    zip(route,route.dropFirst()).allSatisfy { p,q in !blockers.contains { $0.intersection(Box(from:p,to:q)) != nil } }
                }) { part = direct }
                else { part = detour(start,end,blockers,nearby) ?? candidates[0] }
            case .staircase, .diagonal: part = [start,end]
            }
            for p in part where path.last != p { path.append(p) }
        }
        if path.last != b.cell { path.append(b.cell) }
        return path
    }

    public func routeCells(_ e: Element, clip: Box? = nil) -> [Cell] {
        let points = route(e)
        if points.count == 1 { return clip?.contains(points[0]) == false ? [] : points }
        var result: [Cell] = []
        for (a,b) in zip(points, points.dropFirst()) {
            let part: [Cell]
            if e.routing == .orthogonal || a.x == b.x || a.y == b.y {
                part = segment(a,b,clip: clip)
            } else {
                // Use integer interpolation so long diagonal or staircase lines can be clipped without
                // enumerating the sections outside the viewport.
                part = clippedSteps(a,b,diagonal: e.routing == .diagonal,clip: clip)
            }
            result.append(contentsOf: result.last == part.first ? Array(part.dropFirst()) : part)
        }
        return result
    }
}

func clippedSteps(_ a: Cell, _ b: Cell, diagonal: Bool, clip: Box?) -> [Cell] {
    let horizontal = abs(b.x-a.x) >= abs(b.y-a.y)
    let dx = b.x-a.x, dy = b.y-a.y
    let major = horizontal ? dx : dy, minor = horizontal ? dy : dx, n = abs(major)
    guard n > 0 else { return [a] }
    let origin = horizontal ? a.x : a.y, sign = major > 0 ? 1 : -1
    var lo = 0, hi = n
    if let clip {
        let low = horizontal ? clip.x : clip.y, high = horizontal ? clip.right : clip.bottom
        lo = max(lo, sign > 0 ? low-origin : origin-high)
        hi = min(hi, sign > 0 ? high-origin : origin-low)
    }
    guard lo <= hi, hi-lo < 100_000 else { return [] }
    var result: [Cell] = []
    func point(_ i: Int, _ j: Int) -> Cell { horizontal ? Cell(a.x+i*sign,a.y+j) : Cell(a.x+j,a.y+i*sign) }
    func offset(_ i: Int) -> Int { (2*i*abs(minor)+n)/(2*n) * (minor < 0 ? -1 : 1) }
    for i in lo...hi {
        let current = offset(i), previous = offset(max(0,i-1))
        if !diagonal && previous != current {
            let p = point(i,previous)
            if clip?.contains(p) != false { result.append(p) }
        }
        let p = point(i,current)
        if clip?.contains(p) != false { result.append(p) }
    }
    return result
}

private func detour(_ a: Cell, _ b: Cell, _ boxes: [Box], _ region: Box) -> [Cell]? {
    // Bounded breadth-first search; compress each straight run into a single control point.
    let directions = [Cell(1,0),Cell(0,1),Cell(-1,0),Cell(0,-1)].sorted {
        let p = a+$0, q = a+$1
        return abs(p.x-b.x)+abs(p.y-b.y) < abs(q.x-b.x)+abs(q.y-b.y)
    }
    var queue = [a], prior = [a:a], i = 0
    while i < queue.count && prior.count < 8_000 {
        let p = queue[i]; i += 1
        if p == b {
            var result = [b], current = b, step = Cell.zero
            while current != a, let prev = prior[current] {
                let direction = current-prev
                if step != .zero && direction != step { result.append(current) }
                current = prev; step = direction
            }
            return Array((result + [a]).reversed())
        }
        for d in directions {
            let q = p+d
            if region.contains(q), prior[q] == nil, !boxes.contains(where: { $0.contains(q) }) { prior[q] = p; queue.append(q) }
        }
    }
    return nil
}

public func flood(from start: Cell, in box: Box, matching: (Cell) -> Bool, limit: Int = 150_000) -> [Cell]? {
    guard box.contains(start), matching(start) else { return [] }
    var queue = [start], seen: Set<Cell> = [start], i = 0
    let dirs = [Cell(1,0),Cell(0,1),Cell(-1,0),Cell(0,-1)]
    while i < queue.count {
        guard queue.count <= limit else { return nil }
        let p = queue[i]; i += 1
        for d in dirs {
            let q = p+d
            if box.contains(q), matching(q), seen.insert(q).inserted { queue.append(q) }
        }
    }
    return queue
}
