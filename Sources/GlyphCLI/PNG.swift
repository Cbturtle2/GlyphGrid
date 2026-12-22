import Foundation
import GlyphCore

func renderPNG(_ project: Project, options: ExportOptions) throws -> Data {
    let executable = URL(fileURLWithPath:CommandLine.arguments[0]).standardizedFileURL
    let folder = executable.deletingLastPathComponent()
    let env = ProcessInfo.processInfo.environment["GLYPHGRID_RENDERER"].map { URL(fileURLWithPath:$0) }
    let candidates = [env, folder.appendingPathComponent("glyphgrid-render"),
                      URL(fileURLWithPath:FileManager.default.currentDirectoryPath).appendingPathComponent(".build/rune-target/debug/glyphgrid-rune")]
    guard let renderer = candidates.compactMap({ $0 }).first(where: { FileManager.default.isExecutableFile(atPath:$0.path) }) else {
        throw ProjectError.invalid("Rune's image renderer is missing. Keep glyphgrid-render next to the CLI, or set GLYPHGRID_RENDERER.")
    }
    let frame = try JSONSerialization.data(withJSONObject:project.pngScene(options:options))
    let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("glyphgrid-export-\(UUID().uuidString)",isDirectory:true)
    try FileManager.default.createDirectory(at:scratch,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
    defer { try? FileManager.default.removeItem(at:scratch) }
    let output = scratch.appendingPathComponent("diagram.png")
    let request = scratch.appendingPathComponent("scene.json")
    try frame.write(to:request)
    let input = try FileHandle(forReadingFrom:request), errors = Pipe()
    defer { try? input.close() }
    let task = Process()
    task.executableURL = renderer; task.arguments = ["--render-png",output.path]
    task.standardInput = input; task.standardOutput = FileHandle.nullDevice; task.standardError = errors
    try task.run()
    let detail = errors.fileHandleForReading.readDataToEndOfFile()
    task.waitUntilExit()
    guard task.terminationStatus == 0, let data = try? Data(contentsOf:output), data.starts(with:[137,80,78,71,13,10,26,10]) else {
        throw ProjectError.invalid("Rune PNG export failed: \(String(decoding:detail.prefix(1024),as:UTF8.self).trimmingCharacters(in:.whitespacesAndNewlines))")
    }
    return data
}
