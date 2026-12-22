# Features and file formats

| Workflow | GlyphGrid |
| --- | --- |
| Infinite character grid, ASCII art, flowcharts, mind maps | Pan a signed-coordinate grid, zoom, fit, select, and arrange editable layers. |
| Text layout | Horizontal and vertical alignment, wrapping, padding, four sweeps, reversed row order, line shift, editable borders. |
| Shapes | Rectangles, ellipses, diamonds, and surfaces; colored borders, fills, shadows, and dash patterns. |
| Line tool | Free or attached endpoints, automatic orthogonal routing, staircase and diagonal routes, dashes, waypoints, and labels. |
| ER diagrams | Optional and required one/many terminals, with orthogonal, diagonal, and hat variants. |
| FIGlet | 38 bundled fonts with redistribution notices, local FIGfont/TOIlet import, font browser, preview, fitting, and alignment. |
| Drawing and tracing | Pencil, eraser, contiguous fill, picker, character browser, and adjustable reference image layers. |
| Object management | Grouping, ordering, alignment, hiding, locking, focus mode, and multi-layer style editing. |
| Guides | Shape edge/center alignment, persistent guides, and snapping. |
| Snippets and presets | Local libraries, starter snippets, reusable selections, file import/export, and saved styles. |
| Clipboard, history, keyboard | Editable clipboard layers with a Unicode fallback, text-only copy, undo/redo, Rune menus, and single-key tools. |
| Export and automation | ASCII/Unicode, SVG, PNG, JSON, Markdown, shell, Python, Ruby; CLI and custom crop/export settings. |
| Document storage | Open multiple tabs, recover unsaved work, and save editable diagrams as versioned JSON in `.glyphgrid` files. |

## Importing other diagrams

GlyphGrid reads JSON object tables with header version 1 or 2. Open a
`.monojson` file, a `.monopic` file containing a compressed object table,
or a `.monosnippet` package containing `snippet-content.json`. Save the
imported copy as a `.glyphgrid` file to preserve further edits.

Check the import notes for skipped layers. Missing fonts, custom styles,
indirect attachments and connector routes can change the appearance of a
diagram. If you only need the characters, import a UTF-8 text export as
a surface layer. You can also load individual FIGfonts from local files.
