import Foundation
import GlyphCore

let usage = """
Usage:
  glyphgrid export FILE [--format txt|svg|png|json|md|sh|py|rb] [-o FILE]
                    [--ascii] [--keep-spaces] [--prefix TEXT] [--suffix TEXT]
                    [--region X,Y,W,H] [--scale 1..4] [--padding N]
                    [--foreground HEX] [--background HEX] [--grid HEX] [--transparent]
  glyphgrid import FILE [-o FILE]       # UTF-8 text, diagram or snippet
  glyphgrid validate FILE
  glyphgrid example [pipeline|database|mindmap|banner] [-o FILE]
  glyphgrid fonts

Use '-' for standard input or output. Export defaults to Unicode text.
"""

func run(_ args: [String]) throws {
    guard let command = args.first, !["-h","--help","help"].contains(command) else { print(usage); return }
    if command == "--version" { print("GlyphGrid 1.0.0"); return }
    if command == "fonts" && args.count == 1 { print(Figlet.builtins.joined(separator:"\n")); return }
    func fail(_ message: String) -> ProjectError { .invalid(message + " Run glyphgrid --help for usage.") }
    var rest = Array(args.dropFirst())
    let input: String
    if let first = rest.first, !first.hasPrefix("--"), first != "-o" { input = rest.removeFirst() }
    else if command == "example" { input = "pipeline" }
    else { throw fail("A file is required.") }
    var options = ExportOptions(), output = "-", format: Output = .text
    while !rest.isEmpty {
        let flag = rest.removeFirst()
        if command != "export", flag != "-o", flag != "--output" { throw fail("Unexpected option \(flag).") }
        func value() throws -> String {
            guard !rest.isEmpty else { throw fail("Missing value for \(flag).") }
            return rest.removeFirst()
        }
        func number(_ range: ClosedRange<Int>) throws -> Int {
            guard let n = Int(try value()), range.contains(n) else { throw fail("Invalid value for \(flag).") }
            return n
        }
        func color() throws -> String {
            let s = try value()
            guard hexColor(s) != nil else { throw fail("Use a six-digit hex color for \(flag).") }
            return s
        }
        switch flag {
        case "--format", "-f":
            let f = try value()
            guard let parsed = Output(rawValue:f) else { throw fail("Unknown output format \(f).") }
            format = parsed
        case "--output", "-o":
            guard command != "validate" else { throw fail("Validate does not accept an output file.") }
            output = try value()
        case "--ascii": options.ascii = true
        case "--keep-spaces": options.trim = false
        case "--transparent": options.transparent = true
        case "--prefix": options.prefix = try value()
        case "--suffix": options.suffix = try value()
        case "--scale": options.scale = try number(1...4)
        case "--padding": options.padding = try number(0...512)
        case "--foreground": options.foreground = try color()
        case "--background": options.background = try color()
        case "--grid": options.grid = try color()
        case "--region":
            let vals = try value().split(separator:",").compactMap { Int($0) }
            guard vals.count == 4, (-1_000_000...1_000_000).contains(vals[0]), (-1_000_000...1_000_000).contains(vals[1]),
                  (1...8192).contains(vals[2]), (1...8192).contains(vals[3]) else { throw fail("Invalid region; expected x,y,width,height.") }
            options.region = Box(vals[0],vals[1],vals[2],vals[3])
        default: throw fail("Unknown option \(flag).")
        }
    }
    func read() throws -> Data {
        if input == "-" { return try FileHandle.standardInput.read(upToCount:80_000_001) ?? Data() }
        return try Data(contentsOf:URL(fileURLWithPath:input),options:.mappedIfSafe)
    }
    func readProject() throws -> Project {
        if input != "-", ObjectTableImport.extensions.contains(URL(fileURLWithPath:input).pathExtension.lowercased()) {
            let imported = try ObjectTableImport.read(URL(fileURLWithPath:input))
            for note in imported.notes { try FileHandle.standardError.write(contentsOf:Data("glyphgrid: \(note)\n".utf8)) }
            return imported.project
        }
        return try Project.decode(read())
    }
    let data: Data
    switch command {
    case "validate": _ = try readProject(); print("Valid GlyphGrid document"); return
    case "export":
        let project = try readProject()
        data = format == .png ? try renderPNG(project,options:options) : try project.export(format,options:options)
    case "import":
        if input != "-", ObjectTableImport.extensions.contains(URL(fileURLWithPath:input).pathExtension.lowercased()) {
            data = try readProject().encoded(); break
        }
        guard let str = String(data:try read(),encoding:.utf8) else { throw fail("Input must be UTF-8 text.") }
        var p = Project(); p.elements = [try Project.plainText(str)]
        try p.validate(); data = try p.encoded()
    case "example":
        guard let i = ["pipeline","database","mindmap","banner"].firstIndex(of:input) else { throw fail("Unknown example \(input).") }
        data = try Project.example(i).encoded()
    default: throw fail("Unknown command \(command).")
    }
    if output == "-" { try FileHandle.standardOutput.write(contentsOf:data) }
    else { try data.write(to:URL(fileURLWithPath:output),options:.atomic) }
}

do { try run(Array(CommandLine.arguments.dropFirst())) }
catch { FileHandle.standardError.write(Data("glyphgrid: \(error.localizedDescription)\n".utf8)); exit(1) }
