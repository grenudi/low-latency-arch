//! A trial as it was measured: one MangoHud log of the game, and the trial script's phases.txt saying
//! when each part started and ended. The parts' windows and their frame-time numbers come from those
//! two files alone.
//!
//! MangoHud's CSV (MangoHud's logging, as written by the game's run): a line of system names, a line of
//! system values, the column names, then one row per frame. `frametime` is the frame's time in ms,
//! `elapsed` the nanoseconds since the log started. The log's file name carries its local start time,
//! `NAME_YYYY-MM-DD_HH-MM-SS.csv.gz`, to the second.
//!
//! phases.txt (packaging/test/frametime-trial.sh): `EPOCH HH:MM:SS.mmm WORDS`, one line per event; a part
//! is a `start NAME ...` line and the `end NAME ...` line after it.

use flate2::read::GzDecoder;
use std::io::Read;
use std::path::Path;

/// Seconds dropped at each end of a part: the switch between parts settles in them (the research lead's
/// split, one-research research sagf-trial-v5).
pub const SETTLE_S: f64 = 5.0;

/// One frame of the log.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Frame {
    /// Seconds since the log started.
    pub at_s: f64,
    /// The frame's time, in milliseconds.
    pub ms: f64,
}

/// A part of a trial: its name in phases.txt and its window in seconds of the log, settling dropped.
#[derive(Clone, Debug, PartialEq)]
pub struct Part {
    pub name: String,
    pub from_s: f64,
    pub to_s: f64,
}

/// A part's frame times, condensed: median and 99th percentile (ms), and the share over 50 ms.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Numbers {
    pub frames: usize,
    pub median_ms: f64,
    pub p99_ms: f64,
    pub over_50ms: f64,
}

impl Numbers {
    /// The frames per second the median frame time gives.
    pub fn median_fps(&self) -> f64 {
        1000.0 / self.median_ms
    }
}

/// A measured trial: its frames and its parts.
pub struct Trial {
    pub frames: Vec<Frame>,
    pub parts: Vec<Part>,
}

impl Trial {
    /// The trial in DIR: its one `*.csv.gz` MangoHud log and its phases.txt.
    pub fn read(dir: &Path) -> Result<Trial, String> {
        let log = only_log(dir)?;
        let name = log.file_name().and_then(|n| n.to_str()).unwrap_or_default();
        let log_start =
            clock_in_name(name).ok_or(format!("{name}: no _HH-MM-SS start time in its name"))?;
        let phases = std::fs::read_to_string(dir.join("phases.txt"))
            .map_err(|e| format!("{}: {e}", dir.join("phases.txt").display()))?;
        let mut text = String::new();
        GzDecoder::new(std::fs::File::open(&log).map_err(|e| format!("{}: {e}", log.display()))?)
            .read_to_string(&mut text)
            .map_err(|e| format!("{}: {e}", log.display()))?;
        Ok(Trial {
            frames: frames(&text).map_err(|e| format!("{name}: {e}"))?,
            parts: parts(&phases, log_start)?,
        })
    }

    /// The part named NAME.
    pub fn part(&self, name: &str) -> Result<&Part, String> {
        self.parts
            .iter()
            .find(|p| p.name == name)
            .ok_or(format!("no part {name} in phases.txt"))
    }

    /// The numbers of the frames inside PART's window.
    pub fn numbers(&self, part: &Part) -> Result<Numbers, String> {
        let mut ms: Vec<f64> = self
            .frames
            .iter()
            .filter(|f| f.at_s >= part.from_s && f.at_s < part.to_s)
            .map(|f| f.ms)
            .collect();
        if ms.is_empty() {
            return Err(format!(
                "part {}: no frame between {:.1} and {:.1} s",
                part.name, part.from_s, part.to_s
            ));
        }
        ms.sort_by(f64::total_cmp);
        let n = ms.len();
        // the research lead's ranks: the N/2-th and the 0.99*N-th of the sorted frame times
        Ok(Numbers {
            frames: n,
            median_ms: ms[n / 2],
            p99_ms: ms[((0.99 * n as f64) as usize).min(n - 1)],
            over_50ms: ms.iter().filter(|&&m| m > 50.0).count() as f64 / n as f64,
        })
    }
}

/// The one MangoHud log in DIR.
fn only_log(dir: &Path) -> Result<std::path::PathBuf, String> {
    let mut logs: Vec<_> = std::fs::read_dir(dir)
        .map_err(|e| format!("{}: {e}", dir.display()))?
        .filter_map(|e| e.ok().map(|e| e.path()))
        .filter(|p| p.to_str().is_some_and(|s| s.ends_with(".csv.gz")))
        .collect();
    match logs.len() {
        1 => Ok(logs.remove(0)),
        n => Err(format!("{}: {n} *.csv.gz logs, not one", dir.display())),
    }
}

/// Seconds since local midnight of the `_HH-MM-SS` before `.csv` in a log's name.
fn clock_in_name(name: &str) -> Option<f64> {
    let stem = name.strip_suffix(".csv.gz")?;
    let clock = stem.rsplit('_').next()?;
    let hms: Vec<f64> = clock
        .split('-')
        .map(|x| x.parse().ok())
        .collect::<Option<_>>()?;
    match hms[..] {
        [h, m, s] => Some(h * 3600.0 + m * 60.0 + s),
        _ => None,
    }
}

/// Seconds since local midnight of a phases.txt clock, `HH:MM:SS.mmm`.
fn clock(text: &str) -> Option<f64> {
    let hms: Vec<f64> = text
        .split(':')
        .map(|x| x.parse().ok())
        .collect::<Option<_>>()?;
    match hms[..] {
        [h, m, s] => Some(h * 3600.0 + m * 60.0 + s),
        _ => None,
    }
}

/// The frames of a MangoHud log, in order: each frame time finite and above zero, each time finite and
/// none before the one above it - anything else is refused, never dropped or drawn.
fn frames(text: &str) -> Result<Vec<Frame>, String> {
    let mut lines = text.lines().skip(2);
    let header: Vec<&str> = lines.next().ok_or("no column names")?.split(',').collect();
    let col = |name: &str| {
        header
            .iter()
            .position(|h| *h == name)
            .ok_or(format!("no column {name}"))
    };
    let (ms_at, ns_at) = (col("frametime")?, col("elapsed")?);
    let mut frames: Vec<Frame> = Vec::new();
    for (i, line) in lines.filter(|l| !l.is_empty()).enumerate() {
        let cells: Vec<&str> = line.split(',').collect();
        let cell = |at: usize| {
            cells
                .get(at)
                .and_then(|c| c.parse::<f64>().ok())
                .filter(|v| v.is_finite())
                .ok_or(format!("frame {}: unreadable", i + 1))
        };
        let frame = Frame {
            at_s: cell(ns_at)? / 1e9,
            ms: cell(ms_at)?,
        };
        if frame.ms <= 0.0 {
            return Err(format!("frame {}: frame time {} ms", i + 1, frame.ms));
        }
        if frames.last().is_some_and(|last| frame.at_s < last.at_s) {
            return Err(format!("frame {}: earlier than the frame before it", i + 1));
        }
        frames.push(frame);
    }
    Ok(frames)
}

/// The parts of phases.txt, their windows in seconds of a log that started at LOG_START (seconds since
/// local midnight), SETTLE_S dropped at each end.
fn parts(phases: &str, log_start: f64) -> Result<Vec<Part>, String> {
    let mut parts = Vec::new();
    let mut open: Option<(String, f64)> = None;
    for line in phases.lines() {
        let mut words = line.split_whitespace();
        let (Some(_epoch), Some(at), Some(verb), Some(name)) =
            (words.next(), words.next(), words.next(), words.next())
        else {
            continue;
        };
        let at = clock(at).ok_or(format!("phases.txt: unreadable clock in '{line}'"))? - log_start;
        match verb {
            "start" => {
                if let Some((started, _)) = &open {
                    return Err(format!(
                        "phases.txt: 'start {name}' while {started} is open"
                    ));
                }
                if parts.iter().any(|p: &Part| p.name == name) {
                    return Err(format!("phases.txt: part {name} twice"));
                }
                open = Some((name.to_string(), at));
            }
            "end" => match open.take() {
                Some((started, from)) if started == name => parts.push(Part {
                    name: started,
                    from_s: from + SETTLE_S,
                    to_s: at - SETTLE_S,
                }),
                _ => return Err(format!("phases.txt: 'end {name}' without its start")),
            },
            _ => {}
        }
    }
    if let Some((started, _)) = open {
        return Err(format!("phases.txt: part {started} never ends"));
    }
    if parts.is_empty() {
        return Err("phases.txt: no part".into());
    }
    Ok(parts)
}

#[cfg(test)]
mod tests {
    use super::*;

    // Computed apart from this program, from the same logs: the windows the research lead split
    // (one-research main 1c12b34, research/sound-and-games-first/2026-12-13-trial-v6/README.md), and per
    // window the frame times sorted by `LC_ALL=C sort -g` and ranked by awk - median, p99, % over 50 ms.
    // The lead re-sorted the same way and got these (their first figures had been sorted by a de_DE
    // `sort -n`, which reads "." as a thousands separator; their rows in one-research are corrected).
    const V5: &[(&str, f64, f64, f64, f64, f64)] = &[
        ("BASE", 7.2, 57.2, 20.8, 27.8, 0.00),
        // awk over the exact window, 67.223-137.413 s (phases.txt's clocks): 1238 frames
        ("A", 67.2, 137.4, 55.0, 105.3, 67.77),
        ("B", 147.5, 217.7, 28.9, 115.2, 7.88),
        ("C", 230.7, 300.9, 29.6, 44.7, 0.26),
    ];
    const V6: &[(&str, f64, f64, f64, f64, f64)] = &[
        ("BASE", 9.7, 59.7, 20.8, 21.2, 0.00),
        ("P", 69.7, 140.0, 21.9, 37.7, 0.07),
        ("Q", 152.4, 222.5, 20.8, 38.6, 0.16),
    ];

    fn agrees(dir: &str, want: &[(&str, f64, f64, f64, f64, f64)]) {
        let trial =
            Trial::read(&Path::new(env!("CARGO_MANIFEST_DIR")).join("..").join(dir)).unwrap();
        for &(name, from, to, median, p99, over) in want {
            let part = trial.part(name).unwrap();
            let got = trial.numbers(part).unwrap();
            let shown = (
                format!("{:.1} {:.1}", part.from_s, part.to_s),
                format!("{:.1} {:.1}", got.median_ms, got.p99_ms),
                format!("{:.2}", got.over_50ms * 100.0),
            );
            let wanted = (
                format!("{from:.1} {to:.1}"),
                format!("{median:.1} {p99:.1}"),
                format!("{over:.2}"),
            );
            assert_eq!(
                shown, wanted,
                "{dir} {name}: window, median and p99, % over 50 ms"
            );
        }
    }

    #[test]
    fn trial_v5_gives_the_numbers_computed_apart() {
        agrees("results/2026-12-13-trial-v5", V5);
    }

    #[test]
    fn trial_v6_gives_the_numbers_computed_apart() {
        agrees("results/2026-12-13-trial-v6", V6);
    }

    #[test]
    fn a_log_name_carries_its_start() {
        assert_eq!(
            clock_in_name("helldivers2_2026-12-13_00-19-37.csv.gz"),
            Some(19.0 * 60.0 + 37.0)
        );
        assert_eq!(clock_in_name("no-clock.csv.gz"), None);
    }

    #[test]
    fn an_end_without_its_start_is_refused() {
        assert!(parts("1 00:00:10.000 end A\n", 0.0).is_err());
    }

    #[test]
    fn a_part_open_twice_or_never_ended_is_refused() {
        assert!(parts("1 00:00:10.000 start A\n2 00:00:20.000 start B\n", 0.0).is_err());
        assert!(parts("1 00:00:10.000 start A\n", 0.0).is_err());
        let twice = "1 00:00:10.000 start A\n2 00:00:30.000 end A\n3 00:00:40.000 start A\n4 00:01:00.000 end A\n";
        assert!(parts(twice, 0.0).is_err());
    }

    #[test]
    fn an_unreadable_frame_is_refused() {
        let log = |row: &str| format!("os\nx\nframetime,elapsed\n20.8,1000000000\n{row}\n");
        assert_eq!(frames(&log("20.8,2000000000")).unwrap().len(), 2);
        for bad in [
            "nan,2000000000",
            "inf,2000000000",
            "0,2000000000",
            "20.8,nan",
            "20.8,500000000",
        ] {
            assert!(frames(&log(bad)).is_err(), "{bad} was taken");
        }
    }
}
