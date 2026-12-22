# GlyphGrid user guide

## Canvas

A glyph occupies a grid cell; wide glyphs can occupy two. Drag with **Select**
to move layers or draw a selection around empty space. Shift-click adds or
removes layers from the selection. Click a group in the Layers panel to work with
it as a unit, or Command-click over a child in the canvas to select it directly.
Drag a selected shape’s corner to resize it.

Hold **Space** and drag to pan, or use the Pan tool. Scroll to move the viewport;
Command-scroll or pinch to zoom around the pointer. **⌘1** fits the diagram,
**⌘2** fits the selection, and **⌘0** restores 100%. Use **View → Focus Selection**
to temporarily isolate selected layers. **Esc** exits focus mode.

Alignment guides appear as you drag near another shape edge, center, or
persistent guide. Hold Option while moving to suppress snapping. Choose the
horizontal or vertical guide command from **View**, or add and edit guides in
the empty-selection inspector. Guides and attached images are editor aids and
are excluded from exported text and images.

## Tools

| Key | Tool | Use |
| --- | --- | --- |
| V | Select | Click, move, resize, or marquee-select. |
| H | Pan | Drag the viewport. |
| R | Rectangle | Draw a text box with optional border, fill, and shadow. |
| O | Ellipse | Draw an ellipse with the same style controls. |
| D | Diamond | Draw a decision or relationship node. |
| L | Connector | Drag between points on the grid or on shape edges. |
| T | Text | Add editable, aligned text to the grid. |
| B | Banner | Set text in a FIGlet font. |
| S | Surface | Start a layer of individual characters. |
| P | Pencil | Draw with the character shown in Characters. |
| E | Eraser | Clear cells of a layer. |
| F | Fill | Replace the contiguous cells that match the cell clicked. |
| I | Picker | Sample a visible character. |

Choose **File → Import Text** or paste Unicode plain text to create a surface.
Tabs expand to four-column stops. **File → Import Reference Image** (or dropping
an image file onto the canvas) adds a tracing layer. Edit its opacity in Style;
lock the layer to keep it from moving accidentally.

## Style and connectors

Press **Return** or double-click a layer to edit its text. Use the inspector to
adjust horizontal alignment, vertical placement, sweep direction, line order,
padding, wrapping, or the shift between lines. For banners, search and preview
the bundled fonts, or import a custom `.flf` or `.tlf`. Custom fonts are embedded
in the document so the file renders when shared.

Connectors may use orthogonal routes, stairs, or direct diagonals. Automatic
orthogonal routing works around nearby shapes; drag the endpoint handles to
reattach them, or Option-drag an endpoint to leave it free. Option-click a
selected line to add a waypoint, and Option-click its handle to remove one.
You can name a custom attachment point and position it along a shape edge. The
connector inspector lists both endpoint targets and offers arrows, diamonds,
dots, and crow’s feet. Set label text with Return or double-click, then adjust
its position along the line and offset.

Shape styles include light, heavy, rounded, double, and ASCII borders. **Dash**
and **Gap** are measured in cells, with a zero Dash making the stroke solid.
Clear a color with the small × button beside it to return to the default. Select
several shapes of the same type to style them together. Save frequently reused
styles from the **Style presets** menu.

## Layers, snippets, and undo

The Layers panel shows frontmost layers first. Drag a layer row to reorder or
move it between groups. Use the eye and lock buttons to hide or protect layers.
Group with **⌘G**, ungroup with **⇧⌘G**, and duplicate with **⌘D**. Grouped layers
move together, and duplicated groups keep links among their own shapes.
**Arrange → Align layers** lines up selected layers along an edge or center.
To space three or more shapes evenly, Shift-click their rows in Layers, then
choose **Arrange → Distribute horizontally** or **Distribute vertically**.
The outermost shapes stay put, and the gaps are measured edge to edge.
If the span does not divide evenly into grid cells, gaps can differ by one
cell. If there's no room for all the shapes, move the outermost ones farther
apart first.

Use the **Snippets** tab to insert sample diagrams and save parts of your own
diagrams for future use. Export a snippet when you want to share it as a diagram
file. Import a GlyphGrid file or a supported snippet package to add it to the
library.

Each drag or editing operation can be undone with **⌘Z** and redone with **⇧⌘Z**.
Use **File → Save** to write the editable document, or **Save as** to make a
copy. A tab with unsaved changes shows a dot. If the app is closed through
macOS while changes are pending, **File → Recover unsaved diagram** can reopen
the recovery copy.

## Export and migration

Use **Export** or **⌘E** to choose plain text, SVG, PNG, Markdown, shell,
Python, Ruby, or JSON. Export selected layers or enter crop coordinates; use
ASCII-only mode for terminals and source files with ASCII restrictions. For
comment blocks, use a line prefix or suffix. PNG and SVG support transparent
backgrounds, export colors, grid lines, and padding. PNG can export at 1×–4×.

Copy normally to put editable layers and a text fallback on the clipboard.
**⇧⌘C** copies text only and exports the full visible diagram if nothing is
selected. Paste between GlyphGrid windows to preserve groups and connections.

Open a `.monojson`, supported `.monopic`, or `.monosnippet` file from
**File → Open diagram**. The imported document is a new copy. Save it as `.glyphgrid` to
keep editing in GlyphGrid, or export it as text. Refer to the import notes if
any items need adjustment.
