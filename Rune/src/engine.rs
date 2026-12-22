use base64::{Engine as _, engine::general_purpose::STANDARD};
use rune::Pixels;
use serde::{Deserialize, Serialize};
use serde_json::Value;
use std::{
    collections::HashMap,
    io::{BufRead, BufReader, Write},
    path::{Path, PathBuf},
    process::{Child, ChildStdin, ChildStdout, Command, Stdio},
};

pub type GridBox = [i32; 4];
pub type Cell = [i32; 2];
pub type Glyph = (i32, i32, String, String, u8);

#[derive(Default, Deserialize)]
#[serde(default)]
pub struct Scene {
    pub title: String,
    pub path: Option<String>,
    pub dirty: bool,
    pub undo: bool,
    pub redo: bool,
    pub bounds: Option<GridBox>,
    #[serde(rename = "selectionBounds")]
    pub selection_bounds: Option<GridBox>,
    pub selected: Vec<String>,
    pub objects: Vec<Value>,
    pub layers: Vec<Layer>,
    pub guides: Vec<Guide>,
    pub pixels: Vec<Glyph>,
    pub controls: Vec<Selection>,
    pub attachments: Vec<Cell>,
    pub images: Vec<Image>,
    pub marquee: Option<GridBox>,
    pub magnetic: [i64; 2],
    pub focused: bool,
    pub fonts: Vec<String>,
    pub snippets: Vec<String>,
    pub presets: Vec<String>,
    pub note: String,
}
#[derive(Deserialize)]
pub struct Layer {
    pub id: String,
    pub name: String,
    pub kind: String,
    pub hidden: bool,
    pub invisible: bool,
    pub locked: bool,
    pub blocked: bool,
    pub depth: usize,
}
#[derive(Deserialize)]
pub struct Guide {
    pub id: String,
    pub vertical: bool,
    pub coordinate: i32,
}
#[derive(Deserialize)]
pub struct Selection {
    pub id: String,
    #[serde(rename = "box")]
    pub rect: GridBox,
    pub kind: String,
    pub locked: bool,
    pub handles: Vec<Cell>,
}
#[derive(Deserialize)]
pub struct Image {
    pub id: String,
    #[serde(rename = "box")]
    pub rect: GridBox,
    pub alpha: f32,
    pub data: Option<String>,
}
#[derive(Clone, Deserialize, Serialize)]
pub struct ImageScene {
    #[serde(rename = "box")]
    pub rect: GridBox,
    pub pixels: Vec<Glyph>,
    pub padding: i32,
    pub scale: i32,
    pub foreground: String,
    pub background: String,
    pub grid: String,
    pub transparent: bool,
}

pub fn engine_path() -> Result<PathBuf, String> {
    if let Some(path) = std::env::var_os("GLYPHGRID_ENGINE") {
        return Ok(path.into());
    }
    let app = std::env::current_exe().map_err(|e| e.to_string())?;
    let base = app.parent().ok_or("Missing app location")?;
    let candidates = [
        base.join("../Resources/Engine/glyph-session"),
        base.join("glyph-session"),
        base.join("../../debug/glyph-session"),
        PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../.build/debug/glyph-session"),
    ];
    candidates.into_iter().find(|p| p.is_file()).ok_or(
        "The GlyphGrid diagram engine is missing. Rebuild the app with scripts/build-app.".into(),
    )
}

pub struct Engine {
    child: Child,
    input: ChildStdin,
    output: BufReader<ChildStdout>,
}

impl Engine {
    pub fn start() -> Result<Self, String> {
        let mut child = Command::new(engine_path()?)
            .stdin(Stdio::piped())
            .stdout(Stdio::piped())
            .stderr(Stdio::inherit())
            .spawn()
            .map_err(|e| format!("Could not start the diagram engine: {e}"))?;
        let input = child.stdin.take().unwrap();
        let output = BufReader::new(child.stdout.take().unwrap());
        Ok(Self {
            child,
            input,
            output,
        })
    }

    pub fn send(&mut self, req: Value) -> Result<Value, String> {
        serde_json::to_writer(&mut self.input, &req).map_err(|e| e.to_string())?;
        self.input.write_all(b"\n").map_err(|e| e.to_string())?;
        self.input.flush().map_err(|e| e.to_string())?;
        let mut response = String::new();
        self.output
            .read_line(&mut response)
            .map_err(|e| e.to_string())?;
        if response.is_empty() {
            return Err("The diagram engine exited unexpectedly.".into());
        }
        let result: Value =
            serde_json::from_str(&response).map_err(|e| format!("Invalid engine response: {e}"))?;
        if result["ok"].as_bool() != Some(true) {
            return Err(result["error"]
                .as_str()
                .unwrap_or("The command failed.")
                .into());
        }
        Ok(result)
    }
}
impl Drop for Engine {
    fn drop(&mut self) {
        let _ = self.child.kill();
        let _ = self.child.wait();
    }
}

pub struct Document {
    pub engine: Engine,
    pub scene: Scene,
    pub images: HashMap<String, Pixels>,
    pub camera: [f32; 2],
    pub zoom: f32,
    pub fit_on_layout: bool,
}

impl Document {
    pub fn new() -> Result<Self, String> {
        Ok(Self {
            engine: Engine::start()?,
            scene: Scene::default(),
            images: HashMap::new(),
            camera: [24., 28.],
            zoom: 1.,
            fit_on_layout: true,
        })
    }
    pub fn viewport(&self, wh: [f32; 2]) -> GridBox {
        let pos = self.cell([0., 0.]);
        let end = self.cell(wh);
        [
            pos[0] - 1,
            pos[1] - 1,
            (end[0] - pos[0] + 3).clamp(1, 800),
            (end[1] - pos[1] + 3).clamp(1, 800),
        ]
    }
    pub fn cell(&self, pos: [f32; 2]) -> Cell {
        let (cw, ch) = (crate::canvas::CW * self.zoom, crate::canvas::CH * self.zoom);
        [
            ((pos[0] - self.camera[0]) / cw)
                .floor()
                .clamp(-990000., 990000.) as i32,
            ((pos[1] - self.camera[1]) / ch)
                .floor()
                .clamp(-990000., 990000.) as i32,
        ]
    }
    pub fn perform(
        &mut self,
        mut request: Value,
        wh: [f32; 2],
        anchors: bool,
    ) -> Result<Value, String> {
        request["viewport"] = serde_json::json!(self.viewport(wh));
        if request.get("center").is_none() {
            request["center"] = serde_json::json!(self.cell([wh[0] / 2., wh[1] / 2.]));
        }
        request["knownImages"] = serde_json::json!(self.images.keys().collect::<Vec<_>>());
        request["attachmentPoints"] = serde_json::json!(anchors);
        let mut result = self.engine.send(request)?;
        if let Some(value) = result.get_mut("scene") {
            let scene: Scene = serde_json::from_value(value.take())
                .map_err(|e| format!("Invalid diagram scene: {e}"))?;
            self.images
                .retain(|id, _| scene.layers.iter().any(|e| &e.id == id));
            for img in &scene.images {
                if let Some(data) = &img.data
                    && let Ok(bytes) = STANDARD.decode(data)
                    && let Ok(decoded) =
                        image::load_from_memory_with_format(&bytes, image::ImageFormat::Png)
                {
                    let rgba = decoded.into_rgba8();
                    let p = Pixels::new();
                    p.set(rgba.width(), rgba.height(), rgba.into_raw());
                    self.images.insert(img.id.clone(), p);
                }
            }
            self.scene = scene;
        }
        Ok(result)
    }

    pub fn fit(&mut self, wh: [f32; 2], selected: bool) {
        let b = if selected {
            self.scene.selection_bounds.or(self.scene.bounds)
        } else {
            self.scene.bounds
        };
        if let Some([x, y, w, h]) = b {
            self.zoom = ((wh[0] - 86.) / (w as f32 * crate::canvas::CW))
                .min((wh[1] - 72.) / (h as f32 * crate::canvas::CH))
                .clamp(0.22, 2.25);
            self.camera = [
                wh[0] / 2. - (x as f32 + w as f32 / 2.) * crate::canvas::CW * self.zoom,
                wh[1] / 2. - (y as f32 + h as f32 / 2.) * crate::canvas::CH * self.zoom,
            ];
        } else {
            self.zoom = 1.;
            self.camera = [26., 28.];
        }
    }
    pub fn locate(&mut self, wh: [f32; 2]) {
        if let Some([x, y, w, h]) = self.scene.selection_bounds {
            self.camera = [
                wh[0] / 2. - (x as f32 + w as f32 / 2.) * crate::canvas::CW * self.zoom,
                wh[1] / 2. - (y as f32 + h as f32 / 2.) * crate::canvas::CH * self.zoom,
            ];
        }
    }
    pub fn zoom_at(&mut self, z: f32, p: [f32; 2]) {
        let next = z.clamp(0.22, 5.);
        let r = next / self.zoom;
        self.camera = [
            p[0] - (p[0] - self.camera[0]) * r,
            p[1] - (p[1] - self.camera[1]) * r,
        ];
        self.zoom = next;
    }
}

pub fn path_title(path: &Path) -> &str {
    path.file_stem()
        .and_then(|p| p.to_str())
        .unwrap_or("Untitled")
}
