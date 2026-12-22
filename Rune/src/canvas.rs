use crate::engine::{Document, Glyph, GridBox, ImageScene};
use crate::{State, Theme, color, mono, txt};
use rune::{Color, Cursor, El, LineCap, Path, Phase, Shape, SurfaceFit, col, el, text};
use serde_json::json;

pub const CW: f32 = 9.03076;
pub const CH: f32 = 17.25;
const FONT: f32 = 15.;
fn origin(x: i32, y: i32, camera: [f32; 2], z: f32) -> (f32, f32) {
    (camera[0] + x as f32 * CW * z, camera[1] + y as f32 * CH * z)
}

// Each glyph is placed on a fixed grid by Rune. Regular ASCII runs are coalesced
// into one span when the selected font has the same advance as the cell.
fn draw_glyphs(
    mut root: El,
    glyphs: &[Glyph],
    camera: [f32; 2],
    z: f32,
    fg: Color,
    crop: Option<GridBox>,
) -> El {
    let f = mono(FONT * z).lh(CH * z);
    for (x, y, glyph, ink, _) in glyphs {
        if crop.is_some_and(|[l, t, w, h]| *x < l || *x >= l + w || *y < t || *y >= t + h) {
            continue;
        }
        let (x, y) = origin(*x, *y, camera, z);
        root = root.child(
            text(glyph)
                .font(f)
                .color(color(ink, fg))
                .h(CH * z)
                .absolute(x, y)
                .inert(),
        );
    }
    root
}

fn box_rect(b: GridBox, d: &Document) -> [f32; 4] {
    let (x, y) = origin(b[0], b[1], d.camera, d.zoom);
    [x, y, b[2] as f32 * CW * d.zoom, b[3] as f32 * CH * d.zoom]
}
fn outline(b: GridBox, d: &Document, t: &Theme, fill: bool) -> El {
    let [x, y, w, h] = box_rect(b, d);
    el().size(w, h)
        .border(1.2, t.accent)
        .fill(if fill {
            t.accent.alpha(0.13)
        } else {
            Color::TRANSPARENT
        })
        .absolute(x, y)
        .inert()
}
fn handle(x: f32, y: f32, t: &Theme, circle: bool) -> El {
    el().size(7.5, 7.5)
        .fill(t.canvas)
        .border(1.3, t.accent)
        .radius(if circle { 4. } else { 1.5 })
        .absolute(x - 3.75, y - 3.75)
        .inert()
}

pub fn view(s: &State, t: &Theme) -> El {
    let Some(d) = s.doc() else {
        return el().grow(1.).h_full().fill(t.canvas);
    };
    let scene = &d.scene;
    let mut inner = el().w_full().h_full().fill(t.canvas);
    if s.show_grid && d.zoom > 0.46 {
        let [l, top, w, h] = d.viewport(s.wh);
        let mut path = Path::new();
        for y in top..top + h {
            for x in l..l + w {
                let (px, py) = origin(x, y, d.camera, d.zoom);
                if px >= 0. && px <= s.wh[0] && py >= 0. && py <= s.wh[1] {
                    path = path
                        .move_to([px.round(), py.round()])
                        .line_to([px.round() + 0.6, py.round()]);
                }
            }
        }
        let dots = Shape::new().stroke_path(&path, 0.72, LineCap::Round, t.dots);
        inner = inner.child(
            el().key("grid-dots")
                .size(s.wh[0], s.wh[1])
                .shape(dots)
                .absolute(0., 0.)
                .inert(),
        );
    }
    for image in &scene.images {
        if let Some(pixels) = d.images.get(&image.id) {
            let [x, y, w, h] = box_rect(image.rect, d);
            inner = inner.child(
                el().key(format!("reference-{}", image.id))
                    .size(w, h)
                    .pixels_fit(pixels, SurfaceFit::Fill)
                    .opacity(image.alpha)
                    .absolute(x, y)
                    .inert(),
            );
        }
    }
    if s.show_guides {
        for g in &scene.guides {
            let (x, y) = origin(g.coordinate, g.coordinate, d.camera, d.zoom);
            let guide = if g.vertical {
                el().size(1., s.wh[1]).absolute(x, 0.)
            } else {
                el().size(s.wh[0], 1.).absolute(0., y)
            };
            inner = inner.child(guide.fill(t.teal.alpha(0.55)).inert());
        }
    }
    inner = draw_glyphs(inner, &scene.pixels, d.camera, d.zoom, t.ink, None);
    if scene.layers.is_empty() {
        let empty = col()
            .w_full()
            .h_full()
            .center()
            .gap(8.)
            .child(
                el().size(51., 51.)
                    .center()
                    .radius(12.)
                    .fill(t.accent.alpha(0.14))
                    .child(text("⌗").font(mono(30.)).color(t.accent)),
            )
            .child(txt("A grid for your ideas", 22., t.ink))
            .child(txt("Drag with Rectangle or Text to begin.", 12., t.muted))
            .child(txt(
                "Paste plain text, or choose an example from File.",
                12.,
                t.muted,
            ))
            .inert();
        inner = inner.child(empty.absolute(0., 0.));
    }
    for sel in &scene.controls {
        inner = inner.child(
            outline(sel.rect, d, t, false)
                .key(format!("selection-{}", sel.id))
                .opacity(if sel.locked { 0.5 } else { 1. }),
        );
        if !sel.locked && scene.controls.len() == 1 && s.tool == "Select" {
            if sel.kind == "Line" {
                for [cx, cy] in &sel.handles {
                    let (x, y) = origin(*cx, *cy, d.camera, d.zoom);
                    inner =
                        inner.child(handle(x + CW * d.zoom / 2., y + CH * d.zoom / 2., t, true));
                }
            } else if sel.kind != "Group" {
                let [x, y, w, h] = box_rect(sel.rect, d);
                for (a, b) in [(x, y), (x + w, y), (x + w, y + h), (x, y + h)] {
                    inner = inner.child(handle(a, b, t, false));
                }
            }
        }
    }
    for [ax, ay] in &scene.attachments {
        let (x, y) = origin(*ax, *ay, d.camera, d.zoom);
        inner =
            inner.child(handle(x + CW * d.zoom / 2., y + CH * d.zoom / 2., t, true).opacity(0.85));
    }
    if let Some(b) = scene.marquee {
        inner = inner.child(outline(b, d, t, true));
    }
    let [mx, my] = scene.magnetic;
    if mx.abs_diff(0) <= 1_000_000 {
        inner = inner.child(
            el().size(1., s.wh[1])
                .fill(t.accent.alpha(0.66))
                .absolute(origin(mx as i32, 0, d.camera, d.zoom).0, 0.)
                .inert(),
        );
    }
    if my.abs_diff(0) <= 1_000_000 {
        inner = inner.child(
            el().size(s.wh[0], 1.)
                .fill(t.accent.alpha(0.66))
                .absolute(0., origin(0, my as i32, d.camera, d.zoom).1)
                .inert(),
        );
    }
    if matches!(s.tool, "Pencil" | "Eraser" | "Picker" | "Fill") && s.pointer_in {
        inner = inner.child(outline([s.hover[0], s.hover[1], 1, 1], d, t, true));
    }
    let cursor = match s.tool {
        "Select" => Cursor::Default,
        "Pan" => Cursor::Grab,
        _ => Cursor::Crosshair,
    };
    let area = el().key("canvas").role("group").label("Character drawing canvas").focusable(true)
        .grow(1.).min_w(0.).min_h(0.).h_full().clip_rounded(0.)
        .cursor(if s.space {Cursor::Grab} else {cursor}).instant_changes().child(inner.inert())
        .on_layout(|s:&mut State, [_,_,w,h]| s.resize([w,h]))
        .pointer_buttons([rune::PointerButton::Middle])
        .on_pointer_move_local(|s:&mut State,e,_| {
            s.pointer_in = true;
            let Some(d) = s.doc() else { return };
            let cell = d.cell([e.x,e.y]);
            if s.hover != cell {
                s.hover = cell;
                if s.tool == "Connector" { s.do_cmd(json!({"op":"pointer","phase":"hover","cell":cell})); }
            }
        })
        .on_wheel(|s:&mut State,e,_| {
            if e.mods.cmd || e.mods.alt { s.zoom_at((e.dy*0.013).exp(),[e.x,e.y]); }
            else if let Some(d) = s.doc_mut() { d.camera[0] += e.dx; d.camera[1] += e.dy; s.frame(); }
            true
        })
        .on_magnify(|s:&mut State,e,_| { s.zoom_at(1.+e.delta,[e.x,e.y]); true })
        .on_drag(|s:&mut State, drag, tx| {
            if drag.phase == Phase::Down {
                tx.focus("canvas",false);
                s.panning = s.space || s.tool == "Pan" || tx.button() == rune::PointerButton::Middle;
                if let Some(d) = s.doc() { s.pan_start = d.camera; }
            }
            if s.panning {
                let initial = s.pan_start;
                if let Some(d) = s.doc_mut() {
                    if drag.cancelled() {d.camera = initial;} else {d.camera = [initial[0]+drag.dx,initial[1]+drag.dy];}
                }
                s.frame();
                if drag.phase == Phase::Up {s.panning = false;}
                return;
            }
            let phase = match drag.phase { Phase::Down => "down", Phase::Move => "move", Phase::Up if drag.cancelled() => "cancel", _ => "up" };
            let Some(d) = s.doc() else {return};
            let mut cell = d.cell([drag.x,drag.y]);
            let mut corner = None;
            if drag.phase == Phase::Down && s.tool == "Select" && d.scene.controls.len() == 1 {
                let e = &d.scene.controls[0];
                let [x,y,w,h] = box_rect(e.rect,d);
                for (i,(left,top)) in [(x,y),(x+w,y),(x+w,y+h),(x,y+h)].into_iter().enumerate() {
                    if (left-drag.x).hypot(top-drag.y) < 8. { corner=Some(i);break; }
                }
            }
            let active_corner = if drag.phase == Phase::Down {corner} else {s.resize_corner};
            if let Some(i)=active_corner {
                let offset = [if i==1 || i==2 {1.} else {0.},if i==2 || i==3 {1.} else {0.}];
                cell = d.cell([drag.x-offset[0]*CW*d.zoom*0.52,drag.y-offset[1]*CH*d.zoom*0.52]);
            }
            s.resize_corner = active_corner;
            let m = tx.mods();
            let result = s.do_cmd(json!({"op":"pointer","phase":phase,"tool":s.tool,"cell":cell,
                 "shift":m.shift,"alt":m.alt,"command":m.cmd,"clicks":drag.clicks,"resize":corner.is_some(),
                 "corner":corner.unwrap_or(0),"brush":s.brush,"snap":s.snap}));
            if drag.phase == Phase::Up {s.resize_corner=None;}
            s.hover=cell;
            if let Some(g) = result["picked"].as_str().filter(|g| !g.is_empty()) {
                s.choose_brush(g); s.notice = format!("Picked {g}");
            }
            if result.get("created").is_some() && !m.shift {s.tool="Select";}
            if let Some(id) = result["edit"].as_str() {s.edit_text(id,tx);}
        })
        .on_secondary_press(|s:&mut State,_,_| s.open_menu("Canvas"))
        .on_drop_files(|s:&mut State, paths, _| {
            for p in paths { s.drop_file(p); }
        });
    area
}

pub fn png_view(s: &ImageScene, _: &mut rune::Cx<ImageScene>) -> El {
    let [x, y, w, h] = s.rect;
    let pad = s.padding as f32;
    let bg = if s.transparent {
        Color::TRANSPARENT
    } else {
        color(&s.background, Color::WHITE)
    };
    let ox = pad - x as f32 * CW;
    let oy = pad - y as f32 * CH;
    let mut root = el().w_full().h_full().fill(bg).clip_rounded(0.);
    if !s.grid.is_empty() {
        let grid = color(&s.grid, Color::TRANSPARENT);
        for i in 0..=w {
            root = root.child(
                el().size(0.55, h as f32 * CH)
                    .absolute(pad + i as f32 * CW, pad)
                    .fill(grid),
            );
        }
        for i in 0..=h {
            root = root.child(
                el().size(w as f32 * CW, 0.55)
                    .absolute(pad, pad + i as f32 * CH)
                    .fill(grid),
            );
        }
    }
    draw_glyphs(
        root,
        &s.pixels,
        [ox, oy],
        1.,
        color(&s.foreground, Color::BLACK),
        Some(s.rect),
    )
}
