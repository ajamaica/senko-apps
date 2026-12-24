//! The Shapes gallery glyphs (S4 critique #1): one outline per preset, built by the pinned engine's
//! `deckcraft_geom::preset::build` at a gallery-friendly size, so a tile shows the shape it inserts.
//!
//! Writes, from the repo root:
//! - `src/shared/decks/ui/shape-glyphs.json`, the shared table the platform tests read;
//! - `src/ios/Decks/UI/Office/SlideShapeGlyphs.swift` and
//!   `src/android/app/src/main/java/com/usesenko/app/decks/office/SlideShapeGlyphs.kt`, the generated tables.
//!
//! Each glyph is an SVG-style path in its own coordinates (absolute M/L/C/Q/Z, one decimal) plus the box it
//! fits in. `fill` is what the tile tints, `stroke` what it outlines. Two presets whose engine outline is the
//! same as a neighbour's get a mark of their own here: the Arrow line gets its head, the Text Box its lines.
//! The Uneven Sides trapezoid is drawn with uneven sides, not the even ones it is inserted with.

use deckcraft_geom::preset::{self, Category, FillMode};
use deckcraft_geom::{BezPath, PathEl};
use std::fmt::Write as _;
use std::fs;

struct Glyph {
    name: &'static str,
    label: &'static str,
    category: &'static str,
    bbox: [f64; 4],
    fill: String,
    stroke: String,
    even_odd: bool,
}

/// Presets that read best drawn square; the rest are drawn at the tile's 1.4 : 1.
fn square(name: &str, category: Category) -> bool {
    matches!(category, Category::StarsAndBanners | Category::EquationShapes | Category::ActionButtons)
        && !matches!(name, "ribbon" | "ribbon2" | "horizontalScroll" | "wave" | "doubleWave")
        || matches!(
            name,
            "ellipse" | "triangle" | "rtTriangle" | "diamond" | "pentagon" | "hexagon" | "heptagon" | "octagon" | "decagon"
                | "dodecagon" | "pie" | "chord" | "teardrop" | "frame" | "halfFrame" | "corner" | "diagStripe" | "plus"
                | "cube" | "donut" | "noSmoking" | "blockArc" | "smileyFace" | "heart" | "lightningBolt" | "sun" | "moon"
                | "cloud" | "arc" | "upArrow" | "downArrow" | "upDownArrow" | "quadArrow" | "leftUpArrow" | "bentUpArrow"
                | "uturnArrow" | "bentArrow" | "upArrowCallout" | "downArrowCallout" | "flowChartConnector"
                | "flowChartOffpageConnector" | "flowChartSummingJunction" | "flowChartOr" | "flowChartCollate"
                | "flowChartSort" | "flowChartExtract" | "flowChartMerge" | "flowChartMagneticDisk" | "can"
                | "verticalScroll" | "cloudCallout" | "wedgeEllipseCallout"
        )
}

fn num(out: &mut String, v: f64) {
    let r = (v * 10.0).round() / 10.0;
    let r = if r == 0.0 { 0.0 } else { r };
    if r.fract() == 0.0 { write!(out, "{}", r as i64).unwrap() } else { write!(out, "{r:.1}").unwrap() }
}

fn svg(path: &BezPath, out: &mut String) {
    let pt = |out: &mut String, p: deckcraft_geom::Point| {
        num(out, p.x);
        out.push(' ');
        num(out, p.y);
    };
    for el in path.elements() {
        if !out.is_empty() {
            out.push(' ');
        }
        match *el {
            PathEl::MoveTo(p) => {
                out.push_str("M ");
                pt(out, p);
            }
            PathEl::LineTo(p) => {
                out.push_str("L ");
                pt(out, p);
            }
            PathEl::QuadTo(a, p) => {
                out.push_str("Q ");
                pt(out, a);
                out.push(' ');
                pt(out, p);
            }
            PathEl::CurveTo(a, b, p) => {
                out.push_str("C ");
                pt(out, a);
                out.push(' ');
                pt(out, b);
                out.push(' ');
                pt(out, p);
            }
            PathEl::ClosePath => out.push('Z'),
        }
    }
}

fn extend(bbox: &mut Option<[f64; 4]>, path: &BezPath) {
    for el in path.elements() {
        let pts: Vec<_> = match *el {
            PathEl::MoveTo(p) | PathEl::LineTo(p) => vec![p],
            PathEl::QuadTo(a, p) => vec![a, p],
            PathEl::CurveTo(a, b, p) => vec![a, b, p],
            PathEl::ClosePath => vec![],
        };
        for p in pts {
            let b = bbox.get_or_insert([p.x, p.y, p.x, p.y]);
            b[0] = b[0].min(p.x);
            b[1] = b[1].min(p.y);
            b[2] = b[2].max(p.x);
            b[3] = b[3].max(p.y);
        }
    }
}

fn glyph(info: &'static preset::PresetInfo) -> Glyph {
    let (w, h) = if square(info.name, info.category) { (100.0, 100.0) } else { (140.0, 100.0) };
    // The engine's Uneven Sides trapezoid starts with even sides, the Trapezoid's own outline: the glyph
    // leans one side further so the tile shows what the shape is for.
    let adj: &[f64] = if info.name == "nonIsoscelesTrapezoid" { &[40000.0, 10000.0] } else { &[] };
    let g = preset::build(info.name, w, h, adj).unwrap_or_else(|| panic!("no geometry for {}", info.name));
    let mut fill = BezPath::new();
    let mut stroke = BezPath::new();
    let mut even_odd = false;
    for sub in &g.paths {
        if sub.fill != FillMode::None {
            fill.extend(sub.path.elements().iter().copied());
            even_odd |= sub.even_odd;
        }
        if sub.stroke {
            stroke.extend(sub.path.elements().iter().copied());
        }
    }
    match info.name {
        // The engine draws the Arrow's head as a line end, not geometry: without it the tile is the Line's.
        "straightConnector1" => {
            let mut head = BezPath::new();
            head.move_to((w - 34.0, h - 8.0));
            head.line_to((w, h));
            head.line_to((w - 8.0, h - 34.0));
            stroke.extend(head.elements().iter().copied());
        }
        // A Text Box is a rectangle with text in it: the lines tell it from the Rectangle.
        "textBox" => {
            let mut lines = BezPath::new();
            for (y, end) in [(30.0, 110.0), (50.0, 110.0), (70.0, 80.0)] {
                lines.move_to((30.0, y));
                lines.line_to((end, y));
            }
            stroke.extend(lines.elements().iter().copied());
        }
        _ => {}
    }
    let mut bbox = None;
    extend(&mut bbox, &fill);
    extend(&mut bbox, &stroke);
    let b = bbox.unwrap_or([0.0, 0.0, w, h]);
    let (mut f, mut s) = (String::new(), String::new());
    svg(&fill, &mut f);
    svg(&stroke, &mut s);
    let r = |v: f64| (v * 10.0).round() / 10.0;
    Glyph {
        name: info.name,
        label: info.label,
        category: info.category.label(),
        bbox: [r(b[0]), r(b[1]), r((b[2] - b[0]).max(1.0)), r((b[3] - b[1]).max(1.0))],
        fill: f,
        stroke: s,
        even_odd,
    }
}

fn json_str(s: &str) -> String {
    let mut out = String::from("\"");
    for c in s.chars() {
        match c {
            '"' => out.push_str("\\\""),
            '\\' => out.push_str("\\\\"),
            _ => out.push(c),
        }
    }
    out.push('"');
    out
}

fn fmt_box(b: &[f64; 4], suffix: &str) -> String {
    b.iter()
        .map(|v| {
            let mut s = String::new();
            num(&mut s, *v);
            s + suffix
        })
        .collect::<Vec<_>>()
        .join(", ")
}

const HEADER: &str = "Generated by scripts/office/slides_shape_glyphs from the pinned engine's preset geometry \
(deckcraft 99f845c); do not edit by hand.";

fn main() {
    let glyphs: Vec<Glyph> = preset::CATALOG.iter().map(glyph).collect();

    let mut json = String::from("{\n \"_comment\": ");
    json += &json_str(&format!(
        "{HEADER} One entry per Shapes gallery preset, in the engine's gallery order: box is [x, y, width, height] of the \
         path's own coordinates; fill is tinted, stroke outlined; evenOdd fills with holes."
    ));
    json += ",\n \"glyphs\": [\n";
    for (i, g) in glyphs.iter().enumerate() {
        write!(
            json,
            "  {{\"name\": {}, \"label\": {}, \"category\": {}, \"box\": [{}], \"fill\": {}, \"stroke\": {}, \"evenOdd\": {}}}{}\n",
            json_str(g.name),
            json_str(g.label),
            json_str(g.category),
            fmt_box(&g.bbox, ""),
            json_str(&g.fill),
            json_str(&g.stroke),
            g.even_odd,
            if i + 1 < glyphs.len() { "," } else { "" }
        )
        .unwrap();
    }
    json += " ]\n}\n";
    fs::write("src/shared/decks/ui/shape-glyphs.json", json).unwrap();

    let mut swift = format!(
        "// {HEADER}\n// The table: src/shared/decks/ui/shape-glyphs.json. Android twin: SlideShapeGlyphs.kt.\n\nimport CoreGraphics\n\n\
         extension SlideShapeGlyph {{\n    /// Preset name to its glyph, for every preset the engine's Shapes gallery offers.\n    \
         static let table: [String: Outline] = [\n"
    );
    for g in &glyphs {
        writeln!(
            swift,
            "        {}: Outline(box: CGRect(x: {}), fill: {}, stroke: {}, evenOdd: {}),",
            json_str(g.name),
            {
                let p = fmt_box(&g.bbox, "").split(", ").map(String::from).collect::<Vec<_>>();
                format!("{}, y: {}, width: {}, height: {}", p[0], p[1], p[2], p[3])
            },
            json_str(&g.fill),
            json_str(&g.stroke),
            g.even_odd
        )
        .unwrap();
    }
    swift += "    ]\n}\n";
    fs::write("src/ios/Decks/UI/Office/SlideShapeGlyphs.swift", swift).unwrap();

    let mut kt = format!(
        "// {HEADER}\n// The table: src/shared/decks/ui/shape-glyphs.json. iOS twin: SlideShapeGlyphs.swift.\n\n\
         package com.usesenko.app.decks.office\n\n\
         /** Preset name to its glyph, for every preset the engine's Shapes gallery offers. */\n\
         internal val SLIDE_SHAPE_GLYPHS: Map<String, SlideShapeGlyph> = mapOf(\n"
    );
    for g in &glyphs {
        writeln!(
            kt,
            "    {} to SlideShapeGlyph(floatArrayOf({}), {}, {}, {}),",
            json_str(g.name),
            fmt_box(&g.bbox, "f"),
            json_str(&g.fill),
            json_str(&g.stroke),
            g.even_odd
        )
        .unwrap();
    }
    kt += ")\n";
    fs::write("src/android/app/src/main/java/com/usesenko/app/decks/office/SlideShapeGlyphs.kt", kt).unwrap();
    eprintln!("{} glyphs", glyphs.len());
}
