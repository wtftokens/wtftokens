#![forbid(unsafe_code)]

mod alerts;
mod budget;
mod dashboard;
mod history;
mod menu;
mod menu_watch;
use clap::{Parser, Subcommand};
use serde::Serialize;
use std::env;
use std::io::{self, IsTerminal, Write};
use std::path::PathBuf;
use std::time::Duration;
use wtftokens::detection::{DEFAULT_CRITICAL, DEFAULT_RAPID, DEFAULT_WARN};
use wtftokens::{Meter, Status, Thresholds, reader::Reader};

#[derive(Parser)]
#[command(version, about)]
struct Args {
    #[command(subcommand)]
    command: Option<Command>,
    /// Disable the interactive terminal view.
    #[arg(long, global = true)]
    plain: bool,
    /// Output one JSON object per update.
    #[arg(long, global = true)]
    json: bool,
    /// Warn at this percentage consumed.
    #[arg(long, global = true, default_value_t = DEFAULT_WARN)]
    warn_at: u8,
    /// Escalate at this percentage consumed.
    #[arg(long, global = true, default_value_t = DEFAULT_CRITICAL)]
    critical_at: u8,
    /// Weekly percentage point increase within ten minutes.
    #[arg(long, global = true, default_value_t = DEFAULT_RAPID)]
    rapid_points: u8,
    /// Override the Codex sessions directory.
    #[arg(long, global = true)]
    sessions: Option<PathBuf>,
}

#[derive(Subcommand)]
enum Command {
    #[command(hide = true)]
    MenuWatch {
        #[arg(long, requires = "tokens")]
        smart: bool,
        #[arg(long, value_parser=clap::value_parser!(u64).range(1..))]
        away: Option<u64>,
        #[arg(long)]
        chat_links: bool,
        #[arg(long, requires = "chat_links")]
        titles: bool,
        #[arg(long)]
        codex_limits: bool,
        #[arg(long)]
        claude_chats: bool,
        #[arg(long)]
        sustained: bool,
        #[arg(long, value_parser=clap::value_parser!(u64).range(1..))]
        tokens: Option<u64>,
    },
    #[command(hide = true)]
    Menu {
        #[arg(long)]
        recent: bool,
        #[arg(long)]
        chat_links: bool,
        since: i64,
        until: i64,
        #[arg(long)]
        titles: bool,
        #[arg(long)]
        claude: bool,
        #[arg(long, requires = "claude")]
        quota_input: bool,
        #[arg(long, requires = "chat_links")]
        budget_input: bool,
    },
    /// Print the latest recorded account limits.
    Status,
    /// List reconstructed threads, parent links and failure episodes.
    Sessions,
    /// Show observed token usage by UTC day, thread and linked subagent.
    Report {
        /// Expand one breakdown instead of showing the summary.
        #[arg(long, value_enum)]
        by: Option<history::Group>,
        /// Include responses from this UTC day (YYYY-MM-DD).
        #[arg(long,value_parser=history::date)]
        day: Option<time::Date>,
        /// Read Claude Code project transcripts.
        #[arg(long)]
        claude: bool,
    },
    /// Follow local updates until interrupted.
    Watch {
        /// Send generic desktop warnings on macOS or Linux.
        #[arg(long)]
        notify: bool,
        /// Include Claude Code bursts when monitoring local sessions.
        #[arg(long, requires = "notify", conflicts_with = "quota_only")]
        with_claude: bool,
        /// Only notify for account allowance changes.
        #[arg(long,requires="notify",conflicts_with_all=["sessions_only","session_tokens"])]
        quota_only: bool,
        /// Only notify for high use in a single chat.
        #[arg(long, requires = "notify")]
        sessions_only: bool,
        /// Five-minute uncached input plus output threshold per thread (default 50000).
        #[arg(long,requires="notify",value_parser=clap::value_parser!(u64).range(1..))]
        session_tokens: Option<u64>,
    },
}

#[derive(Serialize)]
struct Report {
    windows: Vec<Status>,
    skipped_records: usize,
    read_errors: usize,
    #[serde(skip)]
    unidentified: usize,
    #[serde(skip)]
    oversized: usize,
}

fn provider_dir(variable: &str, default: &str, folder: &str) -> Option<PathBuf> {
    env::var_os(variable)
        .filter(|p| !p.is_empty())
        .map(PathBuf::from)
        .or_else(|| {
            env::var_os("HOME")
                .filter(|p| !p.is_empty())
                .or_else(|| env::var_os("USERPROFILE").filter(|p| !p.is_empty()))
                .map(|home| PathBuf::from(home).join(default))
        })
        .map(|dir| dir.join(folder))
}

fn sessions_dir() -> Option<PathBuf> {
    provider_dir("CODEX_HOME", ".codex", "sessions")
}

fn claude_dir() -> Option<PathBuf> {
    provider_dir("CLAUDE_CONFIG_DIR", ".claude", "projects")
}

fn reset_time(epoch: i64) -> String {
    time::OffsetDateTime::from_unix_timestamp(epoch)
        .ok()
        .and_then(|t| {
            t.format(time::macros::format_description!(
                "[month repr:short] [day] [hour]:[minute] UTC"
            ))
            .ok()
        })
        .unwrap_or_else(|| "unknown".into())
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
        let reset = reset_time(r.reset);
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

fn unix_time() -> i64 {
    time::OffsetDateTime::now_utc().unix_timestamp()
}

fn main() -> io::Result<()> {
    let args = Args::parse();
    if matches!(
        args.command,
        Some(Command::Menu {
            chat_links: true,
            ..
        })
    ) && io::stdout().is_terminal()
    {
        return Err(io::Error::other("chat links require a private menu pipe"));
    }
    let use_claude = matches!(
        args.command,
        Some(Command::Menu { claude: true, .. } | Command::Report { claude: true, .. })
    );
    let root = args
        .sessions
        .or_else(|| {
            if use_claude {
                claude_dir()
            } else {
                sessions_dir()
            }
        })
        .ok_or_else(|| io::Error::other("set --sessions to a local session directory"))?;
    if let Some(Command::MenuWatch {
        smart,
        away,
        chat_links,
        titles,
        codex_limits,
        claude_chats,
        sustained,
        tokens,
    }) = args.command
    {
        if chat_links && io::stdout().is_terminal() {
            return Err(io::Error::other("chat links require a private menu pipe"));
        }
        return menu_watch::run(
            &root,
            codex_limits,
            claude_chats,
            sustained,
            tokens,
            chat_links.then_some(titles),
            menu_watch::Modes { smart, away },
        );
    }
    let budgets = if matches!(
        args.command,
        Some(Command::Menu {
            budget_input: true,
            ..
        })
    ) {
        budget::read(io::stdin().lock())?
    } else {
        Vec::new()
    };
    let start = budget::earliest(&budgets);
    if use_claude {
        let now = unix_time();
        let read = |day, range, titles| {
            wtftokens::sessions::claude::history_replay(&root, now, day, range, titles, start)
                .map_err(|_| io::Error::other("cannot read Claude Code history"))
        };
        return match args.command {
            Some(Command::Menu {
                since,
                until,
                titles,
                quota_input,
                recent,
                chat_links,
                ..
            }) => {
                let meter = if quota_input {
                    menu::quota(io::stdin().lock(), now, start)
                } else {
                    Meter::default()
                };
                let pair = if recent { meter.comparison(now) } else { None };

                // A status line can report allowance even with local chat saving disabled.
                let history = match read(None, Some(menu::interval(pair, since, until)), titles) {
                    Ok(history) => history,
                    Err(_) if quota_input && !meter.status(now).is_empty() => {
                        wtftokens::sessions::report::History {
                            read_errors: 1,
                            ..Default::default()
                        }
                    }
                    Err(error) => return Err(error),
                };
                menu::send(history, pair, chat_links, &meter, now, &budgets)
            }
            Some(Command::Report { by, day, .. }) => {
                history::display(read(day, None, false)?, by, args.json)
            }
            _ => unreachable!(),
        };
    }
    let thresholds = Thresholds::new(args.warn_at, args.critical_at, args.rapid_points)
        .map_err(|message| io::Error::new(io::ErrorKind::InvalidInput, message))?;
    let mut meter = Meter::with_thresholds(thresholds);
    meter.enable_budgets(start, unix_time());
    if matches!(args.command, Some(Command::Menu { recent: true, .. })) {
        meter.enable_comparison();
    }

    let interactive = !args.json
        && !args.plain
        && !matches!(
            args.command,
            Some(
                Command::Status | Command::Menu { .. } | Command::Sessions | Command::Report { .. }
            )
        )
        && io::stdout().is_terminal()
        && io::stdin().is_terminal()
        && env::var("TERM").as_deref() != Ok("dumb");
    let threshold = match args.command {
        Some(Command::Watch {
            notify: true,
            session_tokens,
            quota_only: false,
            ..
        }) => Some(session_tokens.unwrap_or(50_000)),
        _ => None,
    };
    let notify = matches!(args.command, Some(Command::Watch { notify: true, .. }));
    let quota = !matches!(
        args.command,
        Some(Command::Watch {
            sessions_only: true,
            ..
        })
    );
    let mut reader = if interactive
        || threshold.is_some()
        || matches!(
            args.command,
            Some(Command::Menu { .. } | Command::Sessions | Command::Report { .. })
        ) {
        Reader::with_sessions()
    } else {
        Reader::default()
    };
    let mut screen = interactive.then(dashboard::Screen::enter).transpose()?;
    let mut previous = None;
    let mut alerts = notify.then(alerts::Alerts::default);
    let mut notification_failed = false;
    let both = matches!(
        args.command,
        Some(Command::Watch {
            with_claude: true,
            ..
        })
    );
    let mut claude = wtftokens::sessions::claude::Watcher::default();
    let mut claude_alerts = alerts::Alerts::default();
    let mut next_scan = 0;
    loop {
        let clock = unix_time();
        if both
            && clock >= next_scan
            && let (Some(dir), Some(limit)) = (claude_dir(), threshold)
        {
            next_scan = clock + 10;
            if let Ok(rows) = claude.sessions(&dir, clock, limit)
                && claude_alerts.update(&[], &rows).is_err()
            {
                notification_failed = true;
            }
        }
        if !(both && !root.exists()) {
            reader
                .scan_with_clock(&root, &mut meter, &unix_time)
                .map_err(|_| {
                    io::Error::other("cannot read sessions directory; check --sessions")
                })?;
        }
        if let Some(Command::Menu {
            since,
            until,
            titles,
            recent,
            chat_links,
            ..
        }) = args.command
        {
            let now = unix_time();
            let pair = if recent { meter.comparison(now) } else { None };
            let mut history = reader.menu_replay(now, menu::interval(pair, since, until), start);
            if titles && let Some(parent) = root.parent() {
                reader.add_titles(&mut history, &parent.join("session_index.jsonl"));
            }
            return menu::send(history, pair, chat_links, &meter, now, &budgets);
        }
        if let Some(Command::Report { by, day, .. }) = args.command {
            return history::display(reader.history(unix_time(), day), by, args.json);
        }
        if matches!(args.command, Some(Command::Sessions)) {
            return list_sessions(&mut reader, args.json);
        }
        let report = Report {
            oversized: reader.oversized,
            windows: meter.status(unix_time()),
            skipped_records: reader.skipped,
            read_errors: reader.inaccessible,
            unidentified: if interactive {
                reader.unidentified_files()
            } else {
                0
            },
        };
        let mut recent = if interactive || threshold.is_some() {
            reader.sessions(unix_time())
        } else {
            Vec::new()
        };
        if let Some(limit) = threshold {
            for session in &mut recent {
                session.high_usage = session.recent_work.is_some_and(|n| n >= limit);
            }
        }
        if let Some(alerts) = alerts.as_mut()
            && alerts
                .update(if quota { &report.windows } else { &[] }, &recent)
                .is_err()
            && !notification_failed
        {
            notification_failed = true;
            if !interactive {
                eprintln!(
                    "Desktop notification failed. Check OS permissions and notification support."
                );
            }
        }
        let interval = Duration::from_millis(750);
        if let Some(screen) = screen.as_mut() {
            if screen.show(&report, &recent, notification_failed, interval)? {
                return Ok(());
            }
            continue;
        }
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
        if !matches!(args.command, Some(Command::Watch { .. })) {
            return Ok(());
        }
        std::thread::sleep(interval);
    }
}

fn list_sessions(reader: &mut Reader, json: bool) -> io::Result<()> {
    #[derive(Serialize)]
    struct History {
        sessions: Vec<wtftokens::sessions::Session>,
        skipped_records: usize,
        read_errors: usize,
        unidentified_files: usize,
    }
    let history = History {
        sessions: reader.sessions(unix_time()),
        skipped_records: reader.skipped,
        read_errors: reader.inaccessible,
        unidentified_files: reader.unidentified_files(),
    };
    let mut out = io::stdout().lock();
    if json {
        serde_json::to_writer(&mut out, &history)?;
        return writeln!(out);
    }
    writeln!(
        out,
        "{} threads   {} unidentified files   {} skipped records   {} read errors",
        history.sessions.len(),
        history.unidentified_files,
        history.skipped_records,
        history.read_errors
    )?;
    for s in history.sessions {
        writeln!(
            out,
            "{}   {} turns   {} commands   {} failed   {} unknown outcomes   {} loops",
            dashboard::summary(&s),
            s.turns,
            s.commands,
            s.failures,
            s.unknown_outcomes,
            s.failure_loops
        )?;
    }
    Ok(())
}
