mod canvas;
mod engine;
mod panels;
mod platform;

use engine::{Cell, Document, ImageScene};
use rune::tok::TextStyle;
use rune::{
    App, AppSpec, Chrome, ClipboardContent, Color, Cursor, Cx, El, FileDialogOptions, Key,
    KeyEvent, TextEdit, Tx, col, el, row, text, text_input,
};
use serde_json::{Value, json};
use std::{
    collections::HashSet,
    io::Read,
    path::{Path, PathBuf},
    process::{Command, Stdio},
    sync::mpsc::{Receiver, channel},
    thread,
};

const TOOLS: [(&str, &str, &str); 13] = [
    ("Select", "V", "↖"),
    ("Pan", "H", "✥"),
    ("Rectangle", "R", "□"),
    ("Ellipse", "O", "○"),
    ("Diamond", "D", "◇"),
    ("Connector", "L", "↗"),
    ("Text", "T", "T"),
    ("Banner", "B", "Aᴀ"),
    ("Surface", "S", "▧"),
    ("Pencil", "P", "✎"),
    ("Eraser", "E", "◩"),
    ("Fill", "F", "▣"),
    ("Picker", "I", "⊙"),
];
const EXAMPLES: [&str; 4] = [
    "Request Pipeline",
    "Database Relationship",
    "Mind Map",
    "FIGlet Banner",
];
const CLIP_PREFIX: &str = "GLYPHGRID-FRAGMENT/1:";
const DOC_EXTENSIONS: &[&str] = &[
    "glyphgrid",
    "monojson",
    "monopic",
    "monosnippet",
    "json",
    "txt",
    "md",
    "asc",
];
#[derive(Clone, Copy, PartialEq)]
enum Panel {
    Style,
    Characters,
    Snippets,
}
#[derive(Clone)]
enum Dialog {
    None,
    Menu(&'static str),
    Text {
        id: String,
        title: String,
        fit: bool,
        banner: bool,
        font: String,
    },
    Field {
        title: String,
        action: Value,
        ty: &'static str,
    },
    Choices {
        title: String,
        rows: Vec<(String, Value)>,
        searchable: bool,
    },
    Export,
    Help,
    Message {
        title: String,
        detail: String,
    },
    Close(usize),
    CloseWindow,
}

#[derive(Clone)]
struct Export {
    format: &'static str,
    ascii: bool,
    trim: bool,
    selection: bool,
    transparent: bool,
    grid: bool,
    prefix: String,
    suffix: String,
    padding: i32,
    scale: i32,
    fg: String,
    bg: String,
    grid_color: String,
    crop: Option<[i32; 4]>,
}
impl Default for Export {
    fn default() -> Self {
        Self {
            format: "txt",
            ascii: false,
            trim: true,
            selection: false,
            transparent: false,
            grid: false,
            prefix: String::new(),
            suffix: String::new(),
            padding: 16,
            scale: 2,
            fg: "#253247".into(),
            bg: "#ffffff".into(),
            grid_color: "#dce0e8".into(),
            crop: None,
        }
    }
}
impl Export {
    fn req(&self, op: &str) -> Value {
        json!({"op":op,"format":self.format,"ascii":self.ascii,"trim":self.trim,"selection":self.selection,
               "transparent":self.transparent,"grid":if self.grid {&self.grid_color} else {""},
               "prefix":self.prefix,"suffix":self.suffix,"padding":self.padding,"scale":self.scale,
               "foreground":self.fg,"background":self.bg,"region":self.crop})
    }
}

struct State {
    documents: Vec<Document>,
    active: usize,
    wh: [f32; 2],
    tool: &'static str,
    panel: Panel,
    show_layers: bool,
    show_inspector: bool,
    show_grid: bool,
    show_guides: bool,
    appearance: &'static str,
    snap: bool,
    space: bool,
    pointer_in: bool,
    panning: bool,
    pan_start: [f32; 2],
    resize_corner: Option<usize>,
    hover: Cell,
    brush: String,
    recent: String,
    palette: &'static str,
    search: TextEdit,
    character_search: TextEdit,
    snippet_search: TextEdit,
    choose_search: TextEdit,
    searching: bool,
    collapsed: HashSet<String>,
    notice: String,
    dialog: Dialog,
    return_dialog: Option<Dialog>,
    editor: TextEdit,
    draft: TextEdit,
    banner_preview: String,
    export: Export,
    export_preview: String,
    export_status: Option<Receiver<Result<String, String>>>,
    waker: Option<rune::Waker>,
}
impl State {
    fn init() -> Self {
        Self::new(None)
    }
    fn new(path: Option<PathBuf>) -> Self {
        let mut s = Self {
            documents: Vec::new(),
            active: 0,
            wh: [720., 640.],
            tool: "Select",
            panel: Panel::Style,
            show_layers: true,
            show_inspector: true,
            show_grid: true,
            show_guides: true,
            appearance: "System",
            snap: true,
            space: false,
            pointer_in: false,
            panning: false,
            pan_start: [0., 0.],
            resize_corner: None,
            hover: [0, 0],
            brush: "█".into(),
            recent: "█◆─│".into(),
            palette: "Common",
            search: TextEdit::new(""),
            character_search: TextEdit::new(""),
            snippet_search: TextEdit::new(""),
            choose_search: TextEdit::new(""),
            searching: false,
            collapsed: HashSet::new(),
            notice: String::new(),
            dialog: Dialog::None,
            return_dialog: None,
            editor: TextEdit::new(""),
            draft: TextEdit::new(""),
            banner_preview: String::new(),
            export: Export::default(),
            export_preview: String::new(),
            export_status: None,
            waker: None,
        };
        match path {
            Some(path) => s.add_document(Some(path.as_path()), None),
            None => s.add_document(None, Some(0)),
        };
        s
    }
    fn doc(&self) -> Option<&Document> {
        self.documents.get(self.active)
    }
    fn doc_mut(&mut self) -> Option<&mut Document> {
        self.documents.get_mut(self.active)
    }
    fn add_document(&mut self, path: Option<&Path>, example: Option<usize>) {
        if self.documents.len() >= 16 {
            self.error("Close a tab before opening another.".into());
            return;
        }
        if let Some(path) = path
            && let Some(n) = self
                .documents
                .iter()
                .position(|d| d.scene.path.as_deref().map(Path::new) == Some(path))
        {
            self.active = n;
            self.frame();
            return;
        }
        let result = Document::new().and_then(|mut d| {
            let req = if let Some(p) = path {
                json!({"op":"open","path":p})
            } else if let Some(i) = example {
                json!({"op":"example","index":i})
            } else {
                json!({"op":"new"})
            };
            d.perform(req, self.wh, false)?;
            d.fit(self.wh, false);
            d.perform(json!({"op":"frame"}), self.wh, false)?;
            Ok(d)
        });
        match result {
            Ok(d) => {
                let note = d.scene.note.clone();
                self.documents.push(d);
                self.active = self.documents.len() - 1;
                self.notice.clear();
                self.dialog = Dialog::None;
                if !note.is_empty() {
                    self.dialog = Dialog::Message {
                        title: "Import notes".into(),
                        detail: note,
                    };
                }
            }
            Err(e) => self.error(e),
        }
    }
    fn error(&mut self, text: String) {
        self.notice = text.clone();
        if self.doc().is_none() {
            self.dialog = Dialog::Message {
                title: "GlyphGrid could not open".into(),
                detail: text,
            };
        }
    }
    fn resize(&mut self, wh: [f32; 2]) {
        let old = self.wh;
        if wh[0] < 75.
            || wh[1] < 80.
            || ((old[0] - wh[0]).abs() < 0.5 && (old[1] - wh[1]).abs() < 0.5)
        {
            return;
        }
        self.wh = wh;
        if let Some(d) = self.doc_mut() {
            if d.fit_on_layout {
                d.fit(wh, false);
                d.fit_on_layout = false;
            } else {
                d.camera[0] += (wh[0] - old[0]) / 2.;
                d.camera[1] += (wh[1] - old[1]) / 2.;
            }
        }
        self.frame();
    }
    fn do_cmd(&mut self, req: Value) -> Value {
        let wh = self.wh;
        let anchors = self.tool == "Connector";
        if let Some(d) = self.doc_mut() {
            match d.perform(req, wh, anchors) {
                Ok(v) => v,
                Err(e) => {
                    self.error(e);
                    Value::Null
                }
            }
        } else {
            Value::Null
        }
    }
    fn frame(&mut self) {
        self.do_cmd(json!({"op":"frame"}));
    }
    fn fit(&mut self, selected: bool) {
        let wh = self.wh;
        if let Some(d) = self.doc_mut() {
            d.fit(wh, selected);
        }
        self.frame();
    }
    fn zoom_at(&mut self, factor: f32, p: [f32; 2]) {
        if let Some(d) = self.doc_mut() {
            d.zoom_at(d.zoom * factor, p);
        }
        self.frame();
    }
    fn set_scale(&mut self, scale: f32) {
        let wh = self.wh;
        if let Some(d) = self.doc_mut() {
            d.zoom_at(scale, [wh[0] / 2., wh[1] / 2.]);
        }
        self.frame();
    }
    fn locate(&mut self) {
        let wh = self.wh;
        if let Some(d) = self.doc_mut() {
            d.locate(wh);
        }
        self.frame();
    }
    fn choose_tool(&mut self, tool: &'static str) {
        self.tool = tool;
        if matches!(tool, "Pencil" | "Eraser" | "Picker" | "Fill") {
            self.panel = Panel::Characters;
            self.show_inspector = true;
        } else if tool != "Pan" && tool != "Select" {
            self.panel = Panel::Style;
        }
        self.do_cmd(json!({"op":"pointer","phase":"cancel"}));
    }
    fn choose_brush(&mut self, brush: &str) {
        self.brush = brush.to_owned();
        self.recent = format!(
            "{brush}{}",
            self.recent
                .chars()
                .filter(|&c| !brush.contains(c))
                .collect::<String>()
        );
        self.recent = self.recent.chars().take(12).collect();
        if self.tool != "Fill" {
            self.choose_tool("Pencil");
        }
    }
    fn close_now(&mut self, i: usize) {
        if i < self.documents.len() {
            self.documents.remove(i);
            self.active = self
                .active
                .saturating_sub(usize::from(i < self.active))
                .min(self.documents.len().saturating_sub(1));
            self.dialog = Dialog::None;
            if self.documents.is_empty() {
                self.add_document(None, None);
            }
            self.frame();
        }
    }
    fn close_doc(&mut self, i: usize) {
        if self.documents.get(i).is_some_and(|d| d.scene.dirty) {
            self.dialog = Dialog::Close(i);
        } else {
            self.close_now(i);
        }
    }
    fn open_file(&mut self, tx: &mut Tx) {
        self.dialog = Dialog::None;
        let opts = FileDialogOptions {
            title: "Open diagram".into(),
            ..Default::default()
        }
        .filter("Diagrams and text", DOC_EXTENSIONS);
        tx.open_file(opts, |s: &mut Self, result, _| match result {
            Ok(Some(p)) => s.add_document(Some(&p), None),
            Ok(None) => {}
            Err(e) => s.error(e.to_string()),
        });
    }
    fn save(&mut self, tx: &mut Tx, as_new: bool, close: Option<usize>) {
        let i = close.unwrap_or(self.active);
        let Some(d) = self.documents.get(i) else {
            return;
        };
        let title = d.scene.title.clone();
        if !as_new && d.scene.path.is_some() {
            let wh = self.wh;
            match self.documents[i].perform(json!({"op":"save"}), wh, false) {
                Ok(_) => {
                    self.notice = format!("Saved {title}");
                    if close.is_some() {
                        self.close_now(i);
                    }
                }
                Err(e) => self.error(e),
            }
            return;
        }
        self.dialog = Dialog::None;
        let opts = FileDialogOptions {
            title: "Save GlyphGrid diagram".into(),
            file_name: Some(format!("{title}.glyphgrid")),
            ..Default::default()
        }
        .filter("GlyphGrid diagram", &["glyphgrid"]);
        tx.save_file(opts, move |s: &mut Self, result, _| match result {
            Ok(Some(p)) => {
                let p = ensure_ext(p, "glyphgrid");
                let wh = s.wh;
                if let Some(doc) = s.documents.get_mut(i) {
                    match doc.perform(json!({"op":"save","path":p}), wh, false) {
                        Ok(_) => {
                            s.notice = format!("Saved {}", engine::path_title(&p));
                            if close.is_some() {
                                s.close_now(i);
                            }
                        }
                        Err(e) => s.error(e),
                    }
                }
            }
            Ok(None) => {}
            Err(e) => s.error(e.to_string()),
        });
    }
    fn import_file(&mut self, tx: &mut Tx, op: &'static str) {
        self.dialog = Dialog::None;
        let (title, label, ext) = match op {
            "importFont" => (
                "Import FIGlet font",
                "FIGlet or TOIlet font",
                &["flf", "tlf"][..],
            ),
            "importImage" => (
                "Import reference image",
                "Images",
                &["png", "jpg", "jpeg", "gif", "tiff", "heic", "webp"][..],
            ),
            "snippet" => ("Import snippet", "Diagrams and snippets", DOC_EXTENSIONS),
            _ => (
                "Import plain text",
                "UTF-8 text",
                &["txt", "md", "asc", "nfo", "log"][..],
            ),
        };
        tx.open_file(
            FileDialogOptions {
                title: title.into(),
                ..Default::default()
            }
            .filter(label, ext),
            move |s: &mut Self, res, _| match res {
                Ok(Some(path)) => {
                    s.do_cmd(json!({"op":op,"path":path,"mode":"import"}));
                }
                Ok(None) => {}
                Err(e) => s.error(e.to_string()),
            },
        );
    }
    fn drop_file(&mut self, path: &Path) {
        let op = match path
            .extension()
            .and_then(|x| x.to_str())
            .map(str::to_ascii_lowercase)
            .as_deref()
        {
            Some("glyphgrid" | "monojson" | "monopic" | "monosnippet" | "json") => {
                self.add_document(Some(path), None);
                return;
            }
            Some("flf" | "tlf") => "importFont",
            Some("png" | "jpg" | "jpeg" | "gif" | "tif" | "tiff" | "heic" | "webp") => {
                "importImage"
            }
            _ => "importText",
        };
        let center = self.hover;
        self.do_cmd(json!({"op":op,"path":path,"center":center}));
    }
    fn copy(&mut self, tx: &mut Tx, cut: bool, text_only: bool) {
        let result = self.do_cmd(json!({"op":if cut {"cut"} else {"copy"},"textOnly":text_only}));
        if let Some(text) = result["text"].as_str() {
            let content = ClipboardContent::new(text);
            if let Some(fragment) = result["fragment"].as_str() {
                let escaped = text
                    .replace('&', "&amp;")
                    .replace('<', "&lt;")
                    .replace('>', "&gt;");
                // A harmless HTML comment carries the editable data alongside standard plain text.
                tx.copy_rich(
                    content
                        .with_html(format!(
                            "<!--{CLIP_PREFIX}{fragment}--><pre>{escaped}</pre>"
                        ))
                        .with_rtf(rtf_fragment(text, fragment)),
                );
            } else {
                tx.copy_rich(content);
            }
            self.notice = if cut {
                "Cut layers"
            } else {
                "Copied diagram text"
            }
            .into();
        }
    }
    fn paste(&mut self, c: &ClipboardContent) {
        if let Some(path) = c.files().first() {
            self.drop_file(path);
            return;
        }
        let fragment = c
            .rtf()
            .and_then(|h| h.split_once(CLIP_PREFIX))
            .and_then(|(_, d)| d.split('}').next())
            .or_else(|| {
                c.html()
                    .and_then(|h| h.split_once(CLIP_PREFIX))
                    .and_then(|(_, d)| d.split("-->").next())
            })
            .unwrap_or("");
        let image = c.image().map(|img| {
            base64::Engine::encode(&base64::engine::general_purpose::STANDARD, img.png())
        });
        self.do_cmd(json!({"op":"paste","text":c.text(),"fragment":fragment,"image":image}));
    }
    fn edit_text(&mut self, id: &str, tx: &mut Tx) {
        let value = self
            .doc()
            .and_then(|d| {
                d.scene
                    .objects
                    .iter()
                    .find(|v| v["id"].as_str() == Some(id))
            })
            .cloned();
        let Some(v) = value else {
            return;
        };
        let kind = v["kind"].as_str().unwrap_or("");
        if v["blocked"].as_bool() == Some(true) || matches!(kind, "Group" | "Reference image") {
            return;
        }
        let title = v["name"].as_str().unwrap_or("Shape").to_owned();
        let banner = kind == "Banner";
        self.editor = TextEdit::new(v["text"].as_str().unwrap_or(""));
        self.dialog = Dialog::Text {
            id: id.into(),
            title,
            fit: banner,
            banner,
            font: v["style"]["font"].as_str().unwrap_or("Standard").into(),
        };
        if banner {
            self.update_banner();
        }
        tx.focus("dialog/text", false);
    }
    fn apply_text(&mut self, tx: &mut Tx) {
        if let Dialog::Text { id, fit, .. } = &self.dialog {
            let result = self.do_cmd(
                json!({"op":"editText","id":id,"text":self.editor.text.as_str(),"fit":fit}),
            );
            if !result.is_null() {
                self.dialog = Dialog::None;
                tx.focus("canvas", false);
            }
        }
    }
    fn update_banner(&mut self) {
        if let Dialog::Text {
            font, banner: true, ..
        } = &self.dialog
        {
            let req = json!({"op":"fontPreview","text":self.editor.text.as_str(),"font":font,"only":true});
            let out = self.do_cmd(req);
            self.banner_preview = out["text"].as_str().unwrap_or("").into();
        }
    }
    fn edit_field(
        &mut self,
        title: &str,
        value: &str,
        action: Value,
        ty: &'static str,
        tx: &mut Tx,
    ) {
        self.draft = TextEdit::new(value);
        self.return_dialog = if matches!(self.dialog, Dialog::Export) {
            Some(Dialog::Export)
        } else {
            None
        };
        self.dialog = Dialog::Field {
            title: title.into(),
            action,
            ty,
        };
        tx.focus("dialog/value", false);
    }
    fn choices(&mut self, title: &str, rows: Vec<(String, Value)>, searchable: bool, tx: &mut Tx) {
        self.choose_search = TextEdit::new("");
        self.return_dialog = if matches!(self.dialog, Dialog::Export) {
            Some(Dialog::Export)
        } else {
            None
        };
        self.dialog = Dialog::Choices {
            title: title.into(),
            rows,
            searchable,
        };
        if searchable {
            tx.focus("dialog/choice-search", false);
        }
    }
    fn open_menu(&mut self, name: &'static str) {
        if matches!(self.dialog,Dialog::Menu(n) if n==name) {
            self.dialog = Dialog::None;
        } else {
            self.dialog = Dialog::Menu(name);
        }
    }
    fn local_action(&mut self, mut action: Value, edit: Option<&str>, tx: &mut Tx) {
        if let Some(edit) = edit {
            action["value"] = Value::String(edit.into());
        }
        if let Some(k) = action["local"].as_str() {
            let v = action["value"].as_str().unwrap_or("");
            match k {
                "format" => {
                    if let Some((code, _)) = panels::FORMATS.iter().find(|(code, _)| *code == v) {
                        self.export.format = code;
                    }
                }
                "crop" => {
                    self.export.crop = action["value"].as_str().and_then(|x| {
                        let values: Vec<i32> =
                            x.split(',').filter_map(|x| x.trim().parse().ok()).collect();
                        values.try_into().ok()
                    })
                }
                "prefix" => self.export.prefix = v.into(),
                "suffix" => self.export.suffix = v.into(),
                "background" => self.export.bg = v.into(),
                "foreground" => self.export.fg = v.into(),
                "gridColor" => self.export.grid_color = v.into(),
                "scale" => {
                    if let Ok(n) = v.parse::<i32>() {
                        self.export.scale = n.clamp(1, 4);
                    }
                }
                "padding" => {
                    if let Ok(n) = v.parse::<i32>() {
                        self.export.padding = n.clamp(0, 512);
                    }
                }
                "brush" => {
                    self.choose_brush(v);
                }
                "palette" => {
                    self.palette = match v {
                        "ASCII" => "ASCII",
                        "Box drawing" => "Box drawing",
                        "Blocks" => "Blocks",
                        "Arrows" => "Arrows",
                        "Geometric" => "Geometric",
                        "Math" => "Math",
                        _ => "Common",
                    }
                }
                "appearance" => {
                    self.appearance = match v {
                        "Dark" => "Dark",
                        "Light" => "Light",
                        _ => "System",
                    }
                }
                "snippetName" => {
                    self.do_cmd(json!({"op":"snippet","mode":"save","name":v}));
                }
                "styleName" => {
                    self.do_cmd(json!({"op":"stylePreset","mode":"save","name":v}));
                }
                "anchorName" => {
                    self.do_cmd(json!({"op":"point","name":v,"index":action["index"]}));
                }
                "anchorOffset" => {
                    if let Ok(n) = v.parse::<f64>() {
                        self.do_cmd(json!({"op":"point","offset":n/100.,"index":action["index"]}));
                    }
                }
                "guideCoordinate" => {
                    if let Ok(n) = v.parse::<i32>() {
                        self.do_cmd(json!({"op":"setGuide","coordinate":n,"id":action["id"]}));
                    }
                }
                _ => {}
            }
        } else if self.do_cmd(action).is_null() {
            return;
        }
        self.dialog = self.return_dialog.take().unwrap_or(Dialog::None);
        if matches!(self.dialog, Dialog::Export) {
            self.preview_export();
        } else {
            tx.focus("canvas", false);
        }
    }
    fn submit_field(&mut self, tx: &mut Tx) {
        let Dialog::Field { action, ty, .. } = &self.dialog else {
            return;
        };
        let mut action = action.clone();
        let typed = self.draft.text.as_str().to_owned();
        let val = match *ty {
            "int" => match typed.trim().parse::<i64>() {
                Ok(x) => json!(x),
                Err(_) => {
                    self.notice = "Enter a whole number.".into();
                    return;
                }
            },
            "number" => match typed.trim().parse::<f64>() {
                Ok(x) if x.is_finite() => json!(x),
                _ => {
                    self.notice = "Enter a number.".into();
                    return;
                }
            },
            "glyph" => json!(typed.chars().next().map(String::from).unwrap_or_default()),
            "color" => {
                if !typed.is_empty() && rune::color::hex(&typed).is_none() {
                    self.notice = "Enter a hex color, such as #657be0.".into();
                    return;
                }
                json!(typed)
            }
            _ => json!(typed),
        };
        action["value"] = val;
        if let Some(axis) = action["nudge"].as_u64() {
            let diff = action["value"].as_i64().unwrap_or(0) - action["old"].as_i64().unwrap_or(0);
            let delta = if axis == 0 { [diff, 0] } else { [0, diff] };
            action = json!({"op":"nudge","delta":delta});
        }
        self.local_action(action, None, tx);
    }
    fn show_export(&mut self) {
        self.dialog = Dialog::Export;
        self.preview_export();
    }
    fn preview_export(&mut self) {
        let mut q = self.export.req("exportPreview");
        q["only"] = json!(true);
        let result = self.do_cmd(q);
        self.export_preview = result["text"].as_str().unwrap_or("").to_owned();
    }
    fn copy_export(&mut self, tx: &mut Tx) {
        let mut q = self.export.req("exportPreview");
        q["only"] = json!(true);
        q["full"] = json!(true);
        let result = self.do_cmd(q);
        if let Some(text) = result["text"].as_str() {
            tx.copy(text);
            self.dialog = Dialog::None;
            self.notice = "Export copied".into();
        }
    }
    fn export_file(&mut self, tx: &mut Tx) {
        if self.export_status.is_some() {
            return;
        }
        let format = self.export.format;
        let title = self
            .doc()
            .map(|d| d.scene.title.as_str())
            .unwrap_or("Diagram");
        let opts = FileDialogOptions {
            title: "Export diagram".into(),
            file_name: Some(format!("{title}.{format}")),
            ..Default::default()
        }
        .filter("Export", &[format]);
        tx.save_file(opts, move |s: &mut Self, result, _| match result {
            Ok(Some(path)) => {
                let path = ensure_ext(path, format);
                if format == "png" {
                    let mut req = s.export.req("exportScene");
                    req["only"] = json!(true);
                    let r = s.do_cmd(req);
                    match serde_json::from_value::<ImageScene>(r["imageScene"].clone()) {
                        Ok(scene) => {
                            let (tx, rx) = channel();
                            s.export_status = Some(rx);
                            s.notice = "Rendering PNG…".into();
                            s.dialog = Dialog::None;
                            let waker = s.waker.clone();
                            thread::spawn(move || {
                                let result = render_png_subprocess(&scene, &path).map(|_| {
                                    format!(
                                        "Exported {}",
                                        path.file_name().unwrap_or_default().to_string_lossy()
                                    )
                                });
                                let _ = tx.send(result);
                                if let Some(waker) = waker {
                                    waker();
                                }
                            });
                        }
                        Err(_) => s.error("Could not prepare the PNG scene.".into()),
                    }
                } else {
                    let mut req = s.export.req("export");
                    req["path"] = json!(path);
                    req["only"] = json!(true);
                    if !s.do_cmd(req).is_null() {
                        s.dialog = Dialog::None;
                        s.notice = format!(
                            "Exported {}",
                            path.file_name().unwrap_or_default().to_string_lossy()
                        );
                    }
                }
            }
            Ok(None) => {}
            Err(e) => s.error(e.to_string()),
        });
    }
    fn share_snippet(&mut self, name: String, tx: &mut Tx) {
        let opts = FileDialogOptions {
            title: "Export snippet".into(),
            file_name: Some(format!("{name}.glyphgrid")),
            ..Default::default()
        }
        .filter("GlyphGrid diagram", &["glyphgrid"]);
        tx.save_file(opts,move |s:&mut Self,r,_|match r {
            Ok(Some(path))=>{s.do_cmd(json!({"op":"snippet","mode":"export","name":name,"path":ensure_ext(path,"glyphgrid")}));},
            Ok(None)=>{},Err(e)=>s.error(e.to_string())
        });
    }
    fn cancel(&mut self, tx: &mut Tx) {
        self.dialog = self.return_dialog.take().unwrap_or(Dialog::None);
        if matches!(self.dialog, Dialog::None) {
            tx.focus("canvas", false);
        }
    }
    fn open_recovery(&mut self, tx: &mut Tx) {
        let Some(dir) = recovery_folder() else {
            return;
        };
        if let Err(error) = std::fs::create_dir_all(&dir) {
            self.error(error.to_string());
            return;
        }
        let opts = FileDialogOptions {
            title: "Open a recovery copy".into(),
            directory: Some(dir),
            ..Default::default()
        }
        .filter("Recovered diagrams", &["glyphgrid"]);
        tx.open_file(opts, |s: &mut Self, r, _| match r {
            Ok(Some(p)) => s.add_document(Some(&p), None),
            Ok(None) => {}
            Err(e) => s.error(e.to_string()),
        });
    }
    fn auto_recover(&mut self) {
        // Keep user-authored work recoverable even when the system closes the window.
        let Some(dir) = recovery_folder() else {
            return;
        };
        if !self.documents.iter().any(|d| d.scene.dirty) || std::fs::create_dir_all(&dir).is_err() {
            return;
        }
        let stamp = std::time::SystemTime::now()
            .duration_since(std::time::UNIX_EPOCH)
            .unwrap_or_default()
            .as_millis();
        for (i, d) in self.documents.iter_mut().enumerate() {
            if !d.scene.dirty {
                continue;
            }
            let title = d
                .scene
                .title
                .chars()
                .map(|c| {
                    if c.is_ascii_alphanumeric() || c == '-' {
                        c
                    } else {
                        '-'
                    }
                })
                .take(42)
                .collect::<String>();
            let path = dir.join(format!("{title}-{stamp}-{i}.glyphgrid"));
            let _ = d.perform(
                json!({"op":"recover","path":path,"only":true}),
                self.wh,
                false,
            );
        }
    }
}

fn rtf_fragment(text: &str, fragment: &str) -> String {
    let mut rtf = format!(r"{{\rtf1\ansi\uc1{{\*\glyphgrid {CLIP_PREFIX}{fragment}}}");
    for u in text.encode_utf16() {
        use std::fmt::Write as _;
        match u {
            10 => rtf.push_str(r"\line "),
            92 | 123 | 125 => {
                rtf.push('\\');
                rtf.push(char::from_u32(u as u32).unwrap());
            }
            32..=126 => rtf.push(char::from_u32(u as u32).unwrap()),
            _ => {
                let _ = write!(rtf, r"\u{}?", u as i16);
            }
        }
    }
    rtf.push('}');
    rtf
}

fn recovery_folder() -> Option<PathBuf> {
    if let Some(p) = std::env::var_os("GLYPHGRID_LIBRARY") {
        return Some(PathBuf::from(p).join("Recovery"));
    }
    std::env::var_os("HOME")
        .map(|p| PathBuf::from(p).join("Library/Application Support/GlyphGrid/Recovery"))
}
fn ensure_ext(mut path: PathBuf, ext: &str) -> PathBuf {
    if path.extension().and_then(|e| e.to_str()) != Some(ext) {
        let filename = path.file_name().unwrap_or_default().to_string_lossy();
        path.set_file_name(format!("{filename}.{ext}"));
    }
    path
}
fn render_png_subprocess(scene: &ImageScene, path: &Path) -> Result<(), String> {
    let mark = std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .unwrap_or_default()
        .as_nanos();
    let scratch = path.with_file_name(format!(".glyphgrid-{}-{mark}.png", std::process::id()));
    let result = (|| {
        std::fs::OpenOptions::new()
            .write(true)
            .create_new(true)
            .open(&scratch)
            .map_err(|e| e.to_string())?;
        let mut child = Command::new(std::env::current_exe().map_err(|e| e.to_string())?)
            .arg("--render-png")
            .arg(&scratch)
            .stdin(Stdio::piped())
            .stdout(Stdio::null())
            .stderr(Stdio::piped())
            .spawn()
            .map_err(|e| e.to_string())?;
        let mut input = child.stdin.take().ok_or("Unable to open the renderer")?;
        let encoded = serde_json::to_writer(&mut input, scene);
        drop(input);
        let result = child.wait_with_output().map_err(|e| e.to_string())?;
        if let Err(e) = encoded {
            return Err(e.to_string());
        }
        if !result.status.success() || std::fs::metadata(&scratch).map_or(true, |f| f.len() < 32) {
            return Err(format!(
                "Rune could not write the PNG: {}",
                String::from_utf8_lossy(&result.stderr).trim()
            ));
        }
        std::fs::rename(&scratch, path).map_err(|e| e.to_string())
    })();
    if result.is_err() {
        let _ = std::fs::remove_file(&scratch);
    }
    result
}
fn render_cli(path: &Path) -> Result<(), String> {
    let mut data = Vec::new();
    std::io::stdin()
        .read_to_end(&mut data)
        .map_err(|e| e.to_string())?;
    let scene: ImageScene = serde_json::from_slice(&data).map_err(|e| e.to_string())?;
    let px = [
        (scene.rect[2] as f32 * canvas::CW + scene.padding as f32 * 2.).ceil(),
        (scene.rect[3] as f32 * canvas::CH + scene.padding as f32 * 2.).ceil(),
    ];
    let scale = scene.scale.clamp(1, 4) as f32;
    if px[0] * scale > 16_384.
        || px[1] * scale > 16_384.
        || px[0] * px[1] * scale * scale > 64_000_000.
    {
        return Err("PNG is too large. Choose a smaller region or lower the scale.".into());
    }
    let cfg = AppSpec {
        families: ("Inter", "Menlo, ui-monospace, monospace"),
        ..AppSpec::new(
            "GlyphGrid image",
            (px[0], px[1]),
            || unreachable!("image state passed to init"),
            canvas::png_view,
        )
    };
    let transparent = scene.transparent;
    App::new(cfg)
        .window_options(rune::WindowOptions {
            transparent,
            ..Default::default()
        })
        .args([
            "--snap".into(),
            path.to_string_lossy().into_owned(),
            "--size".into(),
            format!("{}x{}", px[0] as i32, px[1] as i32),
            "--scale".into(),
            scene.scale.to_string(),
        ])
        .init(move || scene)
        .run();
    Ok(())
}
fn poll(s: &mut State, _: f64, _: &mut Tx) -> bool {
    if let Some(result) = s.export_status.as_ref().and_then(|rx| rx.try_recv().ok()) {
        match result {
            Ok(note) => s.notice = note,
            Err(error) => s.error(error),
        }
        s.export_status = None;
        true
    } else {
        false
    }
}
fn key(s: &mut State, k: &KeyEvent, tx: &mut Tx) -> bool {
    let m = k.mods;
    if matches!(k.key, Key::Escape) {
        if !matches!(s.dialog, Dialog::None) {
            s.cancel(tx);
        } else if s.doc().is_some_and(|d| d.scene.focused) {
            s.do_cmd(json!({"op":"focus"}));
        } else {
            s.do_cmd(json!({"op":"pointer","phase":"cancel"}));
            s.do_cmd(json!({"op":"select","ids":[]}));
        }
        return true;
    }
    if let Key::Command(c) = k.key {
        match c {
            's' => s.save(tx, m.shift || m.alt, None),
            'n' => s.add_document(None, None),
            'o' => s.open_file(tx),
            'e' => s.show_export(),
            'w' => s.close_doc(s.active),
            'q' => {
                if s.documents.iter().any(|d| d.scene.dirty) {
                    s.dialog = Dialog::CloseWindow;
                } else {
                    tx.quit();
                }
            }
            'f' => {
                s.searching = true;
                s.show_layers = true;
                tx.focus("layer-search", false);
            }
            'z' if matches!(s.dialog, Dialog::None) => {
                s.do_cmd(json!({"op":if m.shift{"redo"}else{"undo"}}));
            }
            'g' => {
                s.do_cmd(json!({"op":if m.shift{"ungroup"}else{"group"}}));
            }
            'd' => {
                s.do_cmd(json!({"op":"duplicate"}));
            }
            'a' => {
                s.do_cmd(json!({"op":"selectAll"}));
            }
            'c' => s.copy(tx, false, m.shift),
            'x' => s.copy(tx, true, false),
            'v' => tx.read_clipboard(|s: &mut State, c, _| s.paste(c)),
            '0' => s.set_scale(1.),
            '1' => s.fit(false),
            '2' => s.fit(true),
            '3' => s.locate(),
            '4' => {
                s.do_cmd(json!({"op":"focus"}));
                s.fit(false);
            }
            '=' | '+' => s.zoom_at(1.25, [s.wh[0] / 2., s.wh[1] / 2.]),
            '-' => s.zoom_at(0.8, [s.wh[0] / 2., s.wh[1] / 2.]),
            '[' => {
                s.do_cmd(json!({"op":"order","where":"down"}));
            }
            ']' => {
                s.do_cmd(json!({"op":"order","where":"up"}));
            }
            _ => return false,
        }
        return true;
    }
    if !matches!(s.dialog, Dialog::None) {
        return false;
    }
    match &k.key {
        Key::Backspace | Key::Delete => {
            s.do_cmd(json!({"op":"delete"}));
        }
        Key::Left | Key::Up | Key::Right | Key::Down => {
            let n = if m.shift { 10 } else { 1 };
            let d = match k.key {
                Key::Left => [-n, 0],
                Key::Right => [n, 0],
                Key::Up => [0, -n],
                _ => [0, n],
            };
            if s.doc().is_some_and(|d| d.scene.selected.is_empty()) {
                if let Some(doc) = s.doc_mut() {
                    doc.camera[0] -= d[0] as f32 * canvas::CW * doc.zoom;
                    doc.camera[1] -= d[1] as f32 * canvas::CH * doc.zoom;
                }
                s.frame();
            } else {
                s.do_cmd(json!({"op":"nudge","delta":d}));
            }
        }
        Key::Enter => {
            let id = s
                .doc()
                .and_then(|d| d.scene.objects.first())
                .and_then(|v| v["id"].as_str())
                .map(str::to_owned);
            if let Some(id) = id {
                s.edit_text(&id, tx);
            }
        }
        Key::Text(t) if t == " " => s.space = true,
        Key::Text(t) if t == "?" => s.dialog = Dialog::Help,
        Key::Text(t) if !m.cmd && !m.ctrl && !m.alt => {
            if let Some((tool, _, _)) = TOOLS
                .iter()
                .find(|(_, code, _)| code.eq_ignore_ascii_case(t))
            {
                s.choose_tool(tool);
            } else {
                return false;
            }
        }
        _ => return false,
    }
    true
}

#[derive(Clone, Copy)]
struct Theme {
    dark: bool,
    canvas: Color,
    frame: Color,
    panel: Color,
    ink: Color,
    muted: Color,
    stroke: Color,
    accent: Color,
    soft: Color,
    dots: Color,
    teal: Color,
    white: Color,
}
impl Theme {
    fn new(dark: bool) -> Self {
        let pick = |a, b| color(if dark { a } else { b }, Color::BLACK);
        Self {
            dark,
            canvas: pick("#141a24", "#fafbf9"),
            frame: pick("#181e29", "#f4f5f8"),
            panel: pick("#1d2430", "#ffffff"),
            ink: pick("#ecf0f9", "#222b3c"),
            muted: pick("#a3afc2", "#5e687c"),
            stroke: pick("#333d50", "#e0e4ec"),
            accent: pick("#9daeff", "#4d62cb"),
            soft: pick("#293759", "#e8edfc"),
            dots: pick("#344052", "#d6dce6"),
            teal: pick("#75c8b5", "#3b9c88"),
            white: Color::WHITE,
        }
    }
}
fn color(s: &str, fallback: Color) -> Color {
    rune::color::hex(s).unwrap_or(fallback)
}
fn font(size: f32) -> TextStyle {
    TextStyle::new(size, 430.)
}
fn mono(size: f32) -> TextStyle {
    TextStyle::new(size, 400.)
        .mono()
        .features("'liga' 0, 'calt' 0")
}
fn txt(s: impl Into<String>, size: f32, c: Color) -> El {
    text(s).font(font(size)).color(c)
}
fn title(s: impl Into<String>, size: f32, c: Color) -> El {
    text(s).font(TextStyle::new(size, 650.)).color(c)
}
fn tag(s: impl Into<String>, c: Color) -> El {
    text(s).font(mono(10.).tracking(1.35)).color(c)
}
fn hline(t: &Theme) -> El {
    el().w_full().h(1.).fill(t.stroke)
}
fn vline(t: &Theme) -> El {
    el().w(1.).h_full().fill(t.stroke)
}
fn asm(c: Color, w: f32, h: f32) -> El {
    el().size(w, h).fill(c)
}
fn spacer() -> El {
    el().grow(1.).min_w(0.).min_h(0.)
}
fn button(
    key: impl Into<String>,
    label: impl Into<String>,
    t: &Theme,
    active: bool,
    run: impl Fn(&mut State, &mut Tx) + 'static,
) -> El {
    let key = key.into();
    let label = label.into();
    row()
        .key(key)
        .role("button")
        .label(&label)
        .focusable(true)
        .cursor(Cursor::Pointer)
        .h(29.)
        .px(9.)
        .center()
        .radius(6.)
        .fill(if active { t.soft } else { Color::TRANSPARENT })
        .hover(if active { t.soft } else { t.stroke.alpha(0.67) })
        .on_press_tx(run)
        .child(title(label, 11.5, if active { t.accent } else { t.ink }))
}
fn primary(key: &str, label: &str, t: &Theme, run: impl Fn(&mut State, &mut Tx) + 'static) -> El {
    let bg = color("#5469d9", t.accent);
    row()
        .key(key)
        .role("button")
        .label(label)
        .focusable(true)
        .cursor(Cursor::Pointer)
        .h(31.)
        .px(13.)
        .center()
        .radius(7.)
        .fill(bg)
        .hover(color("#677df2", bg))
        .on_press_tx(run)
        .child(title(label, 12., t.white))
}
fn field(t: &Theme, key: &str, edit: &TextEdit, placeholder: &str) -> El {
    text_input(edit, font(12.))
        .key(key)
        .label(placeholder)
        .single_line()
        .w_full()
        .h(31.)
        .px(8.)
        .radius(6.)
        .fill(t.canvas)
        .border(1., t.stroke)
        .color(t.ink)
        .caret(t.ink, t.accent.alpha(0.28))
        .placeholder(placeholder, t.muted)
}

fn view(s: &State, cx: &mut Cx<State>) -> El {
    let t = Theme::new(match s.appearance {
        "Dark" => true,
        "Light" => false,
        _ => cx.system_dark(),
    });
    cx.foreground(t.ink);
    let chrome = cx.titlebar_inset().max(63.);
    let head = row()
        .w_full()
        .h(48.)
        .items_center()
        .gap(5.)
        .px(10.)
        .fill(t.frame)
        .window_drag()
        .child(el().w(chrome).h(2.))
        .child(
            el().size(28., 27.)
                .radius(7.)
                .fill(color("#5469d9", t.accent))
                .center()
                .child(text("⌗").font(mono(19.)).color(t.white)),
        )
        .child(
            col()
                .gap(1.)
                .px(4.)
                .child(title("GlyphGrid", 14., t.ink))
                .child(tag("TEXT DIAGRAM STUDIO", t.muted)),
        )
        .child(spacer())
        .child(
            button("show-layers", "Layers", &t, s.show_layers, |s, _| {
                s.show_layers = !s.show_layers
            })
            .no_window_drag(),
        )
        .child(
            button(
                "show-inspector",
                "Inspector",
                &t,
                s.show_inspector,
                |s, _| s.show_inspector = !s.show_inspector,
            )
            .no_window_drag(),
        )
        .child(primary("export", "Export  ↗", &t, |s, _| s.show_export()).no_window_drag());

    let mut tabs = row()
        .w_full()
        .h(35.)
        .px(10.)
        .gap(5.)
        .items_center()
        .fill(t.frame);
    for (i, d) in s.documents.iter().enumerate() {
        let selected = s.active == i;
        let name = format!("{}{}", d.scene.title, if d.scene.dirty { " ●" } else { "" });
        tabs = tabs.child(
            row()
                .items_center()
                .h(28.)
                .radius(6.)
                .fill(if selected {
                    t.panel
                } else {
                    Color::TRANSPARENT
                })
                .child(button(
                    format!("document-{i}"),
                    name,
                    &t,
                    false,
                    move |s, _| {
                        s.active = i;
                        s.frame();
                    },
                ))
                .child(button(
                    format!("close-tab-{i}"),
                    "×",
                    &t,
                    false,
                    move |s, _| s.close_doc(i),
                )),
        );
    }
    tabs = tabs.child(button("new-tab", "+", &t, false, |s, _| {
        s.add_document(None, None)
    }));
    let menus = row()
        .w_full()
        .h(34.)
        .gap(2.)
        .px(9.)
        .items_center()
        .fill(t.panel)
        .children(["File", "Edit", "Arrange", "View", "Help"].map(|n| {
            button(
                format!("menu-{n}"),
                n,
                &t,
                matches!(s.dialog,Dialog::Menu(k) if k==n),
                move |s, _| {
                    if n == "Help" {
                        s.dialog = Dialog::Help;
                    } else {
                        s.open_menu(n);
                    }
                },
            )
        }));
    let mut tools = row()
        .w_full()
        .h(43.)
        .px(10.)
        .gap(4.)
        .items_center()
        .fill(t.frame);
    for (tool, key, symbol) in TOOLS {
        if ["Rectangle", "Pencil"].contains(&tool) {
            tools = tools.child(asm(t.stroke, 1., 20.));
        }
        tools = tools.child(
            button(
                format!("tool-{tool}"),
                symbol,
                &t,
                s.tool == tool,
                move |s, tx| {
                    s.choose_tool(tool);
                    tx.focus("canvas", false);
                },
            )
            .w(34.)
            .label(format!("{tool} ({key})"))
            .help(format!("{tool} · {key}")),
        );
    }
    tools = tools
        .child(spacer())
        .child(
            button("undo", "↶", &t, false, |s, _| {
                s.do_cmd(json!({"op":"undo"}));
            })
            .help("Undo · ⌘Z"),
        )
        .child(
            button("redo", "↷", &t, false, |s, _| {
                s.do_cmd(json!({"op":"redo"}));
            })
            .help("Redo · ⇧⌘Z"),
        )
        .child(asm(t.stroke, 1., 20.))
        .child(button("fit", "Fit", &t, false, |s, _| s.fit(false)).help("Fit diagram · ⌘1"));
    let mut split = row().w_full().grow(1.).min_h(0.).fill(t.panel);
    if s.show_layers {
        split = split.child(panels::layers(s, &t)).child(vline(&t));
    }
    split = split.child(canvas::view(s, &t));
    if s.show_inspector {
        split = split.child(vline(&t)).child(panels::inspector(s, &t));
    }
    let scene = s.doc().map(|d| &d.scene);
    let stat = scene
        .map(|d| {
            if d.selected.is_empty() {
                format!("{} layers", d.layers.len())
            } else {
                format!("{} selected", d.selected.len())
            }
        })
        .unwrap_or_default();
    let zoom = s
        .doc()
        .map(|d| (d.zoom * 100.).round() as i32)
        .unwrap_or(100);
    let footer = row()
        .w_full()
        .h(31.)
        .px(12.)
        .items_center()
        .gap(8.)
        .fill(t.frame)
        .child(el().size(6., 6.).radius(3.).fill(t.accent))
        .child(
            title(
                if s.notice.is_empty() {
                    s.tool
                } else {
                    &s.notice
                },
                11.,
                t.ink,
            )
            .max_w(700.)
            .truncate(),
        )
        .child(txt("·", 11., t.muted))
        .child(txt(stat, 11., t.muted))
        .child(spacer())
        .child(
            text(format!("X,Y  {}, {}", s.hover[0], s.hover[1]))
                .font(mono(10.))
                .color(t.muted),
        )
        .child(
            button("zoom", format!("{zoom}% ▾"), &t, false, |s, _| {
                s.open_menu("Zoom")
            })
            .help("Zoom and fit"),
        )
        .child(button("help", "?", &t, false, |s, _| {
            s.dialog = Dialog::Help
        }));
    let mut root = col()
        .w_full()
        .h_full()
        .fill(t.frame)
        .instant_changes()
        .on_key_up(|s: &mut State, key, _| {
            if matches!(&key.key,Key::Text(t) if t==" ") {
                s.space = false;
                true
            } else {
                false
            }
        })
        .on_paste_content(|s: &mut State, c, _| s.paste(c))
        .child(head)
        .child(hline(&t))
        .child(tabs)
        .child(hline(&t))
        .child(menus)
        .child(hline(&t))
        .child(tools)
        .child(hline(&t))
        .child(split)
        .child(hline(&t))
        .child(footer);
    if !matches!(s.dialog, Dialog::None) {
        root = root.child(panels::dialog(s, &t));
    }
    root
}

fn main() {
    let mut args: Vec<String> = std::env::args()
        .skip(1)
        .filter(|a| !a.starts_with("-psn_"))
        .collect();
    if args.first().is_some_and(|a| a == "--render-png") {
        let result = args
            .get(1)
            .ok_or("Missing PNG output path".into())
            .and_then(|p| render_cli(Path::new(p)));
        if let Err(e) = result {
            eprintln!("glyphgrid: {e}");
            std::process::exit(1);
        }
        return;
    }
    let path = if args.first().is_some_and(|a| a == "--document") && args.len() >= 2 {
        args.remove(0);
        Some(PathBuf::from(args.remove(0)))
    } else if args.first().is_some_and(|a| !a.starts_with('-')) {
        Some(PathBuf::from(args.remove(0)))
    } else {
        None
    };
    let spec = AppSpec {
        on_key: Some(key),
        poll: Some(poll),
        setup: Some(|s, w| s.waker = Some(w)),
        min_size: Some((810., 530.)),
        families: ("Inter", "Menlo, ui-monospace, monospace"),
        ..AppSpec::new("GlyphGrid", (1240., 800.), State::init, view)
    };
    let native = args.is_empty();
    let app = App::new(spec)
        .init(move || State::new(path))
        .args(args)
        .chrome(Chrome {
            full_size_content: true,
            traffic_lights: Some((11., 17.)),
            drag_regions: true,
        })
        .on_focus(|s, focused, _| {
            if !focused {
                s.space = false;
            }
        })
        .on_quit(|s, _| s.auto_recover())
        .on_close(|s, _| {
            if !rune::quitting() {
                s.auto_recover();
            }
        });
    if native {
        platform::install(app.handle());
    }
    app.run();
}
