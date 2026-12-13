//! sagf-charts' invocation surface, declared once with argenv: its commands and arguments. The parser
//! and the lint come from this.
//!
//! ```text
//!   sagf-charts write [--root DIR]    draw the charts into DIR/results/charts (DIR: .. when not given)
//!   sagf-charts check [--root DIR]    draw them and fail if the committed ones differ
//! ```

use argenv_resolve::*;

#[derive(Clone, Copy, PartialEq, Eq, Debug, serde::Serialize)]
#[serde(rename_all = "kebab-case")]
pub enum Command {
    /// Draw the charts into results/charts, replacing what is there.
    Write,
    /// Draw the charts and compare them with results/charts: any difference fails.
    Check,
}

impl Command {
    pub const TOKENS: &'static [&'static str] = &["write", "check"];
}

impl FromRaw for Command {
    fn from_raw(s: &str) -> Option<Command> {
        match s.trim() {
            "write" => Some(Command::Write),
            "check" => Some(Command::Check),
            _ => None,
        }
    }
}

contract! {
    COMMAND: Command = Input {
        key: "command",
        ty: Type::Enum,
        allowed: Command::TOKENS,
        required: true,
        arg: Some(Arg::positional(0)),
        summary: "write draws the README's charts into results/charts; check draws them and fails if the committed ones differ.",
        ..Input::EMPTY
    };

    ROOT: String = Input {
        key: "root",
        ty: Type::String,
        arg: Some(Arg { value_name: "DIR", ..Arg::long("root") }),
        summary: "The low-latency-arch checkout, its results/ holding the trials and the charts (the parent folder when not given: the program runs in charts/).",
        ..Input::EMPTY
    };
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn declaration_is_valid() {
        assert!(
            Contract::problems().is_empty(),
            "{:#?}",
            Contract::problems()
        );
    }

    #[test]
    fn every_command_token_parses() {
        for token in Command::TOKENS {
            assert!(Command::from_raw(token).is_some(), "{token}");
        }
    }
}
