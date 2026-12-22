# Architecture

The editor is a native Rune window. Rune draws the toolbars, modal dialogs,
inspector, text inputs, layer list, canvas primitives, tracing images, and
glyphs. Its accessibility tree and headless tool use the same views. macOS
supplies the title-bar buttons and the system Open/Save pickers. Finder document
events enter through a small Foundation adapter.

GlyphCore owns the versioned document and the character grid. It computes
routing, glyph widths, FIGlet layout, layer composition, and cropping without
knowing about the UI. The desktop app launches one local document session per
tab. The session serializes commands and their replies as newline-delimited
JSON over pipes. There is no socket or service. The Swift engine receives
canvas-space cells and reports clipped glyphs, selections, and guides. The
Rune frontend owns zoom, hit geometry in points, focus, controls, and view
state. The CLI also links GlyphCore.

The project, text, and SVG formats are serialized directly from the model or
grid. For PNG, both the editor and CLI request the same image scene and feed it
to the Rune executable's headless renderer.

### Local verification

Use `./scripts/swiftw run GlyphCoreChecks` for the document, routing, font,
import, and export checks. Run `./scripts/smoke-test` and
`./scripts/rune-smoke` after building the app. The Rune checks use a GPU and
save scratch documents and snapshots in a temporary directory. To inspect an
editor frame yourself:

```sh
dist/GlyphGrid.app/Contents/MacOS/GlyphGrid --theme dark \
  --size 1240x800 --snap rune-editor.png --tree rune-editor.json
```
