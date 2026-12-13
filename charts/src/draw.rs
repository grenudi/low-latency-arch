//! The charts, as SVG text: each in a light and a dark version (the README picks one by the reader's
//! colour scheme). Colours are GitHub's Primer palette, so they sit on its light and dark pages.
//!
//! - summary: per part of each trial, the median frames per second, the 99th-percentile frame time and
//!   the share of frames over 50 ms.
//! - timeline: each trial's frame time over the run, the longest frame of each half second, with its
//!   parts shaded.

use crate::trial::{Numbers, Trial};
use std::fmt::Write;

/// What a part of a trial was, for its colour.
#[derive(Clone, Copy)]
enum Setup {
    /// The game alone.
    Alone,
    /// Full load on every CPU thread, nothing changed.
    Defaults,
    /// Full load, game and audio at weight 10000, the default scheduler.
    Weights,
    /// Full load, what the packages give: weights 10000 and scx_lavd in gaming mode.
    Packaged,
    /// Full load, the packages plus the game keeping one CCX: measured, not packaged.
    Reserved,
}

/// A row of the summary: which trial (5 or 6), its part in phases.txt, its label and setup
/// (the parts as phases.txt and the research lead describe them: one-research research sagf-trial-v5, -v6).
const ROWS: &[(u8, &str, &str, Setup)] = &[
    (5, "BASE", "Game alone", Setup::Alone),
    (5, "A", "Full load, nothing changed", Setup::Defaults),
    (5, "B", "Full load, weights 10000", Setup::Weights),
    (
        5,
        "C",
        "Full load, weights + scx_lavd gaming",
        Setup::Packaged,
    ),
    (6, "BASE", "Game alone, packages installed", Setup::Alone),
    (6, "P", "Full load, packages installed", Setup::Packaged),
    (
        6,
        "Q",
        "Full load, + game keeps one CCX (not packaged)",
        Setup::Reserved,
    ),
];

const TRIALS: &[(u8, &str)] = &[
    (5, "Trial v5, before the packages: the setups one by one"),
    (6, "Trial v6, the installed packages"),
];

struct Theme {
    name: &'static str,
    bg: &'static str,
    fg: &'static str,
    muted: &'static str,
    grid: &'static str,
    alone: &'static str,
    defaults: &'static str,
    weights: &'static str,
    packaged: &'static str,
    reserved: &'static str,
}

const LIGHT: Theme = Theme {
    name: "light",
    bg: "#ffffff",
    fg: "#1f2328",
    muted: "#59636e",
    grid: "#d1d9e0",
    alone: "#818b98",
    defaults: "#cf222e",
    weights: "#bc4c00",
    packaged: "#1a7f37",
    reserved: "#0969da",
};

const DARK: Theme = Theme {
    name: "dark",
    bg: "#0d1117",
    fg: "#e6edf3",
    muted: "#9198a1",
    grid: "#3d444d",
    alone: "#6e7681",
    defaults: "#f85149",
    weights: "#db6d28",
    packaged: "#3fb950",
    reserved: "#4493f8",
};

impl Theme {
    fn colour(&self, setup: Setup) -> &'static str {
        match setup {
            Setup::Alone => self.alone,
            Setup::Defaults => self.defaults,
            Setup::Weights => self.weights,
            Setup::Packaged => self.packaged,
            Setup::Reserved => self.reserved,
        }
    }
}

const FONT: &str = "font-family=\"-apple-system,BlinkMacSystemFont,'Segoe UI','Noto Sans',Helvetica,Arial,sans-serif\"";

/// Every chart, by file name: summary and timeline, light and dark.
pub fn all(v5: &Trial, v6: &Trial) -> Result<Vec<(String, String)>, String> {
    let trial = |n: u8| if n == 5 { v5 } else { v6 };
    let mut rows = Vec::new();
    for &(n, part, label, setup) in ROWS {
        let t = trial(n);
        rows.push((n, label, setup, t.numbers(t.part(part)?)?));
    }
    let mut charts = Vec::new();
    for theme in [&LIGHT, &DARK] {
        charts.push((format!("summary-{}.svg", theme.name), summary(theme, &rows)));
        charts.push((
            format!("timeline-{}.svg", theme.name),
            timeline(theme, &[(5, v5), (6, v6)])?,
        ));
    }
    Ok(charts)
}

/// The README's numbers: a headline compared within each trial (scenes differ between trials), then
/// per part the median frame time with its frames per second, the 99th-percentile frame time and the
/// share of frames over 50 ms, as a Markdown table.
pub fn table(v5: &Trial, v6: &Trial) -> Result<String, String> {
    let of = |t: &Trial, part: &str| t.numbers(t.part(part)?);
    let (a, b, c) = (of(v5, "A")?, of(v5, "B")?, of(v5, "C")?);
    let (alone, p) = (of(v6, "BASE")?, of(v6, "P")?);
    let mut s = format!(
        "In trial v5, under the load: nothing changed, **{:.0} fps** and a 99th-percentile frame time of \
         **{:.0} ms**; with the weights alone {:.0} fps but still {:.0} ms; with the weights and scx_lavd \
         gaming **{:.0} fps and {:.0} ms**. In trial v6, with the packages installed: **{:.0} fps and {:.0} ms**, \
         against {:.0} fps with the game alone.\n\n",
        a.median_fps(),
        a.p99_ms,
        b.median_fps(),
        b.p99_ms,
        c.median_fps(),
        c.p99_ms,
        p.median_fps(),
        p.p99_ms,
        alone.median_fps(),
    );
    s.push_str(
        "| Trial | Setup | Median frame time (fps) | 99th percentile | Frames over 50 ms |\n|---|---|---|---|---|\n",
    );
    for &(n, part, label, _) in ROWS {
        let t = if n == 5 { v5 } else { v6 };
        let x = t.numbers(t.part(part)?)?;
        let _ = writeln!(
            s,
            "| v{n} {part} | {label} | {:.1} ms ({:.1}) | {:.1} ms | {} |",
            x.median_ms,
            x.median_fps(),
            x.p99_ms,
            percent(x.over_50ms)
        );
    }
    Ok(s)
}

fn svg_open(theme: &Theme, w: u32, h: u32) -> String {
    format!(
        "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"{w}\" height=\"{h}\" viewBox=\"0 0 {w} {h}\" {FONT} font-size=\"13\">\n<rect width=\"{w}\" height=\"{h}\" fill=\"{}\"/>\n",
        theme.bg
    )
}

/// The summary: one row per part, three columns of numbers, bars for the first two.
fn summary(theme: &Theme, rows: &[(u8, &str, Setup, Numbers)]) -> String {
    const W: u32 = 890;
    const LABEL_W: f64 = 330.0;
    const FPS_X: f64 = 340.0;
    const FPS_W: f64 = 210.0;
    const P99_X: f64 = 590.0;
    const P99_W: f64 = 170.0;
    const OVER_X: f64 = 880.0;
    const ROW_H: f64 = 26.0;
    const FPS_MAX: f64 = 50.0;
    // above the longest p99 measured (115 ms), so no bar is cut
    const P99_MAX: f64 = 120.0;
    let groups = TRIALS.len() as f64;
    let h = (70.0 + groups * 30.0 + rows.len() as f64 * ROW_H + 10.0) as u32;
    let mut s = svg_open(theme, W, h);
    let _ = writeln!(
        s,
        "<text x=\"10\" y=\"22\" fill=\"{}\" font-size=\"15\" font-weight=\"600\">A game under a load on all 12 CPU threads</text>",
        theme.fg
    );
    for (x, anchor, text) in [
        (FPS_X, "start", "frames per second (median)"),
        (P99_X, "start", "99th-percentile frame time"),
        (OVER_X, "end", "frames over 50 ms"),
    ] {
        let _ = writeln!(
            s,
            "<text x=\"{x}\" y=\"50\" fill=\"{}\" text-anchor=\"{anchor}\">{text}</text>",
            theme.muted
        );
    }
    let mut y = 62.0;
    for &(n, title) in TRIALS {
        y += 24.0;
        let _ = writeln!(
            s,
            "<text x=\"10\" y=\"{y:.1}\" fill=\"{}\" font-weight=\"600\">{title}</text>",
            theme.fg
        );
        y += 6.0;
        for &(_, label, setup, numbers) in rows.iter().filter(|r| r.0 == n) {
            let mid = y + ROW_H / 2.0;
            let colour = theme.colour(setup);
            let fps = numbers.median_fps();
            let fps_len = FPS_W * (fps / FPS_MAX).min(1.0);
            let p99_len = P99_W * (numbers.p99_ms / P99_MAX).min(1.0);
            let _ = writeln!(
                s,
                "<text x=\"{:.1}\" y=\"{:.1}\" fill=\"{}\" text-anchor=\"end\">{label}</text>",
                LABEL_W,
                mid + 4.5,
                theme.fg
            );
            let _ = writeln!(
                s,
                "<rect x=\"{FPS_X}\" y=\"{:.1}\" width=\"{FPS_W}\" height=\"14\" fill=\"{}\"/>",
                mid - 7.0,
                theme.grid
            );
            let _ = writeln!(
                s,
                "<rect x=\"{FPS_X}\" y=\"{:.1}\" width=\"{fps_len:.1}\" height=\"14\" fill=\"{colour}\"/>",
                mid - 7.0
            );
            let _ = writeln!(
                s,
                "<text x=\"{:.1}\" y=\"{:.1}\" fill=\"{}\">{fps:.1}</text>",
                FPS_X + FPS_W + 6.0,
                mid + 4.5,
                theme.fg
            );
            let _ = writeln!(
                s,
                "<rect x=\"{P99_X}\" y=\"{:.1}\" width=\"{P99_W}\" height=\"14\" fill=\"{}\"/>",
                mid - 7.0,
                theme.grid
            );
            let _ = writeln!(
                s,
                "<rect x=\"{P99_X}\" y=\"{:.1}\" width=\"{p99_len:.1}\" height=\"14\" fill=\"{colour}\"/>",
                mid - 7.0
            );
            let _ = writeln!(
                s,
                "<text x=\"{:.1}\" y=\"{:.1}\" fill=\"{}\">{:.0} ms</text>",
                P99_X + P99_W + 6.0,
                mid + 4.5,
                theme.fg,
                numbers.p99_ms
            );
            let _ = writeln!(
                s,
                "<text x=\"{OVER_X}\" y=\"{:.1}\" fill=\"{}\" text-anchor=\"end\">{}</text>",
                mid + 4.5,
                theme.fg,
                percent(numbers.over_50ms)
            );
            y += ROW_H;
        }
    }
    s.push_str("</svg>\n");
    s
}

/// A share as a percentage, with the decimals a small one needs.
fn percent(share: f64) -> String {
    let p = share * 100.0;
    if p == 0.0 {
        "0%".into()
    } else if p < 1.0 {
        format!("{p:.2}%")
    } else {
        format!("{p:.0}%")
    }
}

/// The timeline: per trial, the longest frame of each half second over the run, parts shaded.
fn timeline(theme: &Theme, trials: &[(u8, &Trial)]) -> Result<String, String> {
    const W: u32 = 890;
    const PLOT_X: f64 = 50.0;
    const PLOT_W: f64 = 820.0;
    const PLOT_H: f64 = 150.0;
    const BLOCK_H: f64 = 227.0;
    const Y_MAX: f64 = 100.0;
    const BUCKET_S: f64 = 0.5;
    let h = (30.0 + BLOCK_H * trials.len() as f64) as u32;
    let mut s = svg_open(theme, W, h);
    let _ = writeln!(
        s,
        "<text x=\"10\" y=\"22\" fill=\"{}\" font-size=\"15\" font-weight=\"600\">Frame time over each run: the longest frame of every half second</text>",
        theme.fg
    );
    let x_max = trials
        .iter()
        .filter_map(|(_, t)| t.frames.last().map(|f| f.at_s))
        .fold(0.0, f64::max)
        .ceil();
    for (i, &(n, t)) in trials.iter().enumerate() {
        let top = 40.0 + BLOCK_H * i as f64 + 36.0;
        let x = |sec: f64| PLOT_X + PLOT_W * sec / x_max;
        let y = |ms: f64| top + PLOT_H * (1.0 - ms.min(Y_MAX) / Y_MAX);
        let title = TRIALS.iter().find(|tr| tr.0 == n).map_or("", |tr| tr.1);
        let _ = writeln!(
            s,
            "<text x=\"10\" y=\"{:.1}\" fill=\"{}\" font-weight=\"600\">{title}</text>",
            top - 22.0,
            theme.fg
        );
        // the parts, shaded in their setup's colour and named above the plot
        for &(_, part, label, setup) in ROWS.iter().filter(|r| r.0 == n) {
            let p = t.part(part)?;
            let colour = theme.colour(setup);
            let _ = writeln!(
                s,
                "<rect x=\"{:.1}\" y=\"{top:.1}\" width=\"{:.1}\" height=\"{PLOT_H}\" fill=\"{colour}\" fill-opacity=\"0.12\"/>",
                x(p.from_s),
                x(p.to_s) - x(p.from_s)
            );
            let short = label.split(", ").last().unwrap_or(label);
            let _ = writeln!(
                s,
                "<text x=\"{:.1}\" y=\"{:.1}\" fill=\"{colour}\" font-size=\"11\" text-anchor=\"middle\">{}</text>",
                (x(p.from_s) + x(p.to_s)) / 2.0,
                top - 5.0,
                short_label(part, short)
            );
        }
        // the frame-time grid: 0, 20.8 ms (the game's 48 fps cap), 50 and 100 ms
        for (ms, text) in [(0.0, "0"), (50.0, "50 ms"), (100.0, "100+")] {
            let _ = writeln!(
                s,
                "<line x1=\"{PLOT_X}\" y1=\"{:.1}\" x2=\"{:.1}\" y2=\"{:.1}\" stroke=\"{}\" stroke-width=\"1\"/>",
                y(ms),
                PLOT_X + PLOT_W,
                y(ms),
                theme.grid
            );
            let _ = writeln!(
                s,
                "<text x=\"{:.1}\" y=\"{:.1}\" fill=\"{}\" font-size=\"11\" text-anchor=\"end\">{text}</text>",
                PLOT_X - 4.0,
                y(ms) + 4.0,
                theme.muted
            );
        }
        let _ = writeln!(
            s,
            "<line x1=\"{PLOT_X}\" y1=\"{:.1}\" x2=\"{:.1}\" y2=\"{:.1}\" stroke=\"{}\" stroke-dasharray=\"3 3\" stroke-width=\"1\"/>",
            y(20.8),
            PLOT_X + PLOT_W,
            y(20.8),
            theme.muted
        );
        let _ = writeln!(
            s,
            "<text x=\"{:.1}\" y=\"{:.1}\" fill=\"{}\" font-size=\"11\" text-anchor=\"end\">48 fps</text>",
            PLOT_X - 4.0,
            y(20.8) + 4.0,
            theme.muted
        );
        // the longest frame of each half second
        let mut points = String::new();
        let mut bucket = 0usize;
        let mut longest = 0.0f64;
        for f in &t.frames {
            let b = (f.at_s / BUCKET_S) as usize;
            if b != bucket && longest > 0.0 {
                let _ = write!(
                    points,
                    "{:.1},{:.1} ",
                    x((bucket as f64 + 0.5) * BUCKET_S),
                    y(longest)
                );
                longest = 0.0;
            }
            bucket = b;
            longest = longest.max(f.ms);
        }
        if longest > 0.0 {
            let _ = write!(
                points,
                "{:.1},{:.1}",
                x((bucket as f64 + 0.5) * BUCKET_S),
                y(longest)
            );
        }
        let _ = writeln!(
            s,
            "<polyline points=\"{}\" fill=\"none\" stroke=\"{}\" stroke-width=\"1.2\"/>",
            points.trim_end(),
            theme.fg
        );
        // seconds along the bottom
        let mut sec = 0.0;
        while sec <= x_max {
            let _ = writeln!(
                s,
                "<text x=\"{:.1}\" y=\"{:.1}\" fill=\"{}\" font-size=\"11\" text-anchor=\"middle\">{sec:.0}{}</text>",
                x(sec),
                top + PLOT_H + 16.0,
                theme.muted,
                if sec == 0.0 { " s" } else { "" }
            );
            sec += 60.0;
        }
    }
    s.push_str("</svg>\n");
    Ok(s)
}

/// A part's name in the timeline: its part letter and its setup in a few words.
fn short_label(part: &str, setup: &str) -> String {
    match part {
        "BASE" => "game alone".into(),
        _ => format!(
            "{part}: {}",
            setup
                .trim_start_matches("Full load")
                .trim_start_matches(", ")
        ),
    }
}
