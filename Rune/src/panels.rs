use super::*;
use rune::{Phase, ScrollSpec};

fn scroll(view: El) -> El {
    col()
        .w_full()
        .grow(1.)
        .min_h(0.)
        .min_w(0.)
        .scroll(ScrollSpec {
            stick_bottom: false,
        })
        .child(view)
}
fn section(title_text: &str, body: El, t: &Theme) -> El {
    col()
        .w_full()
        .child(
            col()
                .w_full()
                .gap(8.)
                .padding(12.)
                .child(tag(title_text.to_uppercase(), t.muted))
                .child(body),
        )
        .child(hline(t))
}
fn cols(body: impl IntoIterator<Item = El>) -> El {
    col().w_full().min_w(0.).gap(5.).children(body)
}
fn labelled(label: &str, control: El, t: &Theme) -> El {
    row()
        .w_full()
        .gap(6.)
        .items_center()
        .child(txt(label, 11., t.muted).w(100.).truncate())
        .child(control.grow(1.).min_w(0.))
}
fn check(
    key: &str,
    label: &str,
    checked: bool,
    t: &Theme,
    run: impl Fn(&mut State, &mut Tx) + 'static,
) -> El {
    row()
        .key(key)
        .role("checkbox")
        .label(label)
        .checked(checked)
        .focusable(true)
        .cursor(Cursor::Pointer)
        .w_full()
        .h(25.)
        .gap(7.)
        .items_center()
        .on_press_tx(run)
        .child(
            el().size(14., 14.)
                .radius(3.)
                .border(1., if checked { t.accent } else { t.stroke })
                .center()
                .fill(if checked { t.soft } else { t.canvas })
                .child(if checked {
                    title("✓", 10., t.accent)
                } else {
                    el()
                }),
        )
        .child(txt(label, 11.5, t.ink))
}
fn property(
    key: &str,
    label: &str,
    display: &str,
    t: &Theme,
    f: impl Fn(&mut State, &mut Tx) + 'static,
) -> El {
    let value = if display.is_empty() { "—" } else { display };
    labelled(
        label,
        row()
            .key(key)
            .role("button")
            .label(format!("{label}: {value}"))
            .focusable(true)
            .cursor(Cursor::Pointer)
            .h(27.)
            .items_center()
            .px(7.)
            .radius(5.)
            .fill(t.canvas)
            .border(1., t.stroke)
            .hover(t.stroke.alpha(0.55))
            .on_press_tx(f)
            .child(txt(value, 11.5, t.ink).truncate().grow(1.).min_w(0.))
            .child(txt("›", 12., t.muted)),
        t,
    )
}
fn edit_value(label: &str, key: &str, value: &str, ty: &'static str, req: Value, t: &Theme) -> El {
    let title = label.to_owned();
    let value = value.to_owned();
    property(key, label, &value.clone(), t, move |s, tx| {
        s.edit_field(&title, &value, req.clone(), ty, tx)
    })
}
fn json_text(x: &Value) -> String {
    if x.is_null() {
        String::new()
    } else if let Some(s) = x.as_str() {
        s.into()
    } else {
        x.to_string()
    }
}
fn prop(label: &str, key: &str, x: &Value, ty: &'static str, t: &Theme) -> El {
    edit_value(
        label,
        key,
        &json_text(x),
        ty,
        json!({"op":"set","field":key}),
        t,
    )
}
fn select_field(label: &str, key: &str, value: &str, choices: &[&str], t: &Theme) -> El {
    let heading = label.to_owned();
    let choices: Vec<_> = choices
        .iter()
        .map(|ch| (ch.to_string(), json!({"op":"set","field":key,"value":ch})))
        .collect();
    property(key, label, value, t, move |s, tx| {
        s.choices(&heading, choices.clone(), false, tx)
    })
}
fn toggle_field(label: &str, key: &str, value: bool, t: &Theme) -> El {
    let field = key.to_owned();
    check(key, label, value, t, move |s, _| {
        s.do_cmd(json!({"op":"set","field":field,"value":!value}));
    })
}
fn icon(kind: &str) -> &'static str {
    match kind {
        "Line" => "↗",
        "Rectangle" => "□",
        "Ellipse" => "○",
        "Diamond" => "◇",
        "Text" => "T",
        "Banner" => "Aᴀ",
        "Surface" => "▧",
        "Group" => "▤",
        "Reference image" => "▨",
        _ => "•",
    }
}
pub fn layers(s: &State, t: &Theme) -> El {
    let mut outer = col().key("layers").w(200.).h_full().min_h(0.).fill(t.panel);
    let mut header = col().w_full().gap(7.).padding(11.).child(
        row()
            .w_full()
            .items_center()
            .child(
                col()
                    .gap(2.)
                    .child(title("Layers", 14., t.ink))
                    .child(tag("TOP TO BOTTOM", t.muted)),
            )
            .child(spacer())
            .child(
                button("search-layers", "⌕", t, s.searching, |s, tx| {
                    s.searching = !s.searching;
                    if s.searching {
                        tx.focus("layer-search", false);
                    } else {
                        s.search = TextEdit::new("");
                    }
                })
                .help("Find layers"),
            )
            .child(button("layer-add", "+", t, false, |s, _| s.open_menu("Add")).help("Add layer")),
    );
    if s.searching {
        header = header.child(
            field(t, "layer-search", &s.search, "Filter layers")
                .on_edit(|s: &mut State| &mut s.search),
        );
    }
    outer = outer.child(header).child(hline(t));
    let mut list = col().key("layer-list").w_full().padding(6.).gap(2.);
    if let Some(doc) = s.doc() {
        let scene = &doc.scene;
        if scene.layers.is_empty() {
            list = list.child(
                col()
                    .h(100.)
                    .center()
                    .w_full()
                    .gap(5.)
                    .child(txt("▤", 24., t.muted))
                    .child(txt("No layers yet", 12., t.muted)),
            );
        }
        let query = s.search.text.as_str().to_lowercase();
        let mut collapsed_at: Option<usize> = None;
        let mut shown = Vec::new();
        for l in &scene.layers {
            if query.is_empty() {
                if let Some(depth) = collapsed_at {
                    if l.depth > depth {
                        continue;
                    } else {
                        collapsed_at = None;
                    }
                }
                if s.collapsed.contains(&l.id) {
                    collapsed_at = Some(l.depth);
                }
            } else if !l.name.to_lowercase().contains(&query) {
                continue;
            }
            shown.push(l);
        }
        let keys: Vec<_> = shown.iter().map(|l| l.id.clone()).collect();
        for (i, l) in shown.into_iter().enumerate() {
            let selected = scene.selected.contains(&l.id);
            let color = if l.invisible { t.muted } else { t.ink };
            let id = l.id.clone();
            let collapse = l.id.clone();
            let hide = l.id.clone();
            let lock = l.id.clone();
            let moving = l.id.clone();
            let order = keys.clone();
            let mut line = row()
                .key(format!("layer-{}", l.id))
                .w_full()
                .h(28.)
                .gap(2.)
                .px(3.)
                .items_center()
                .radius(5.)
                .role("row")
                .focus_selected(selected)
                .fill(if selected { t.soft } else { Color::TRANSPARENT });
            if l.depth > 0 {
                line = line.child(el().w(8. * l.depth.min(6) as f32));
            }
            if l.kind == "Group" {
                let open = !s.collapsed.contains(&l.id);
                line = line.child(
                    button(
                        format!("collapse-{id}"),
                        if open { "▾" } else { "▸" },
                        t,
                        false,
                        move |s, _| {
                            if !s.collapsed.insert(collapse.clone()) {
                                s.collapsed.remove(&collapse);
                            }
                        },
                    )
                    .w(15.)
                    .help("Expand or collapse group"),
                );
            }
            line = line.child(
                row()
                    .key(format!("select-{id}"))
                    .role("button")
                    .label(format!("Select layer {}", l.name))
                    .focusable(true)
                    .h(26.)
                    .grow(1.)
                    .min_w(0.)
                    .items_center()
                    .gap(5.)
                    .cursor(Cursor::Pointer)
                    .on_press_tx(move |s: &mut State, tx| {
                        let m = tx.mods();
                        s.do_cmd(json!({"op":"select","ids":[id],"toggle":m.shift||m.cmd}));
                        s.panel = Panel::Style;
                        tx.focus("canvas", false);
                    })
                    .child(
                        txt(
                            icon(&l.kind),
                            12.,
                            if selected { t.accent } else { t.muted },
                        )
                        .w(14.),
                    )
                    .child(txt(&l.name, 11.5, color).truncate().min_w(0.).grow(1.)),
            );
            line=line.child(button(format!("hide-{}",l.id),if l.hidden{"⊘"}else{"◉"},t,false,move|s,_|{
                s.do_cmd(json!({"op":"hide","ids":[hide]}));
            }).w(17.).help(if l.hidden{"Show layer"}else{"Hide layer"}))
                .child(button(format!("lock-{}",l.id),if l.blocked{"▪"}else{"▫"},t,false,move|s,_|{
                    s.do_cmd(json!({"op":"lock","ids":[lock]}));
                }).w(17.).help(if l.locked{"Unlock layer"}else{"Lock layer"}))
                .child(el().key(format!("reorder-{}",l.id)).size(13.,26.).center().cursor(Cursor::Grab).help("Drag to reorder")
                    .child(txt("⋮",12.,t.muted)).on_drag(move|s:&mut State,d,_|{
                        if d.phase==Phase::Up && !d.cancelled() && d.dy.abs()>14. {
                            let target=(i as isize+(d.dy/30.).round() as isize).clamp(0,order.len().saturating_sub(1) as isize) as usize;
                            if target!=i{s.do_cmd(json!({"op":"moveLayer","id":moving,"target":order[target]}));}
                        }
                    }));
            list = list.child(line);
        }
    }
    outer.child(scroll(list)).child(hline(t)).child(
        row()
            .w_full()
            .h(37.)
            .px(6.)
            .gap(1.)
            .items_center()
            .child(
                button("group-layer", "▤", t, false, |s, _| {
                    s.do_cmd(json!({"op":"group"}));
                })
                .help("Group selection"),
            )
            .child(
                button("layer-up", "↑", t, false, |s, _| {
                    s.do_cmd(json!({"op":"order","where":"up"}));
                })
                .help("Bring Forward"),
            )
            .child(
                button("layer-down", "↓", t, false, |s, _| {
                    s.do_cmd(json!({"op":"order","where":"down"}));
                })
                .help("Send Backward"),
            )
            .child(spacer())
            .child(
                button("delete-layer", "×", t, false, |s, _| {
                    s.do_cmd(json!({"op":"delete"}));
                })
                .help("Delete selection"),
            ),
    )
}
pub fn inspector(s: &State, t: &Theme) -> El {
    let options = [
        (Panel::Style, "Style"),
        (Panel::Characters, "Characters"),
        (Panel::Snippets, "Snippets"),
    ];
    let strip = row()
        .w_full()
        .h(43.)
        .px(8.)
        .items_center()
        .gap(3.)
        .children(options.map(|(p, n)| {
            button(format!("panel-{n}"), n, t, s.panel == p, move |s, _| {
                s.panel = p
            })
            .grow(1.)
        }));
    let body = match s.panel {
        Panel::Style => properties(s, t),
        Panel::Characters => chars(s, t),
        Panel::Snippets => snippets(s, t),
    };
    col()
        .key("inspector")
        .w(274.)
        .h_full()
        .min_h(0.)
        .fill(t.panel)
        .child(strip)
        .child(hline(t))
        .child(body)
}
fn properties(s: &State, t: &Theme) -> El {
    let Some(d) = s.doc() else { return el() };
    let scene = &d.scene;
    let mut body = col().w_full();
    let obj = scene
        .objects
        .iter()
        .find(|x| x["blocked"] != true)
        .or(scene.objects.first());
    let editable: Vec<_> = scene
        .objects
        .iter()
        .filter(|x| x["blocked"] != true)
        .collect();
    let Some(e) = obj else {
        let cues = [
            ("Drag on canvas to draw.", "↖"),
            ("Hold Space and drag to pan.", "↔"),
            ("Double-click a shape to edit text.", "T"),
        ];
        let appearance = s.appearance;
        let mut guides = col().w_full().gap(5.).child(
            row()
                .gap(3.)
                .child(button(
                    "add-horizontal-guide",
                    "+ Horizontal",
                    t,
                    false,
                    |s, _| {
                        s.do_cmd(json!({"op":"guide","coordinate":s.hover[1],"vertical":false}));
                    },
                ))
                .child(button(
                    "add-vertical-guide",
                    "+ Vertical",
                    t,
                    false,
                    |s, _| {
                        s.do_cmd(json!({"op":"guide","coordinate":s.hover[0],"vertical":true}));
                    },
                )),
        );
        for g in &scene.guides {
            let id = g.id.clone();
            let axis = if g.vertical { "X" } else { "Y" };
            guides = guides.child(
                row()
                    .w_full()
                    .gap(4.)
                    .items_center()
                    .child(
                        edit_value(
                            axis,
                            &format!("guide-{}", g.id),
                            &g.coordinate.to_string(),
                            "text",
                            json!({"local":"guideCoordinate","id":g.id}),
                            t,
                        )
                        .grow(1.),
                    )
                    .child(button(
                        format!("remove-guide-{}", g.id),
                        "×",
                        t,
                        false,
                        move |s, _| {
                            s.do_cmd(json!({"op":"removeGuide","id":id}));
                        },
                    )),
            );
        }
        return scroll(
            body.child(section(
                "Canvas",
                cols([
                    property("theme", "Appearance", appearance, t, |s, tx| {
                        s.choices(
                            "Canvas appearance",
                            ["System", "Light", "Dark"]
                                .map(|n| (n.into(), json!({"local":"appearance","value":n})))
                                .into(),
                            false,
                            tx,
                        )
                    }),
                    check("show-grid", "Show grid", s.show_grid, t, |s, _| {
                        s.show_grid = !s.show_grid
                    }),
                    check("show-guides", "Show guides", s.show_guides, t, |s, _| {
                        s.show_guides = !s.show_guides
                    }),
                    check("snap", "Snap to edges and guides", s.snap, t, |s, _| {
                        s.snap = !s.snap
                    }),
                ]),
                t,
            ))
            .child(section("Guides", guides, t))
            .child(section(
                "Quick start",
                cols(cues.map(|(str, i)| {
                    row()
                        .gap(7.)
                        .items_center()
                        .child(txt(i, 12., t.accent).w(14.))
                        .child(txt(str, 11., t.muted))
                }))
                .child(button(
                    "shortcuts-link",
                    "Keyboard shortcuts",
                    t,
                    false,
                    |s, _| s.dialog = Dialog::Help,
                )),
                t,
            )),
        );
    };
    let kind = e["kind"].as_str().unwrap_or("");
    let style = &e["style"];
    let same_kind = editable.iter().all(|v| v["kind"] == e["kind"]);
    let one = scene.selected.len() == 1;
    let style_name = if one {
        kind.to_owned()
    } else {
        format!("{} selected", scene.selected.len())
    };
    let summary = cols([
        row()
            .w_full()
            .items_center()
            .gap(6.)
            .child(
                el().size(31., 30.)
                    .radius(6.)
                    .fill(t.soft)
                    .center()
                    .child(txt(icon(kind), 17., t.accent)),
            )
            .child(if one {
                edit_value(
                    "Name",
                    "layer-name",
                    e["name"].as_str().unwrap_or(""),
                    "text",
                    json!({"op":"set","field":"name"}),
                    t,
                )
                .grow(1.)
            } else {
                title(if same_kind { kind } else { "Mixed layers" }, 12., t.ink)
            }),
        row()
            .w_full()
            .gap(2.)
            .child(button("locate-selection", "Locate", t, false, |s, _| {
                s.locate()
            }))
            .child(button("fit-selection", "Fit", t, false, |s, _| s.fit(true)))
            .child(button(
                "focus-selection",
                "Focus",
                t,
                scene.focused,
                |s, _| {
                    s.do_cmd(json!({"op":"focus"}));
                    s.fit(false);
                },
            )),
    ]);
    body = body.child(section(&style_name, summary, t));
    if editable.is_empty() {
        return scroll(body.child(section(
            "Locked",
            txt("Unlock this layer to edit its contents.", 11., t.muted),
            t,
        )));
    }
    if one && let Some([x, y, w, h]) = scene.selection_bounds {
        let mut geo = cols([
            edit_value(
                "X",
                "geometry-x",
                &x.to_string(),
                "int",
                json!({"nudge":0,"old":x}),
                t,
            ),
            edit_value(
                "Y",
                "geometry-y",
                &y.to_string(),
                "int",
                json!({"nudge":1,"old":y}),
                t,
            ),
        ]);
        if !matches!(kind, "Line" | "Group") {
            geo = geo
                .child(edit_value(
                    "Width",
                    "geometry-w",
                    &w.to_string(),
                    "int",
                    json!({"op":"set","field":"box.width"}),
                    t,
                ))
                .child(edit_value(
                    "Height",
                    "geometry-h",
                    &h.to_string(),
                    "int",
                    json!({"op":"set","field":"box.height"}),
                    t,
                ));
        }
        body = body.child(section("Geometry", geo, t));
    }
    if !same_kind {
        return scroll(
            body.child(section(
                "Arrange",
                txt(
                    "Align, distribute, group, or reorder the selection from Arrange.",
                    11.,
                    t.muted,
                )
                .wrap(),
                t,
            )),
        );
    }
    if kind == "Group" {
        return scroll(body.child(section(
            "Group",
            button("ungroup", "Ungroup", t, false, |s, _| {
                s.do_cmd(json!({"op":"ungroup"}));
            }),
            t,
        )));
    }
    if kind == "Reference image" {
        return scroll(body.child(section(
            "Reference",
            prop("Opacity (0–1)", "opacity", &e["opacity"], "number", t),
            t,
        )));
    }
    let borders = ["None", "Light", "Rounded", "Heavy", "Double", "ASCII"];
    let mut appearance = cols([
        select_field(
            "Border",
            "style.border",
            style["border"].as_str().unwrap_or("None"),
            &borders,
            t,
        ),
        prop(
            "Border color",
            "style.borderInk",
            &style["borderInk"],
            "color",
            t,
        ),
    ]);
    if kind != "Line" {
        appearance = appearance
            .child(prop(
                "Fill character",
                "style.fill",
                &style["fill"],
                "glyph",
                t,
            ))
            .child(prop(
                "Fill color",
                "style.fillInk",
                &style["fillInk"],
                "color",
                t,
            ))
            .child(toggle_field(
                "Opaque background",
                "style.opaque",
                style["opaque"] == true,
                t,
            ))
            .child(prop(
                "Shadow character",
                "style.shadow",
                &style["shadow"],
                "glyph",
                t,
            ));
        if style["shadow"] != "" {
            appearance = appearance
                .child(prop(
                    "Shadow color",
                    "style.shadowInk",
                    &style["shadowInk"],
                    "color",
                    t,
                ))
                .child(prop(
                    "Shadow X",
                    "style.shadowOffset.x",
                    &style["shadowOffset"]["x"],
                    "int",
                    t,
                ))
                .child(prop(
                    "Shadow Y",
                    "style.shadowOffset.y",
                    &style["shadowOffset"]["y"],
                    "int",
                    t,
                ));
        }
    }
    appearance = appearance
        .child(prop("Dash", "style.dashOn", &style["dashOn"], "int", t))
        .child(prop("Gap", "style.dashOff", &style["dashOff"], "int", t));
    if kind != "Line" {
        let mut presets:Vec<_>=[("Rounded node","Rounded",true),("ASCII box","ASCII",true),("Double border","Double",false),("Plain text","None",false)]
            .map(|(n,b,o)|(n.into(),json!({"op":"setMany","fields":[{"field":"style.border","value":b},{"field":"style.opaque","value":o}]}))).into();
        for name in &scene.presets {
            presets.push((name.clone(), json!({"op":"stylePreset","name":name})))
        }
        appearance = appearance.child(
            row()
                .gap(2.)
                .child(button(
                    "style-presets",
                    "Presets…",
                    t,
                    false,
                    move |s, tx| s.choices("Style presets", presets.clone(), false, tx),
                ))
                .child(button("save-style", "Save style…", t, false, |s, tx| {
                    s.edit_field(
                        "Save shape style",
                        "",
                        json!({"local":"styleName"}),
                        "text",
                        tx,
                    )
                })),
        );
    }
    body = body.child(section("Appearance", appearance, t));
    if kind == "Line" {
        let tips = [
            "None",
            "Arrow",
            "Triangle",
            "Diamond",
            "Hollow diamond",
            "Circle",
            "Dot",
            "Exactly one",
            "Zero or one",
            "One or many",
            "Zero or many",
        ];
        let mut opts = cols([
            select_field(
                "Route",
                "routing",
                e["routing"].as_str().unwrap_or("Orthogonal"),
                &["Orthogonal", "Staircase", "Diagonal"],
                t,
            ),
            toggle_field("Avoid other shapes", "automatic", e["automatic"] == true, t),
            select_field(
                "Start terminal",
                "startTip",
                e["startTip"].as_str().unwrap_or("None"),
                &tips,
                t,
            ),
            select_field(
                "End terminal",
                "endTip",
                e["endTip"].as_str().unwrap_or("Arrow"),
                &tips,
                t,
            ),
            select_field(
                "Crow’s foot",
                "crowStyle",
                e["crowStyle"].as_str().unwrap_or("Orthogonal"),
                &["Orthogonal", "Diagonal", "Hat"],
                t,
            ),
        ]);
        if one {
            for (start, k) in [(true, "start"), (false, "end")] {
                let target = e[k]["target"]
                    .as_str()
                    .and_then(|id| scene.layers.iter().find(|l| l.id == id))
                    .map_or("Free", |l| l.name.as_str());
                let mut rows = vec![("Detach".into(), json!({"op":"attach","start":start}))];
                for l in &scene.layers {
                    if !matches!(l.kind.as_str(), "Group" | "Line" | "Reference image") {
                        for side in ["Top", "Right", "Bottom", "Left"] {
                            rows.push((
                                format!("{} · {side}", l.name),
                                json!({"op":"attach","start":start,"target":l.id,"side":side}),
                            ));
                        }
                    }
                }
                let heading = if start {
                    "Start attachment"
                } else {
                    "End attachment"
                };
                opts = opts.child(property(k, heading, target, t, move |s, tx| {
                    s.choices(heading, rows.clone(), true, tx)
                }));
            }
            opts = opts.child(
                txt(
                    "Option-click the line to add a waypoint; drag its handle to reroute.",
                    11.,
                    t.muted,
                )
                .wrap(),
            );
        }
        body = body.child(section("Connector", opts, t));
    }
    let mut typography = cols([prop("Text color", "style.ink", &style["ink"], "color", t)]);
    if one {
        let id = e["id"].as_str().unwrap_or("").to_owned();
        typography = typography.child(button(
            "edit-shape-text",
            if kind == "Line" {
                "Edit label…"
            } else {
                "Edit text…"
            },
            t,
            false,
            move |s, tx| s.edit_text(&id, tx),
        ));
        if let Some(text_body) = e["text"].as_str().filter(|x| !x.is_empty()) {
            typography = typography.child(
                text(text_body.lines().take(3).collect::<Vec<_>>().join("\n"))
                    .font(mono(10.5))
                    .color(t.muted)
                    .max_w(246.)
                    .truncate(),
            );
        }
    }
    if kind == "Line" {
        typography = typography
            .child(prop(
                "Position (0–1)",
                "labelPosition",
                &e["labelPosition"],
                "number",
                t,
            ))
            .child(prop(
                "Offset X",
                "labelOffset.x",
                &e["labelOffset"]["x"],
                "int",
                t,
            ))
            .child(prop(
                "Offset Y",
                "labelOffset.y",
                &e["labelOffset"]["y"],
                "int",
                t,
            ));
    } else {
        if kind == "Banner" {
            let fonts: Vec<_> = scene
                .fonts
                .iter()
                .map(|n| {
                    (
                        n.clone(),
                        json!({"op":"set","field":"style.font","value":n}),
                    )
                })
                .collect();
            typography = typography
                .child(property(
                    "figlet-font",
                    "FIGlet font",
                    style["font"].as_str().unwrap_or("Standard"),
                    t,
                    move |s, tx| s.choices("FIGlet fonts", fonts.clone(), true, tx),
                ))
                .child(button(
                    "import-font",
                    "Import font…",
                    t,
                    false,
                    |s, tx| s.import_file(tx, "importFont"),
                ))
                .child(select_field(
                    "Kerning",
                    "style.figLayout",
                    style["figLayout"].as_str().unwrap_or("Default"),
                    &[
                        "Default",
                        "Full",
                        "Fitted",
                        "Controlled smushing",
                        "Universal smushing",
                    ],
                    t,
                ));
        }
        typography = typography
            .child(select_field(
                "Alignment",
                "style.horizontal",
                style["horizontal"].as_str().unwrap_or("Left"),
                &["Left", "Center", "Right"],
                t,
            ))
            .child(select_field(
                "Placement",
                "style.vertical",
                style["vertical"].as_str().unwrap_or("Top"),
                &["Top", "Middle", "Bottom"],
                t,
            ))
            .child(select_field(
                "Sweep",
                "style.sweep",
                style["sweep"].as_str().unwrap_or("Across"),
                &["Across", "Right to left", "Down", "Up"],
                t,
            ))
            .child(prop(
                "Padding",
                "style.padding",
                &style["padding"],
                "int",
                t,
            ))
            .child(prop(
                "Line shift",
                "style.lineShift",
                &style["lineShift"],
                "int",
                t,
            ))
            .child(toggle_field(
                "Wrap to bounds",
                "style.wrap",
                style["wrap"] == true,
                t,
            ))
            .child(toggle_field(
                "Reverse line order",
                "style.reverseRows",
                style["reverseRows"] == true,
                t,
            ));
    }
    body = body.child(section(
        if kind == "Line" {
            "Label"
        } else {
            "Typography"
        },
        typography,
        t,
    ));
    if one && kind != "Line" {
        let mut points = col().w_full().gap(5.);
        for (i, a) in e["anchors"].as_array().into_iter().flatten().enumerate() {
            let side = a["side"].as_str().unwrap_or("Right");
            let position = (a["offset"].as_f64().unwrap_or(0.5) * 100.).round() as i32;
            points = points
                .child(edit_value(
                    "Point name",
                    &format!("anchor-name-{i}"),
                    a["name"].as_str().unwrap_or("Point"),
                    "text",
                    json!({"local":"anchorName","index":i}),
                    t,
                ))
                .child(property(
                    &format!("anchor-side-{i}"),
                    "Side",
                    side,
                    t,
                    move |s, tx| {
                        s.choices(
                            "Attachment side",
                            ["Top", "Right", "Bottom", "Left"]
                                .map(|n| (n.into(), json!({"op":"point","index":i,"side":n})))
                                .into(),
                            false,
                            tx,
                        )
                    },
                ))
                .child(edit_value(
                    "Offset %",
                    &format!("anchor-offset-{i}"),
                    &position.to_string(),
                    "text",
                    json!({"local":"anchorOffset","index":i}),
                    t,
                ))
                .child(button(
                    format!("remove-point-{i}"),
                    "Remove point",
                    t,
                    false,
                    move |s, _| {
                        s.do_cmd(json!({"op":"point","index":i,"remove":true}));
                    },
                ));
        }
        points = points.child(button(
            "add-attachment",
            "Add attachment point",
            t,
            false,
            |s, _| {
                s.do_cmd(json!({"op":"point"}));
            },
        ));
        body = body.child(section("Attachment points", points, t));
    }
    scroll(body)
}
fn range(a: u32, b: u32) -> String {
    (a..=b).filter_map(char::from_u32).collect()
}
fn char_set(name: &str) -> String {
    match name {
        "ASCII" => range(32, 126),
        "Box drawing" => range(0x2500, 0x257f),
        "Blocks" => range(0x2580, 0x259f),
        "Arrows" => range(0x2190, 0x21ff),
        "Geometric" => range(0x25a0, 0x25ff),
        "Math" => range(0x2200, 0x22ff),
        _ => "─│┌┐└┘├┤┬┴┼╭╮╰╯╱╲━┃┏┓┗┛╔╗╚╝╠╣╦╩╬═║←↑→↓◀▶▲▼○●◇◆□■░▒▓█▀▄▌▐•·×±≤≥≈≠∞".into(),
    }
}
fn glyph(c: char, t: &Theme, active: bool) -> El {
    let symbol = if c == ' ' {
        "␣".into()
    } else {
        c.to_string()
    };
    row()
        .key(format!("glyph-{}", c as u32))
        .role("button")
        .label(format!("Use {symbol}"))
        .focusable(true)
        .size(26., 27.)
        .cursor(Cursor::Pointer)
        .radius(4.)
        .center()
        .fill(if active { t.soft } else { t.canvas })
        .hover(t.stroke)
        .help(format!("{symbol} · U+{:04X}", c as u32))
        .on_press_tx(move |s: &mut State, tx| {
            s.choose_brush(&c.to_string());
            tx.focus("canvas", false);
        })
        .child(text(symbol).font(mono(15.)).color(t.ink))
}
fn chars(s: &State, t: &Theme) -> El {
    let options = [
        "Common",
        "ASCII",
        "Box drawing",
        "Blocks",
        "Arrows",
        "Geometric",
        "Math",
    ];
    let input = section(
        "Drawing character",
        cols([
            row()
                .gap(8.)
                .items_center()
                .child(
                    el().size(49., 45.).radius(7.).fill(t.soft).center().child(
                        text(if s.brush == " " { "␣" } else { &s.brush })
                            .font(mono(26.))
                            .color(t.accent),
                    ),
                )
                .child(
                    col()
                        .grow(1.)
                        .min_w(0.)
                        .gap(3.)
                        .child(button(
                            "edit-brush",
                            "Type a glyph…",
                            t,
                            false,
                            |s, tx| {
                                let b = s.brush.clone();
                                s.edit_field(
                                    "Drawing character",
                                    &b,
                                    json!({"local":"brush"}),
                                    "text",
                                    tx,
                                );
                            },
                        ))
                        .child(txt(
                            s.brush
                                .chars()
                                .map(|x| format!("U+{:04X}", x as u32))
                                .collect::<Vec<_>>()
                                .join(" "),
                            10.,
                            t.muted,
                        )),
                ),
            row()
                .gap(2.)
                .child(button("brush-space", "Space", t, false, |s, _| {
                    s.choose_brush(" ")
                }))
                .child(button("brush-copy", "Copy", t, false, |s, tx| {
                    tx.copy(s.brush.clone())
                })),
        ]),
        t,
    );
    let recent = section(
        "Recent",
        row().key("recent-glyphs").w_full().gap(4.).children(
            s.recent
                .chars()
                .take(8)
                .map(|c| glyph(c, t, s.brush == c.to_string())),
        ),
        t,
    );
    let filter = col()
        .w_full()
        .padding(10.)
        .gap(5.)
        .child(property(
            "character-set",
            "Set",
            s.palette,
            t,
            move |s, tx| {
                s.choices(
                    "Character set",
                    options
                        .map(|n| (n.into(), json!({"local":"palette","value":n})))
                        .into(),
                    false,
                    tx,
                );
            },
        ))
        .child(
            field(
                t,
                "character-filter",
                &s.character_search,
                "Filter by glyph or U+…",
            )
            .on_edit(|s: &mut State| &mut s.character_search),
        );
    let query = s.character_search.text.as_str().to_uppercase();
    let glyphs: Vec<_> = char_set(s.palette)
        .chars()
        .filter(|c| {
            query.is_empty()
                || format!("U+{:04X}", *c as u32).contains(&query)
                || c.to_uppercase().to_string().contains(&query)
        })
        .collect();
    let grid = col()
        .w_full()
        .padding(10.)
        .gap(5.)
        .children(glyphs.chunks(8).map(|set| {
            row()
                .gap(5.)
                .children(set.iter().map(|c| glyph(*c, t, s.brush == c.to_string())))
        }));
    col()
        .h_full()
        .min_h(0.)
        .child(input)
        .child(recent)
        .child(filter)
        .child(scroll(grid))
}
fn snippets(s: &State, t: &Theme) -> El {
    let Some(d) = s.doc() else { return el() };
    let query = s.snippet_search.text.as_str().to_lowercase();
    let starters = EXAMPLES
        .iter()
        .enumerate()
        .filter(|(_, name)| name.to_lowercase().contains(&query))
        .map(|(i, name)| {
            snippet_card(name, "Starter · Click to insert", t, move |s, _| {
                s.do_cmd(json!({"op":"snippet","mode":"insert","index":i}));
            })
        });
    let saved = d
        .scene
        .snippets
        .iter()
        .filter(|name| name.to_lowercase().contains(&query))
        .map(|name| {
            let n = name.clone();
            let share = name.clone();
            let remove = name.clone();
            row()
                .w_full()
                .items_center()
                .gap(3.)
                .child(
                    snippet_card(name, "Saved diagram", t, move |s, _| {
                        s.do_cmd(json!({"op":"snippet","mode":"insert","name":n}));
                    })
                    .grow(1.)
                    .min_w(0.),
                )
                .child(
                    button(format!("share-{name}"), "↗", t, false, move |s, tx| {
                        s.share_snippet(share.clone(), tx)
                    })
                    .help("Export snippet"),
                )
                .child(
                    button(format!("remove-{name}"), "×", t, false, move |s, _| {
                        s.do_cmd(json!({"op":"snippet","mode":"delete","name":remove}));
                    })
                    .help("Remove snippet"),
                )
        });
    let capture = section(
        "Reusable diagrams",
        cols([
            field(t, "snippet-search", &s.snippet_search, "Find snippets")
                .on_edit(|s: &mut State| &mut s.snippet_search),
            row()
                .w_full()
                .gap(2.)
                .child(button(
                    "save-snippet",
                    "Save selection",
                    t,
                    false,
                    |s, tx| {
                        if s.doc().is_some_and(|d| !d.scene.selected.is_empty()) {
                            s.edit_field(
                                "Save selection as snippet",
                                "",
                                json!({"local":"snippetName"}),
                                "text",
                                tx,
                            );
                        } else {
                            s.notice = "Select layers to save a snippet.".into();
                        }
                    },
                ))
                .child(button("import-snippet", "Import…", t, false, |s, tx| {
                    s.import_file(tx, "snippet")
                })),
        ]),
        t,
    );
    col().h_full().min_h(0.).child(capture).child(scroll(
        col()
            .w_full()
            .child(section("Starter library", cols(starters), t))
            .child(section(
                "Your snippets",
                if d.scene.snippets.is_empty() {
                    txt(
                        "Save a selection to reuse it in your other diagrams.",
                        11.,
                        t.muted,
                    )
                    .wrap()
                } else {
                    cols(saved)
                },
                t,
            )),
    ))
}
fn snippet_card(name: &str, sub: &str, t: &Theme, f: impl Fn(&mut State, &mut Tx) + 'static) -> El {
    row()
        .key(format!("snippet-{name}"))
        .role("button")
        .label(name)
        .focusable(true)
        .w_full()
        .min_w(0.)
        .h(47.)
        .items_center()
        .gap(7.)
        .px(8.)
        .radius(6.)
        .fill(t.canvas)
        .border(1., t.stroke)
        .hover(t.soft)
        .cursor(Cursor::Pointer)
        .on_press_tx(f)
        .child(txt("▧", 15., t.accent))
        .child(
            col()
                .gap(2.)
                .min_w(0.)
                .child(title(name, 11.5, t.ink).truncate())
                .child(txt(sub, 9.5, t.muted).truncate()),
        )
}

fn menu(s: &State, which: &'static str, t: &Theme) -> El {
    let (x, y) = match which {
        "File" => (9., 112.),
        "Edit" => (55., 112.),
        "Arrange" => (102., 112.),
        "View" => (175., 112.),
        "Add" => (11., 204.),
        "Zoom" => (
            (s.wh[0]
                + if s.show_layers { 200. } else { 0. }
                + if s.show_inspector { 274. } else { 0. }
                - 235.)
                .max(5.),
            (s.wh[1] - 66.).max(130.),
        ),
        _ => (if s.show_layers { 212. } else { 12. }, 154.),
    };
    let mut stack = col()
        .key("menu-popup")
        .role("menu")
        .label(which)
        .focus_group()
        .w(216.)
        .padding(5.)
        .gap(2.)
        .fill(t.panel)
        .border(1., t.stroke)
        .radius(8.)
        .shadow(6., 18., Color::BLACK.alpha(0.26));
    let mut menu_item = |label: &str, action: Box<dyn Fn(&mut State, &mut Tx)>| {
        let old = std::mem::replace(&mut stack, el());
        stack = old.child(
            row()
                .key(format!("menu-item-{label}"))
                .role("menuitem")
                .label(label)
                .focusable(true)
                .w_full()
                .h(27.)
                .px(7.)
                .items_center()
                .radius(5.)
                .hover(t.soft)
                .cursor(Cursor::Pointer)
                .on_press_tx(move |s: &mut State, tx| {
                    s.dialog = Dialog::None;
                    action(s, tx);
                })
                .child(txt(label, 11.5, t.ink)),
        );
    };
    match which {
        "File" => {
            menu_item(
                "New diagram                       ⌘N",
                Box::new(|s, _| s.add_document(None, None)),
            );
            menu_item(
                "Open diagram…                    ⌘O",
                Box::new(|s, tx| s.open_file(tx)),
            );
            menu_item(
                "Save                                     ⌘S",
                Box::new(|s, tx| s.save(tx, false, None)),
            );
            menu_item("Save as…", Box::new(|s, tx| s.save(tx, true, None)));
            menu_item(
                "Recover unsaved diagram…",
                Box::new(|s, tx| s.open_recovery(tx)),
            );
            menu_item(
                "Export diagram…                   ⌘E",
                Box::new(|s, _| s.show_export()),
            );
            menu_item(
                "Import text…",
                Box::new(|s, tx| s.import_file(tx, "importText")),
            );
            menu_item(
                "Import reference image…",
                Box::new(|s, tx| s.import_file(tx, "importImage")),
            );
            menu_item(
                "Import FIGlet font…",
                Box::new(|s, tx| s.import_file(tx, "importFont")),
            );
            for (i, n) in EXAMPLES.iter().enumerate() {
                menu_item(
                    &format!("Example · {n}"),
                    Box::new(move |s, _| s.add_document(None, Some(i))),
                );
            }
        }
        "Edit" => {
            for (name, cmd) in [
                ("Undo", "undo"),
                ("Redo", "redo"),
                ("Select all", "selectAll"),
                ("Duplicate", "duplicate"),
                ("Delete", "delete"),
            ] {
                menu_item(
                    name,
                    Box::new(move |s, _| {
                        s.do_cmd(json!({"op":cmd}));
                    }),
                );
            }
            menu_item("Copy layers", Box::new(|s, tx| s.copy(tx, false, false)));
            menu_item("Copy as text", Box::new(|s, tx| s.copy(tx, false, true)));
            menu_item("Cut", Box::new(|s, tx| s.copy(tx, true, false)));
            menu_item(
                "Paste",
                Box::new(|_, tx| tx.read_clipboard(|s: &mut State, c, _| s.paste(c))),
            );
            menu_item(
                "Find layers…",
                Box::new(|s, tx| {
                    s.searching = true;
                    s.show_layers = true;
                    tx.focus("layer-search", false);
                }),
            );
        }
        "Arrange" => {
            for (name, op) in [
                ("Group", "group"),
                ("Ungroup", "ungroup"),
                ("Lock / unlock", "lock"),
                ("Hide / show", "hide"),
            ] {
                menu_item(
                    name,
                    Box::new(move |s, _| {
                        s.do_cmd(json!({"op":op}));
                    }),
                );
            }
            for (name, p) in [
                ("Bring to front", "front"),
                ("Bring forward", "up"),
                ("Send backward", "down"),
                ("Send to back", "back"),
            ] {
                menu_item(
                    name,
                    Box::new(move |s, _| {
                        s.do_cmd(json!({"op":"order","where":p}));
                    }),
                );
            }
            menu_item(
                "Align layers…",
                Box::new(|s, tx| {
                    s.choices(
                        "Align layers",
                        ["Left", "Center", "Right", "Top", "Middle", "Bottom"]
                            .map(|a| (a.into(), json!({"op":"align","where":a.to_lowercase()})))
                            .into(),
                        false,
                        tx,
                    )
                }),
            );
            for (label, axis) in [
                ("Distribute horizontally", "horizontal"),
                ("Distribute vertically", "vertical"),
            ] {
                menu_item(
                    label,
                    Box::new(move |s, _| {
                        s.do_cmd(json!({"op":"distribute","axis":axis}));
                    }),
                );
            }
        }
        "View" => {
            menu_item(
                if s.show_grid {
                    "Hide grid"
                } else {
                    "Show grid"
                },
                Box::new(|s, _| s.show_grid = !s.show_grid),
            );
            menu_item(
                if s.show_guides {
                    "Hide guides"
                } else {
                    "Show guides"
                },
                Box::new(|s, _| s.show_guides = !s.show_guides),
            );
            menu_item(
                if s.snap {
                    "Disable snapping"
                } else {
                    "Enable snapping"
                },
                Box::new(|s, _| s.snap = !s.snap),
            );
            menu_item("Fit diagram", Box::new(|s, _| s.fit(false)));
            menu_item("Fit selection", Box::new(|s, _| s.fit(true)));
            menu_item("Locate selection", Box::new(|s, _| s.locate()));
            menu_item(
                "Focus selection / exit",
                Box::new(|s, _| {
                    s.do_cmd(json!({"op":"focus"}));
                    s.fit(false);
                }),
            );
            menu_item(
                "Add horizontal guide",
                Box::new(|s, _| {
                    s.do_cmd(json!({"op":"guide","vertical":false,"coordinate":s.hover[1]}));
                }),
            );
            menu_item(
                "Add vertical guide",
                Box::new(|s, _| {
                    s.do_cmd(json!({"op":"guide","vertical":true,"coordinate":s.hover[0]}));
                }),
            );
            menu_item(
                "Remove all guides",
                Box::new(|s, _| {
                    s.do_cmd(json!({"op":"removeGuide"}));
                }),
            );
        }
        "Add" => {
            for (tool, _, _) in TOOLS.iter().skip(2).take(7) {
                menu_item(
                    tool,
                    Box::new(move |s, tx| {
                        s.choose_tool(tool);
                        tx.focus("canvas", false);
                    }),
                );
            }
            menu_item(
                "Import reference image…",
                Box::new(|s, tx| s.import_file(tx, "importImage")),
            );
            menu_item(
                "Import text…",
                Box::new(|s, tx| s.import_file(tx, "importText")),
            );
        }
        "Zoom" => {
            for percent in [25, 50, 75, 100, 125, 150, 200, 300, 500] {
                menu_item(
                    &format!("{percent}%"),
                    Box::new(move |s, _| s.set_scale(percent as f32 / 100.)),
                );
            }
            menu_item("Fit diagram", Box::new(|s, _| s.fit(false)));
            menu_item("Fit selection", Box::new(|s, _| s.fit(true)));
        }
        _ => {
            menu_item("Copy as text", Box::new(|s, tx| s.copy(tx, false, true)));
            menu_item(
                "Duplicate layer",
                Box::new(|s, _| {
                    s.do_cmd(json!({"op":"duplicate"}));
                }),
            );
            menu_item(
                "Group selection",
                Box::new(|s, _| {
                    s.do_cmd(json!({"op":"group"}));
                }),
            );
            menu_item(
                "Focus selection / exit",
                Box::new(|s, _| {
                    s.do_cmd(json!({"op":"focus"}));
                    s.fit(false);
                }),
            );
            menu_item(
                "Add horizontal guide",
                Box::new(|s, _| {
                    s.do_cmd(json!({"op":"guide","vertical":false,"coordinate":s.hover[1]}));
                }),
            );
            menu_item(
                "Add vertical guide",
                Box::new(|s, _| {
                    s.do_cmd(json!({"op":"guide","vertical":true,"coordinate":s.hover[0]}));
                }),
            );
        }
    }
    // The full-window layer receives Escape and outside clicks; the menu geometry itself is Rune.
    el().key("dialog")
        .w_full()
        .h_full()
        .absolute(0., 0.)
        .on_press(|s: &mut State| s.dialog = Dialog::None)
        .child(
            stack
                .absolute(x, y)
                .modal(true, |s: &mut State| s.dialog = Dialog::None),
        )
}
fn modal(title_text: &str, subtitle: &str, body: El, width: f32, t: &Theme) -> El {
    let mut header = col()
        .w_full()
        .padding(16.)
        .gap(5.)
        .child(title(title_text, 19., t.ink));
    if !subtitle.is_empty() {
        header = header.child(txt(subtitle, 11.5, t.muted).wrap());
    }
    let dialog = col()
        .key("dialog")
        .role("dialog")
        .label(title_text)
        .w(width)
        .max_w(760.)
        .min_h(0.)
        .radius(12.)
        .fill(t.panel)
        .border(1., t.stroke)
        .shadow(10., 29., Color::BLACK.alpha(0.43))
        .child(header)
        .child(hline(t))
        .child(body)
        .modal_tx(true, |s: &mut State, tx| s.cancel(tx));
    col()
        .key("modal-scrim")
        .w_full()
        .h_full()
        .absolute(0., 0.)
        .center()
        .fill(Color::BLACK.alpha(if t.dark { 0.46 } else { 0.28 }))
        .child(dialog)
}
fn actions(t: &Theme, accept: &str, action: impl Fn(&mut State, &mut Tx) + 'static) -> El {
    row()
        .w_full()
        .h(54.)
        .px(13.)
        .gap(6.)
        .items_center()
        .child(spacer())
        .child(button("cancel", "Cancel", t, false, |s, tx| s.cancel(tx)))
        .child(primary("confirm", accept, t, action))
}

pub const FORMATS: [(&str, &str); 8] = [
    ("txt", "Plain text"),
    ("svg", "SVG vector"),
    ("png", "PNG image"),
    ("json", "Editable JSON"),
    ("md", "Markdown"),
    ("sh", "Shell script"),
    ("py", "Python"),
    ("rb", "Ruby"),
];
fn export_dialog(s: &State, t: &Theme) -> El {
    let o = &s.export;
    let current = FORMATS
        .iter()
        .find(|(key, _)| *key == o.format)
        .map_or("Plain text", |(_, label)| *label);
    let supported = o.format != "json";
    let image = matches!(o.format, "svg" | "png");
    let mut form = col().w(242.).gap(5.).padding(12.).min_h(0.);
    form = form.child(property("format", "Format", current, t, |s, tx| {
        s.choices(
            "Export format",
            FORMATS
                .map(|(code, name)| (name.into(), json!({"local":"format","value":code})))
                .into(),
            false,
            tx,
        );
    }));
    if s.doc().is_some_and(|d| !d.scene.selected.is_empty()) {
        form = form.child(check(
            "export-selected",
            "Selected layers only",
            o.selection,
            t,
            |s, _| {
                s.export.selection = !s.export.selection;
                s.preview_export();
            },
        ));
    }
    if supported {
        form = form
            .child(check(
                "export-ascii",
                "ASCII characters only",
                o.ascii,
                t,
                |s, _| {
                    s.export.ascii = !s.export.ascii;
                    s.preview_export();
                },
            ))
            .child(check(
                "export-trim",
                "Trim empty margins",
                o.trim,
                t,
                |s, _| {
                    s.export.trim = !s.export.trim;
                    s.preview_export();
                },
            ));
        let crop = o
            .crop
            .map(|q| q.map(|n| n.to_string()).join(", "))
            .unwrap_or_default();
        form = form.child(edit_value(
            "Crop x,y,w,h",
            "export-crop",
            &crop,
            "text",
            json!({"local":"crop"}),
            t,
        ));
        if image {
            form = form
                .child(check(
                    "export-transparent",
                    "Transparent background",
                    o.transparent,
                    t,
                    |s, _| s.export.transparent = !s.export.transparent,
                ))
                .child(check("export-grid", "Include grid", o.grid, t, |s, _| {
                    s.export.grid = !s.export.grid
                }))
                .child(edit_value(
                    "Text color",
                    "export-fg",
                    &o.fg,
                    "color",
                    json!({"local":"foreground"}),
                    t,
                ))
                .child(edit_value(
                    "Paper color",
                    "export-bg",
                    &o.bg,
                    "color",
                    json!({"local":"background"}),
                    t,
                ))
                .child(edit_value(
                    "Grid color",
                    "export-grid-color",
                    &o.grid_color,
                    "color",
                    json!({"local":"gridColor"}),
                    t,
                ))
                .child(edit_value(
                    "Padding",
                    "export-padding",
                    &o.padding.to_string(),
                    "text",
                    json!({"local":"padding"}),
                    t,
                ));
            if o.format == "png" {
                form = form.child(edit_value(
                    "Scale (1–4)",
                    "export-scale",
                    &o.scale.to_string(),
                    "text",
                    json!({"local":"scale"}),
                    t,
                ));
            }
        } else {
            form = form
                .child(edit_value(
                    "Line prefix",
                    "export-prefix",
                    &o.prefix,
                    "text",
                    json!({"local":"prefix"}),
                    t,
                ))
                .child(edit_value(
                    "Line suffix",
                    "export-suffix",
                    &o.suffix,
                    "text",
                    json!({"local":"suffix"}),
                    t,
                ));
        }
    }
    let sample = if s.export_preview.is_empty() {
        "No visible characters"
    } else {
        &s.export_preview
    };
    let preview = col()
        .grow(1.)
        .min_w(0.)
        .min_h(0.)
        .gap(8.)
        .padding(12.)
        .child(tag("CONTENT PREVIEW", t.muted))
        .child(
            scroll(
                text(sample)
                    .font(mono(10.3).lh(14.))
                    .color(t.ink)
                    .padding(9.)
                    .min_w(0.),
            )
            .w_full()
            .fill(t.canvas)
            .border(1., t.stroke)
            .radius(7.),
        );
    let footer = row()
        .w_full()
        .items_center()
        .px(13.)
        .gap(6.)
        .h(53.)
        .child(if image {
            el()
        } else {
            button("copy-export", "Copy", t, false, |s, tx| s.copy_export(tx))
        })
        .child(spacer())
        .child(button("cancel-export", "Cancel", t, false, |s, tx| {
            s.cancel(tx)
        }))
        .child(primary("save-export", "Export…", t, |s, tx| {
            s.export_file(tx)
        }));
    modal(
        "Export diagram",
        "Pick a format and choose which part of the grid to export.",
        col()
            .w_full()
            .child(
                row()
                    .w_full()
                    .h(292.)
                    .child(form)
                    .child(vline(t))
                    .child(preview),
            )
            .child(hline(t))
            .child(footer),
        675.,
        t,
    )
}
pub fn dialog(s: &State, t: &Theme) -> El {
    match &s.dialog {
        Dialog::None => el(),
        Dialog::Menu(name) => menu(s, name, t),
        Dialog::Text {
            title: layer,
            fit,
            banner,
            ..
        } => {
            let mut content = col().w_full().padding(13.).gap(9.);
            let input = text_input(&s.editor, mono(13.).lh(18.))
                .key("text")
                .label("Shape text")
                .w_full()
                .padding(8.)
                .color(t.ink)
                .placeholder("Type on the grid", t.muted)
                .caret(t.ink, t.accent.alpha(0.25))
                .on_edit(|s: &mut State| &mut s.editor)
                .on_submit(|s: &mut State, _| {
                    s.editor.insert("\n");
                    s.update_banner();
                })
                .on_input_change(|s: &mut State, _| s.update_banner());
            content = content.child(
                col()
                    .key("text-scroll")
                    .w_full()
                    .h(if *banner { 112. } else { 178. })
                    .min_h(0.)
                    .fill(t.canvas)
                    .border(1., t.stroke)
                    .radius(7.)
                    .scroll(ScrollSpec {
                        stick_bottom: false,
                    })
                    .child(input),
            );
            if *banner {
                content = content.child(tag("FIGLET PREVIEW", t.muted)).child(
                    col()
                        .w_full()
                        .h(86.)
                        .min_h(0.)
                        .border(1., t.stroke)
                        .fill(t.canvas)
                        .radius(6.)
                        .scroll(ScrollSpec {
                            stick_bottom: false,
                        })
                        .child(
                            text(&s.banner_preview)
                                .font(mono(10.7).lh(12.4))
                                .color(t.accent)
                                .padding(7.),
                        ),
                );
            }
            content = content.child(check(
                "fit-text",
                "Fit bounds to content",
                *fit,
                t,
                |s, _| {
                    if let Dialog::Text { fit, .. } = &mut s.dialog {
                        *fit = !*fit;
                    }
                },
            ));
            modal(
                &format!("Edit {layer}"),
                "Text stays editable after placement.",
                col().w_full().child(content).child(hline(t)).child(actions(
                    t,
                    "Apply",
                    |s, tx| s.apply_text(tx),
                )),
                555.,
                t,
            )
        }
        Dialog::Field {
            title: heading, ty, ..
        } => {
            let hint = match *ty {
                "color" => "Use a hex color, or clear the field for the default.",
                "glyph" => "Type the character to draw on the grid.",
                _ => "",
            };
            let box_view = field(t, "value", &s.draft, "Value")
                .on_edit(|s: &mut State| &mut s.draft)
                .on_submit(|s: &mut State, tx| s.submit_field(tx));
            modal(
                heading,
                hint,
                col()
                    .w_full()
                    .child(col().padding(14.).w_full().child(box_view))
                    .child(hline(t))
                    .child(actions(t, "Apply", |s, tx| s.submit_field(tx))),
                365.,
                t,
            )
        }
        Dialog::Choices {
            title: heading,
            rows,
            searchable,
        } => {
            let query = s.choose_search.text.as_str().to_lowercase();
            let mut vals = col().w_full().padding(7.).gap(2.);
            let mut count = 0;
            for (i, (name, value)) in rows
                .iter()
                .enumerate()
                .filter(|(_, r)| query.is_empty() || r.0.to_lowercase().contains(&query))
                .take(250)
            {
                count += 1;
                let action = value.clone();
                vals = vals.child(
                    row()
                        .key(format!("option-{i}"))
                        .role("button")
                        .label(name)
                        .focusable(true)
                        .w_full()
                        .h(29.)
                        .px(8.)
                        .items_center()
                        .radius(5.)
                        .hover(t.soft)
                        .cursor(Cursor::Pointer)
                        .on_press_tx(move |s: &mut State, tx| {
                            s.local_action(action.clone(), None, tx)
                        })
                        .child(txt(name, 12., t.ink).truncate()),
                );
            }
            if count == 0 {
                vals = vals.child(txt("No matching options", 11.5, t.muted).padding(7.));
            }
            let mut content = col().w_full();
            if *searchable {
                content = content.child(
                    col().w_full().padding(9.).child(
                        field(t, "choice-search", &s.choose_search, "Filter options")
                            .on_edit(|s: &mut State| &mut s.choose_search),
                    ),
                );
            }
            content = content
                .child(
                    col()
                        .w_full()
                        .h((29. * count.max(1) as f32 + 16.).min(294.))
                        .min_h(0.)
                        .scroll(ScrollSpec {
                            stick_bottom: false,
                        })
                        .child(vals),
                )
                .child(hline(t))
                .child(
                    row()
                        .w_full()
                        .px(9.)
                        .h(43.)
                        .items_center()
                        .child(spacer())
                        .child(button("cancel-choices", "Cancel", t, false, |s, tx| {
                            s.cancel(tx)
                        })),
                );
            modal(heading, "", content, 380., t)
        }
        Dialog::Export => export_dialog(s, t),
        Dialog::Help => {
            let list = cols(TOOLS.iter().map(|(name, key, _)| {
                row()
                    .h(20.)
                    .justify_between()
                    .items_center()
                    .child(txt(*name, 11.5, t.ink))
                    .child(text(*key).font(mono(11.)).color(t.accent))
            }));
            let others = [
                ("Pan", "Space + drag"),
                ("Zoom", "⌘ + scroll / pinch"),
                ("Fit diagram", "⌘1"),
                ("Fit selection", "⌘2"),
                ("New / Open", "⌘N / ⌘O"),
                ("Save / Export", "⌘S / ⌘E"),
                ("Edit text", "Return / double-click"),
                ("Move layer", "Arrow keys"),
                ("Group / Ungroup", "⌘G / ⇧⌘G"),
                ("Copy as text", "⇧⌘C"),
                ("Add waypoint", "⌥ + click line"),
                ("Select group child", "⌘ + click"),
                ("Keep active tool", "⇧ when starting"),
            ];
            let edit = cols(others.map(|(name, key)| {
                row()
                    .h(20.)
                    .justify_between()
                    .items_center()
                    .gap(10.)
                    .child(txt(name, 11., t.ink))
                    .child(text(key).font(mono(10.)).color(t.accent))
            }));
            modal(
                "Keyboard shortcuts",
                "Use tool shortcuts when the canvas has focus.",
                col()
                    .w_full()
                    .child(
                        row()
                            .w_full()
                            .padding(13.)
                            .gap(16.)
                            .child(list.grow(1.))
                            .child(edit.grow(1.)),
                    )
                    .child(hline(t))
                    .child(actions(t, "Done", |s, tx| s.cancel(tx))),
                550.,
                t,
            )
        }
        Dialog::Message {
            title: heading,
            detail,
        } => modal(
            heading,
            "",
            col()
                .w_full()
                .child(txt(detail, 12., t.ink).wrap().padding(14.))
                .child(hline(t))
                .child(actions(t, "Done", |s, tx| s.cancel(tx))),
            455.,
            t,
        ),
        Dialog::Close(i) => {
            let n = *i;
            let title = s
                .documents
                .get(n)
                .map(|d| d.scene.title.as_str())
                .unwrap_or("Untitled");
            modal(
                "Save before closing?",
                &format!("You have unsaved changes in {title}."),
                row()
                    .w_full()
                    .h(55.)
                    .px(12.)
                    .items_center()
                    .gap(5.)
                    .child(button(
                        "discard",
                        "Discard changes",
                        t,
                        false,
                        move |s, _| s.close_now(n),
                    ))
                    .child(spacer())
                    .child(button("cancel-close", "Cancel", t, false, |s, tx| {
                        s.cancel(tx)
                    }))
                    .child(primary("save-close", "Save…", t, move |s, tx| {
                        s.save(tx, false, Some(n))
                    })),
                440.,
                t,
            )
        }
        Dialog::CloseWindow => modal(
            "Quit GlyphGrid?",
            "Unsaved diagrams will be kept as recovery copies.",
            col().w_full().child(actions(t, "Quit", |_, tx| tx.quit())),
            410.,
            t,
        ),
    }
}
