# GlyphGrid

GlyphGrid is an MIT-licensed macOS editor for ASCII and Unicode diagrams. Build
flowcharts, mind maps, ER diagrams, banners, and text art on a zoomable character
grid. Move a shape and its connectors follow. Copy the result into a README,
source comment, or terminal, or export it as an image.

```text
╭───────────╮         ╭───────────────╮         ╭───────────╮
│  CLIENT   ├────────→┤  API GATEWAY  ├────────→┤  WORKER   │
╰───────────╯         ╰───────┬───────╯         ╰───────────╯
                              │
                              ↓
                      ╭───────┴───────╮
                      │     CACHE     │
                      ╰───────────────╯
```

[Rune](https://github.com/anomalyco/rune)
renders the editor, character canvas, and PNG exports with its native GPU
backend. GlyphGrid runs locally, with no account or network service.

## Build and open

Requires macOS 13 or newer, Swift 5.9 or newer (Xcode 15 or Command Line Tools),
and Rust 1.99.1 via [rustup](https://rustup.rs/). The first build downloads a
checksum-pinned Rune revision and locked Cargo crates. After that, set
`GLYPHGRID_OFFLINE=1` for an offline rebuild.

```sh
git clone https://github.com/Cbturtle2/GlyphGrid.git
cd GlyphGrid
./scripts/build-app
open dist/GlyphGrid.app
```

The script creates an ad hoc signed app and a portable `dist/cli/` directory
containing the CLI, the Rune PNG renderer, font resources, and licenses. Keep
the files in that directory together if you move them. For a development
build, use `./scripts/build-app debug`. The app opens a sample diagram; use
**File → New diagram** for a blank tab.

![GlyphGrid editing a request pipeline in Rune](docs/GlyphGrid.png)

### Draw your first flowchart

1. Press **R** and drag a box. Double-click inside it to add text. Use **Style**
   to select a border and change the text alignment.
2. Add another box. Press **L**, then drag from the edge of one box to the other.
   Move either box and the line will follow. With the line selected, Option-click
   it to add a waypoint, or pick a terminal such as a crow’s foot in the inspector.
3. Press **⌘E** to preview and export. Use **⇧⌘C** to copy the diagram directly
   as text.

See the [user guide](docs/USER-GUIDE.md) for tools, shortcuts, snippets, imports,
and export options. Open [Request Pipeline](Examples/Request-Pipeline.glyphgrid)
to inspect an editable example.

## Command line

```sh
dist/cli/glyphgrid example database -o database.glyphgrid
dist/cli/glyphgrid export database.glyphgrid --ascii --prefix '# '
dist/cli/glyphgrid export database.glyphgrid --format svg -o database.svg
dist/cli/glyphgrid export database.glyphgrid --format png --scale 2 --transparent -o database.png
printf '[client] --> [server]\n' | dist/cli/glyphgrid import - -o migrated.glyphgrid
dist/cli/glyphgrid validate migrated.glyphgrid
```

Use `glyphgrid --help` for all options and `glyphgrid fonts` for the bundled
FIGlet fonts. The app and CLI share the same document model, character grid, text/SVG serializers,
and Rune PNG renderer.

## Import existing work

Open a diagram or snippet to edit supported layers, or import UTF-8 text to
keep the character layout. Review the import notes and save your copy as
`.glyphgrid`. See [features and file formats](docs/COMPATIBILITY.md) for
supported formats and conversion limits.

## Develop

The smoke tests use Python 3 and a Metal-capable Mac. Run them after building
the app. The core checks work without the editor.

```sh
./scripts/swiftw run GlyphCoreChecks
./scripts/build-app debug
./scripts/smoke-test
./scripts/rune-smoke
```

- `Sources/GlyphCore/` handles geometry, routing, text composition, fonts,
  serialization, and export.
- `Rune/src/` contains the editor's Rune views and input handling.
- `Sources/GlyphSession/` is the document engine used by those views.
- `Sources/GlyphCLI/` is the command-line interface.
- `Tests/GlyphCoreTests/` covers document and renderer behavior.

See [the architecture notes](docs/ARCHITECTURE.md) for more about the editor and renderer.

## License

GlyphGrid uses the [MIT License](LICENSE). See [third-party notices](THIRD-PARTY.md)
for Rune, the FIGlet renderer, and bundled fonts.
