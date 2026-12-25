#![forbid(unsafe_code)]

use clap::{Parser, Subcommand};
use serde::Serialize;
use std::env;
use std::io::{self, Write};
use std::path::PathBuf;
use std::time::{Duration, SystemTime, UNIX_EPOCH};
use wtftokens::{Meter, Status, reader::Reader};

#[derive(Parser)]
#[command(version, about)]
struct Args {
    #[command(subcommand)]
    command: Option<Command>,
    /// Output one JSON object per update.
    #[arg(long, global = true)]
    json: bool,
    /// Override the Codex sessions directory.
    #[arg(long, global = true)]
    sessions: Option<PathBuf>,
}

#[derive(Subcommand)]
enum Command {
    /// Print the latest recorded account limits.
    Status,
    /// Follow local updates until interrupted.
    Watch,
}

#[derive(Serialize)]
struct Report {
    windows: Vec<Status>,
    skipped_records: usize,
    read_errors: usize,
}

fn sessions_dir() -> Option<PathBuf> {
    env::var_os("CODEX_HOME")
        .map(PathBuf::from)
        .or_else(|| {
            env::var_os("HOME")
                .or_else(|| env::var_os("USERPROFILE"))
                .map(|home| PathBuf::from(home).join(".codex"))
        })
        .map(|dir| dir.join("sessions"))
}

fn display(report: &Report, json: bool) -> io::Result<()> {
    let mut out = io::stdout().lock();
    if json {
        serde_json::to_writer(&mut out, report)?;
        return writeln!(out);
    }
    if report.windows.is_empty() {
        writeln!(out, "No supported Codex quota readings found.")?;
    }
    for row in &report.windows {
        let r = row.reading;
        let label = if r.minutes == 300 {
            "5 hours"
        } else {
            "Weekly"
        };
        if row.expired {
            writeln!(out, "{label:8}  Reset passed. Waiting for a fresh reading.")?;
            continue;
        }
        let reset = chrono::DateTime::from_timestamp(r.reset, 0)
            .map(|t| t.format("%b %d %H:%M UTC").to_string())
            .unwrap_or_else(|| "unknown".to_owned());
        let state = if row.stale() {
            "stale"
        } else {
            row.warning.unwrap_or("ok")
        };
        writeln!(
            out,
            "{label:8}  {:5.1}% left   reset {reset}   {}s ago   {state}",
            100.0 - r.used,
            row.age_seconds
        )?;
        if row.span_seconds > 0 && !row.stale() {
            writeln!(
                out,
                "          +{:.1} points in {}s",
                row.rise_points, row.span_seconds
            )?;
        }
    }
    if report.skipped_records + report.read_errors > 0 {
        writeln!(
            out,
            "Incomplete data: {} skipped records, {} read errors",
            report.skipped_records, report.read_errors
        )?;
    }
    Ok(())
}

fn main() -> io::Result<()> {
    let args = Args::parse();
    let root = args
        .sessions
        .or_else(sessions_dir)
        .ok_or_else(|| io::Error::other("set --sessions to a local session directory"))?;
    let mut meter = Meter::default();
    let mut reader = Reader::default();
    let mut previous = None;
    loop {
        let now = SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .map_err(io::Error::other)?
            .as_secs() as i64;
        reader
            .scan(&root, &mut meter, now)
            .map_err(|_| io::Error::other("cannot read sessions directory; check --sessions"))?;
        let report = Report {
            windows: meter.status(now),
            skipped_records: reader.skipped,
            read_errors: reader.inaccessible,
        };
        let key = (
            report
                .windows
                .iter()
                .map(|w| {
                    (
                        w.reading,
                        w.expired,
                        w.stale(),
                        w.warning,
                        w.rise_points,
                        w.span_seconds,
                    )
                })
                .collect::<Vec<_>>(),
            report.skipped_records,
            report.read_errors,
        );
        if previous.as_ref() != Some(&key) {
            display(&report, args.json)?;
            previous = Some(key);
        }
        if !matches!(args.command, Some(Command::Watch)) {
            return Ok(());
        }
        std::thread::sleep(Duration::from_secs(1));
    }
}
