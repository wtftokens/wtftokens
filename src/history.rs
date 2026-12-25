use clap::ValueEnum;
use std::io::{self, Write};
use wtftokens::sessions::report::{History, Tokens};

#[derive(ValueEnum, Clone, Copy, PartialEq)]
pub enum Group {
    Day,
    Session,
    Subagent,
}

pub fn date(value: &str) -> Result<time::Date, String> {
    time::Date::parse(
        value,
        time::macros::format_description!("[year]-[month]-[day]"),
    )
    .map_err(|_| "use a valid UTC date (YYYY-MM-DD)".to_owned())
}

fn number(n: u64) -> String {
    let digits = n.to_string();
    let mut out = String::new();
    for (i, digit) in digits.chars().enumerate() {
        if i > 0 && (digits.len() - i).is_multiple_of(3) {
            out.push(',');
        }
        out.push(digit);
    }
    out
}

fn row(out: &mut impl Write, label: &str, tokens: Tokens) -> io::Result<()> {
    writeln!(
        out,
        "{label:<25} {:>13} {:>13} {:>11} {:>14}",
        number(tokens.input),
        number(tokens.cached_input),
        number(tokens.output),
        number(tokens.total)
    )
}

pub fn display(mut history: History, by: Option<Group>, json: bool) -> io::Result<()> {
    let mut out = io::stdout().lock();
    let detail = history
        .sessions
        .iter()
        .filter(|s| s.tokens.is_some())
        .count();
    let snapshots = history
        .sessions
        .iter()
        .filter(|s| s.snapshot_total.is_some())
        .count();
    let partial = history.sessions.iter().filter(|s| s.partial).count();
    if by == Some(Group::Subagent) {
        history.sessions.retain(|s| s.depth.is_some_and(|d| d > 0));
    }
    if by == Some(Group::Day) {
        history.sessions.clear();
    }
    if json {
        serde_json::to_writer(&mut out, &history)?;
        return writeln!(out);
    }
    writeln!(
        out,
        "wtftokens  /  Usage     {} UTC",
        history.day_utc.as_deref().unwrap_or("All dates")
    )?;
    if let Some(t) = history.total {
        writeln!(
            out,
            "{} tokens across {} responses   ·   {} detailed threads",
            number(t.total),
            number(t.responses),
            detail
        )?;
        writeln!(
            out,
            "{} uncached input + output",
            number(t.total - t.cached_input)
        )?;
        if let Some(children) = history.subagent_total {
            writeln!(
                out,
                "{} from linked subagents (included above)",
                number(children.total)
            )?;
        }
    } else {
        writeln!(out, "No detailed responses for this period.")?;
    }
    writeln!(
        out,
        "Cached input is included in input. Totals are observed tokens, not quota."
    )?;
    if by.is_none() || by == Some(Group::Day) {
        writeln!(
            out,
            "\n{:<25} {:>13} {:>13} {:>11} {:>14}",
            "DAY", "INPUT", "CACHED", "OUTPUT", "TOTAL"
        )?;
        for (date, t) in history.days.iter().rev() {
            row(&mut out, date, *t)?;
        }
    }
    for (group, name) in [
        (Group::Session, "SESSION · START UTC"),
        (Group::Subagent, "SUBAGENT · PARENT"),
    ] {
        if by.is_some_and(|v| v != group) {
            continue;
        }
        writeln!(
            out,
            "\n{name:<25} {:>13} {:>13} {:>11} {:>14}",
            "INPUT", "CACHED", "OUTPUT", "TOTAL"
        )?;
        let mut shown = 0;
        for s in &history.sessions {
            if group == Group::Subagent && !s.depth.is_some_and(|d| d > 0) {
                continue;
            }
            if by.is_none() && s.tokens.is_none() {
                continue;
            }
            let label = if group == Group::Subagent {
                format!(
                    "#{} → #{}  depth {}",
                    s.label,
                    s.parent.unwrap_or_default(),
                    s.depth.unwrap_or_default()
                )
            } else {
                format!(
                    "#{}  {}",
                    s.label,
                    s.started_utc.as_deref().unwrap_or("unknown")
                )
            };
            if let Some(t) = s.tokens {
                row(&mut out, &label, t)?;
            } else if let Some(total) = s.snapshot_total {
                writeln!(
                    out,
                    "{label:<25}  snapshot only · {} (excluded)",
                    number(total)
                )?;
            } else {
                writeln!(out, "{label:<25}  no detailed usage")?;
            }
            shown += 1;
            if by.is_none() && shown == 5 {
                break;
            }
        }
        if shown == 0 {
            writeln!(out, "No matching detailed usage.")?;
        }
    }
    if by.is_none() {
        writeln!(
            out,
            "\nTop five per list. Use --by session or --by subagent for all rows."
        )?;
    }
    if history.day_utc.is_none() {
        writeln!(
            out,
            "{snapshots} snapshot-only threads excluded. Thread rows show direct usage only."
        )?;
    }
    writeln!(
        out,
        "{} skipped records · {} read errors · {} unidentified files · {} conflicts · {partial} partial threads",
        history.skipped_records, history.read_errors, history.unidentified_files, history.conflicts
    )
}
