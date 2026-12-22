import Foundation

public enum Output: String, CaseIterable { case text = "txt", svg, png, json, markdown = "md", shell = "sh", python = "py", ruby = "rb" }
public struct ExportOptions {
    public var ascii = false
    public var trim = true
    public var prefix = ""
    public var suffix = ""
    public var scale = 2
    public var padding = 16
    public var foreground = "#1b2534"
    public var background = "#ffffff"
    public var grid = ""
    public var transparent = false
    public var region: Box?
    public init() {}
}

public func hexColor(_ string: String) -> String? {
    let value = string.hasPrefix("#") ? String(string.dropFirst()) : string
    guard value.utf8.count == 6, value.utf8.allSatisfy({
        (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0)
    }) else { return nil }
    return "#" + value.lowercased()
}

extension Project {
    public func export(_ format: Output, options: ExportOptions = .init()) throws -> Data {
        if format == .json { return try encoded() }
        let raster = try renderForExport(ascii:options.ascii,region:options.region)
        if format == .svg { return svgExport(raster,options) }
        if format == .png { throw ProjectError.invalid("PNG is rendered by the Rune host. Use pngScene(options:) to pass the grid to it.") }
        let content = raster.text(in:options.region ?? (options.trim ? nil : raster.clip),trim:options.trim)
        let rows = content.components(separatedBy:"\n")
        let commented = rows.map { options.prefix+$0+options.suffix }.joined(separator:"\n")
        let result: String
        switch format {
        case .markdown:
            let fence = String(repeating:"`",count:max(3,1+maxRun(commented,of:"`")))
            result = fence+"text\n"+commented+"\n"+fence
        case .shell:
            var marker = "GLYPHGRID"
            while commented.components(separatedBy:"\n").contains(marker) { marker += "_" }
            result = "cat <<'\(marker)'\n\(commented)\n\(marker)"
        case .python:
            let literals = commented.components(separatedBy:"\n").map { row in
                "    '"+row.replacingOccurrences(of:"\\",with:"\\\\").replacingOccurrences(of:"'",with:"\\'")+"',"
            }
            result = "diagram = '\\n'.join([\n"+literals.joined(separator:"\n")+"\n])"
        case .ruby:
            var marker = "GLYPHGRID"
            while commented.components(separatedBy:"\n").contains(marker) { marker += "_" }
            result = "diagram = <<'\(marker)'\n\(commented)\n\(marker)"
        default: result = commented
        }
        return Data((result+"\n").utf8)
    }
}

private func maxRun(_ s: String, of ch: Character) -> Int {
    var run = 0, best = 0
    for c in s { run = c == ch ? run+1 : 0; best = max(best,run) }
    return best
}
private func svgText(_ s: String) -> String {
    s.replacingOccurrences(of:"&",with:"&amp;").replacingOccurrences(of:"<",with:"&lt;")
        .replacingOccurrences(of:">",with:"&gt;").replacingOccurrences(of:"\"",with:"&quot;")
}

private func svgExport(_ raster: Raster,_ options: ExportOptions) -> Data {
    let b = options.region ?? (options.trim ? raster.contentBounds : raster.clip) ?? Box(0,0,1,1)
    let padding = max(0,min(512,options.padding)), cw = 9.03076, ch = 17.25
    let w = Int(ceil(Double(b.width)*cw))+padding*2, h = Int(ceil(Double(b.height)*ch))+padding*2
    let fg = hexColor(options.foreground) ?? "#000000", bg = hexColor(options.background) ?? "#ffffff"
    let grid = hexColor(options.grid)
    let marks = raster.pixels.filter { b.contains($0.key) && $0.value.span > 0 }.sorted {
        ($0.key.y,$0.key.x) < ($1.key.y,$1.key.x)
    }
    var body = "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"\(w)\" height=\"\(h)\" viewBox=\"0 0 \(w) \(h)\" role=\"img\">\n<title>GlyphGrid diagram</title>\n"
    if !options.transparent { body += "<rect width=\"100%\" height=\"100%\" fill=\"\(bg)\"/>\n" }
    if let grid {
        body += "<path fill=\"none\" stroke=\"\(grid)\" stroke-width=\"0.55\" d=\""
        for x in 0...b.width { body += "M\(Double(padding)+Double(x)*cw) \(padding)v\(Double(b.height)*ch)" }
        for y in 0...b.height { body += "M\(padding) \(Double(padding)+Double(y)*ch)h\(Double(b.width)*cw)" }
        body += "\"/>\n"
    }
    body += "<g font-family=\"Menlo, Consolas, monospace\" font-size=\"15\" fill=\"\(fg)\">\n"
    for (p,g) in marks {
        let ink = hexColor(g.ink).map { " fill=\"\($0)\"" } ?? ""
        let x = String(format:"%.3f",Double(padding)+Double(p.x-b.x)*cw)
        let y = String(format:"%.3f",Double(padding)+Double(p.y-b.y)*ch+13)
        body += "<text x=\"\(x)\" y=\"\(y)\"\(ink)>\(svgText(g.glyph))</text>\n"
    }
    body += "</g>\n</svg>\n"
    return Data(body.utf8)
}

extension Project {
    /// The host-independent Rune raster request. Text, Unicode cells, placement, and
    /// layer visibility are decided by GlyphCore; Rune handles the image pixels.
    public func pngScene(options: ExportOptions = .init()) throws -> [String:Any] {
        let r = try renderForExport(ascii:options.ascii,region:options.region)
        let b = options.region ?? (options.trim ? r.contentBounds : r.clip) ?? Box(0,0,1,1)
        let pad = max(0,min(512,options.padding)), scale = max(1,min(4,options.scale))
        let wp = (Int(ceil(Double(b.width)*9.03076))+2*pad)*scale
        let hp = (Int(ceil(Double(b.height)*17.25))+2*pad)*scale
        guard wp <= 16_384, hp <= 16_384, wp*hp <= 64_000_000, r.pixels.count <= 600_000 else {
            throw ProjectError.invalid("The PNG is too large. Reduce scale or choose a smaller region.")
        }
        let pixels: [[Any]] = r.pixels.filter { $0.value.span > 0 && b.contains($0.key) }
            .sorted { ($0.key.y,$0.key.x) < ($1.key.y,$1.key.x) }.map { p,v in [p.x,p.y,v.glyph,v.ink,v.span] }
        return ["box":[b.x,b.y,b.width,b.height],"pixels":pixels,"padding":pad,"scale":scale,
                "foreground":options.foreground,"background":options.background,"grid":options.grid,"transparent":options.transparent]
    }
}
