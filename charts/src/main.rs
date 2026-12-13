//! sagf-charts: the README's charts and numbers of the sound-and-games-first trials, drawn from their
//! MangoHud logs in results/ - each chart in a light and a dark version, as SVG, and the numbers as the
//! README's table between its `sagf-charts:numbers` markers. `write` writes them, `check` (CI) fails when
//! what is committed is not what the logs give.
//!
//! The invocation surface is declared once, in `contract.rs` (argenv).

mod contract;
mod draw;
mod trial;

use argenv_resolve::{InputResolveExt, OnProblems, Resolution};
use contract::{Command, Contract};
use std::path::{Path, PathBuf};

/// The README's lines around the table this program writes.
const TABLE_OPEN: &str = "<!-- sagf-charts:numbers (written by charts/: cargo run -- write) -->";
const TABLE_CLOSE: &str = "<!-- /sagf-charts:numbers -->";

fn main() {
    let r = Contract::parse_and_lint(OnProblems::FailOnError);
    if let Err(e) = run(&r) {
        eprintln!("sagf-charts: {e}");
        std::process::exit(1);
    }
}

fn run(r: &Resolution) -> Result<(), String> {
    let root = PathBuf::from(
        Contract::ROOT
            .get_from(r)
            .filter(|s| !s.is_empty())
            .unwrap_or_else(|| "..".into()),
    );
    let command = Contract::COMMAND
        .get_from(r)
        .ok_or("a command: write or check")?;
    let files = draw_files(&root)?;
    match command {
        Command::Write => write_files(&root, &files),
        Command::Check => check_files(&root, &files),
    }
}

/// Every file this program owns, by its path under the checkout, as the trials draw it: the charts, and
/// the README with its table.
fn draw_files(root: &Path) -> Result<Vec<(String, String)>, String> {
    let v5 = trial::Trial::read(&root.join("results/2026-12-13-trial-v5"))?;
    let v6 = trial::Trial::read(&root.join("results/2026-12-13-trial-v6"))?;
    let mut files: Vec<(String, String)> = draw::all(&v5, &v6)?
        .into_iter()
        .map(|(name, svg)| (format!("results/charts/{name}"), svg))
        .collect();
    let readme = read(root, "README.md")?;
    files.push((
        "README.md".into(),
        with_table(&readme, &draw::table(&v5, &v6)?)?,
    ));
    Ok(files)
}

/// README with the text between its table markers replaced by TABLE.
fn with_table(readme: &str, table: &str) -> Result<String, String> {
    let open = readme
        .find(TABLE_OPEN)
        .ok_or(format!("README.md: no line {TABLE_OPEN}"))?;
    let body = open + TABLE_OPEN.len();
    let close = body
        + readme[body..].find(TABLE_CLOSE).ok_or(format!(
            "README.md: no line {TABLE_CLOSE} after the opening one"
        ))?;
    Ok(format!("{}\n{table}{}", &readme[..body], &readme[close..]))
}

fn read(root: &Path, path: &str) -> Result<String, String> {
    std::fs::read_to_string(root.join(path)).map_err(|e| format!("{path}: {e}"))
}

fn write_files(root: &Path, files: &[(String, String)]) -> Result<(), String> {
    for (path, text) in files {
        let at = root.join(path);
        if let Some(dir) = at.parent() {
            std::fs::create_dir_all(dir).map_err(|e| format!("{}: {e}", dir.display()))?;
        }
        std::fs::write(&at, text).map_err(|e| format!("{path}: {e}"))?;
        println!("wrote {path}");
    }
    Ok(())
}

fn check_files(root: &Path, files: &[(String, String)]) -> Result<(), String> {
    let stale: Vec<&str> = files
        .iter()
        .filter(|(path, text)| read(root, path).ok().as_deref() != Some(text.as_str()))
        .map(|(path, _)| path.as_str())
        .collect();
    if stale.is_empty() {
        println!("the {} files are what the logs give", files.len());
        Ok(())
    } else {
        Err(format!(
            "not what the logs give: {} (run `cargo run -- write` in charts/)",
            stale.join(", ")
        ))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_table_replaces_only_what_is_between_its_markers() {
        let readme = format!("a\n{TABLE_OPEN}\nold\n{TABLE_CLOSE}\nb\n");
        assert_eq!(
            with_table(&readme, "new\n").unwrap(),
            format!("a\n{TABLE_OPEN}\nnew\n{TABLE_CLOSE}\nb\n")
        );
    }

    #[test]
    fn a_readme_without_the_markers_is_refused() {
        assert!(with_table("no markers\n", "new\n").is_err());
    }
}
