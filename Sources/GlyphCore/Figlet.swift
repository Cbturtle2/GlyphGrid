import Foundation
import JavaScriptCore

public enum Figlet {
    public static let layouts = ["Default", "Full", "Fitted", "Controlled smushing", "Universal smushing"]
    public static let builtins: [String] = Bundle.module.urls(forResourcesWithExtension: "flf", subdirectory: nil)?
        .map { $0.deletingPathExtension().lastPathComponent }.sorted { $0.localizedStandardCompare($1) == .orderedAscending } ?? []
    private static let lock = NSLock()
    private static var loaded = Set<String>()
    private static var results: [Key: [String]] = [:]
    private static let context: JSContext? = {
        guard let context = JSContext(), let url = Bundle.module.url(forResource:"figlet",withExtension:"cjs"),
              let source = try? String(contentsOf:url,encoding:.utf8) else { return nil }
        context.evaluateScript("var exports = {};")
        context.evaluateScript(source)
        context.evaluateScript("var driver = exports.figlet; driver.defaults({fetchFontIfMissing: false});")
        return context.exception == nil ? context : nil
    }()
    private struct Key: Hashable {
        var text: String
        var name: String
        var custom: String?
        var layout: String
        var width: Int?
    }

    public static func fontSource(_ data: Data) throws -> String {
        guard data.count <= 2_000_000,
              let string = String(data:data,encoding:.utf8) ?? String(data:data,encoding:.isoLatin1)
        else { throw ProjectError.invalid("This font exceeds 2 MB or has unsupported text encoding.") }
        return string
    }
    private static func validateHeader(_ text: String) throws {
        let lines = text.components(separatedBy:"\n")
        let fields = lines.first?.split(whereSeparator: \.isWhitespace) ?? []
        guard fields.count >= 6, fields[0].count == 6, fields[0].hasPrefix("flf2a") || fields[0].hasPrefix("tlf2a"),
              let height = Int(fields[1]), (1...64).contains(height),
              let comments = Int(fields[5]), (0...4000).contains(comments),
              lines.count >= 1+comments+height*95,
              !lines.contains(where: { $0.utf8.count > 4096 }) else {
            throw ProjectError.invalid("The file does not contain a supported FIGfont header and glyph table.")
        }
    }
    public static func validateFont(_ text: String) throws {
        try validateHeader(text)
        lock.lock(); defer { lock.unlock() }
        try parse("custom",text)
    }
    private static func parse(_ key: String, _ text: String) throws {
        guard let c = context else { throw ProjectError.invalid("The FIGlet renderer could not be loaded.") }
        c.exception = nil
        let value = c.objectForKeyedSubscript("driver")?.invokeMethod("parseFont",withArguments:[key,text])
        guard c.exception == nil, value?.isObject == true else {
            c.exception = nil; throw ProjectError.invalid("The FIGlet font glyphs could not be read.")
        }
    }

    public static func render(_ input: String, font: String, layout: String = "Default", width: Int? = nil, custom: [String: String] = [:]) throws -> [String] {
        let input = String(normalizedText(input).prefix(512))
        let source = custom[font]
        let width = width.map { max(2,min(4096,$0)) }
        let key = Key(text:input,name:font,custom:source,layout:layout,width:width)
        lock.lock(); defer { lock.unlock() }
        if let cached = results[key] { return cached }
        guard let c = context else { throw ProjectError.invalid("The FIGlet renderer could not be loaded.") }
        let name = source == nil ? font : "custom"
        if let source {
            try validateHeader(source)
            try parse(name,source)
        } else if !loaded.contains(name) {
            guard builtins.contains(name),
                  let url = Bundle.module.url(forResource:name,withExtension:"flf") else {
                throw ProjectError.invalid("FIGlet font “\(name)” was not found.")
            }
            try parse(name,fontSource(Data(contentsOf:url))); loaded.insert(name)
        }
        var opts: [String: Any] = ["font":name,"horizontalLayout":layout.lowercased(),"verticalLayout":"full","whitespaceBreak":true]
        if let width { opts["width"] = width }
        c.exception = nil
        let output = c.objectForKeyedSubscript("driver")?.invokeMethod("textSync",withArguments:[input,opts])
        guard c.exception == nil, output?.isString == true, let output = output?.toString() else {
            c.exception = nil; throw ProjectError.invalid("The banner could not be rendered with this font and width.")
        }
        let rows = output.components(separatedBy:"\n")
        if results.count >= 48 { results.removeAll(keepingCapacity:true) }
        results[key] = rows
        return rows
    }
}

func banner(_ text: String, font: String, layout: String, width: Int?, custom: [String: String]) -> [String] {
    (try? Figlet.render(text,font:font,layout:layout,width:width,custom:custom))
        ?? (try? Figlet.render(text,font:"Standard",width:width)) ?? normalizedText(text).components(separatedBy:"\n")
}
