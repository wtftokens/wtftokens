use crate::{Report, reset_time};
use crossterm::{
    cursor::{Hide, MoveTo, Show},
    event::{self, Event, KeyCode, KeyEventKind, KeyModifiers},
    execute, queue,
    style::{Color, Print, ResetColor, SetForegroundColor},
    terminal::{self, Clear, ClearType, EnterAlternateScreen, LeaveAlternateScreen},
};
use std::io::{self, Write};
use std::sync::{
    Arc,
    atomic::{AtomicBool, Ordering},
};
use std::time::{Duration, Instant};
use wtftokens::sessions::Session;

pub struct Screen {
    stop: Arc<AtomicBool>,
    color: bool,
    activity: bool,
    tree: bool,
    offset: usize,
    previous: Vec<Line>,
    size: (usize, u16),
}

impl Drop for Screen {
    fn drop(&mut self) {
        let _ = execute!(io::stdout(), ResetColor, Show, LeaveAlternateScreen);
        let _ = terminal::disable_raw_mode();
    }
}

impl Screen {
    pub fn enter() -> io::Result<Self> {
        let stop = Arc::new(AtomicBool::new(false));
        #[cfg(unix)]
        for signal in [
            signal_hook::consts::SIGINT,
            signal_hook::consts::SIGTERM,
            signal_hook::consts::SIGHUP,
        ] {
            signal_hook::flag::register(signal, stop.clone())?;
        }
        terminal::enable_raw_mode()?;
        let screen = Self {
            stop,
            color: std::env::var_os("NO_COLOR").is_none(),
            activity: false,
            tree: false,
            offset: 0,
            previous: Vec::new(),
            size: (0, 0),
        };
        execute!(io::stdout(), EnterAlternateScreen, Hide)?;
        Ok(screen)
    }

    pub fn show(
        &mut self,
        report: &Report,
        sessions: &[Session],
        failed: bool,
        interval: Duration,
    ) -> io::Result<bool> {
        let deadline = Instant::now() + interval;
        loop {
            if self.stop.load(Ordering::Relaxed) {
                return Ok(true);
            }
            let (width, height) = terminal::size()?;
            let width = usize::from(width.saturating_sub(1)).min(84);
            self.offset = self.offset.min(sessions.len().saturating_sub(1));
            let lines = layout(
                report,
                sessions,
                self.activity.then_some((self.offset, self.tree)),
                failed,
                width,
                height.into(),
            );
            let mut out = io::stdout().lock();
            if self.size != (width, height) {
                queue!(out, Clear(ClearType::All))?;
                self.previous.clear();
                self.size = (width, height);
            }
            for y in 0..height {
                let index = usize::from(y);
                if self.previous.get(index) == lines.get(index) {
                    continue;
                }
                queue!(out, MoveTo(0, y), Clear(ClearType::CurrentLine))?;
                if let Some((color, text)) = lines.get(usize::from(y)) {
                    if self.color {
                        queue!(out, SetForegroundColor(*color))?;
                    }
                    queue!(out, Print(text.chars().take(width).collect::<String>()))?;
                }
            }
            out.flush()?;
            self.previous = lines;
            drop(out);
            let Some(wait) = deadline.checked_duration_since(Instant::now()) else {
                break;
            };
            if !event::poll(wait)? {
                break;
            }
            if let Event::Key(key) = event::read()?
                && key.kind == KeyEventKind::Press
            {
                match key.code {
                    KeyCode::Char('q') | KeyCode::Esc => return Ok(true),
                    KeyCode::Char('c') if key.modifiers.contains(KeyModifiers::CONTROL) => {
                        return Ok(true);
                    }
                    KeyCode::Tab | KeyCode::Left | KeyCode::Right => self.activity = !self.activity,
                    KeyCode::Char('t') if self.activity => {
                        self.tree = !self.tree;
                        self.offset = 0;
                    }
                    KeyCode::Home => self.offset = 0,
                    KeyCode::PageUp => {
                        self.offset = self
                            .offset
                            .saturating_sub(usize::from(height.saturating_sub(6) / 2).max(1))
                    }
                    KeyCode::PageDown => {
                        self.offset += usize::from(height.saturating_sub(6) / 2).max(1)
                    }
                    KeyCode::Up | KeyCode::Char('k') => self.offset = self.offset.saturating_sub(1),
                    KeyCode::Down | KeyCode::Char('j') => self.offset += 1,
                    _ => {}
                }
            }
        }
        Ok(false)
    }
}

type Line = (Color, String);
const ACCENT: Color = Color::DarkCyan;
const NORMAL: Color = Color::Reset;

fn age(seconds: u64) -> String {
    match seconds {
        0..60 => format!("{seconds}s"),
        60..3600 if seconds.is_multiple_of(60) => format!("{}m", seconds / 60),
        60..3600 => format!("{}m {}s", seconds / 60, seconds % 60),
        3600..86400 => format!("{}h", seconds / 3600),
        _ => format!("{}d", seconds / 86400),
    }
}

fn layout(
    report: &Report,
    sessions: &[Session],
    activity: Option<(usize, bool)>,
    failed: bool,
    width: usize,
    height: usize,
) -> Vec<Line> {
    let mut lines = vec![];
    let compact = width < 64 || height < 18;
    let title = if matches!(activity, Some((_, true))) {
        "Session tree"
    } else if activity.is_some() {
        "Session history"
    } else {
        "Account quota"
    };
    let heading = if compact {
        format!("  wtftokens   {title}")
    } else {
        format!("  wtftokens   /   Codex     {title}")
    };
    lines.push((ACCENT, heading));
    if !compact {
        lines.push((NORMAL, String::new()));
    }
    if let Some((offset, tree)) = activity {
        let children = sessions.iter().filter(|s| s.parent.is_some()).count();
        let nested = sessions
            .iter()
            .filter(|s| s.depth.is_some_and(|d| d >= 2))
            .count();
        lines.push((
            NORMAL,
            format!(
                "  {} threads   {children} linked   {nested} nested",
                sessions.len()
            ),
        ));
        if sessions.is_empty() {
            lines.push((NORMAL, "  No session metadata".into()));
        }
        let ordered = if tree {
            tree_order(sessions)
        } else {
            sessions.iter().collect()
        };
        for s in ordered.into_iter().skip(offset).take(height) {
            let indent = if tree {
                "  ".repeat(s.depth.unwrap_or(0).min(5))
            } else {
                String::new()
            };
            lines.push((tone(s), format!("  {indent}{}", summary(s))));
            let when = s
                .age_seconds
                .map(|secs| format!("{} ago", age(secs as u64)))
                .unwrap_or_else(|| "age unknown".into());
            let stats = if compact {
                format!(
                    "    {} failed   {} loops   {when}",
                    s.failures, s.failure_loops
                )
            } else {
                format!(
                    "    {indent}{when}   {} turns   {} commands   {} failed   {} loops",
                    s.turns, s.commands, s.failures, s.failure_loops
                )
            };
            lines.push((NORMAL, stats));
        }
    } else {
        for (minutes, label) in [(10080, "Weekly"), (300, "5 hours")] {
            let Some(row) = report.windows.iter().find(|r| r.reading.minutes == minutes) else {
                lines.push((NORMAL, format!("  {label:<8}   No reading")));
                continue;
            };
            if row.expired {
                lines.push((
                    Color::DarkYellow,
                    format!("  {label:<8}   Reset passed · awaiting update"),
                ));
                continue;
            }
            let left = 100. - row.reading.used;
            let state = if row.stale() {
                "stale"
            } else {
                row.warning.unwrap_or("current")
            };
            let tone = match state {
                "critical" | "limit reached" => Color::Red,
                "current" => ACCENT,
                _ => Color::DarkYellow,
            };
            let change = if row.span_seconds == 0 || row.stale() {
                "Change unknown".to_owned()
            } else {
                format!(
                    "+{:.1} pts in {}",
                    row.rise_points,
                    age(row.span_seconds as u64)
                )
            };
            let reset = reset_time(row.reading.reset);
            let ago = age(row.age_seconds as u64);
            let summary = if width < 52 {
                format!("  {label:<7} {left:>5.1}% left  {state}")
            } else {
                format!("  {label:<8}  {left:>5.1}% left   {state}   ·   {ago} ago")
            };
            lines.push((tone, summary));
            if !compact {
                let n = width.saturating_sub(5);
                let filled = (left * n as f64 / 100.).round() as usize;
                lines.push((
                    tone,
                    format!("  {}{}", "━".repeat(filled), "·".repeat(n - filled)),
                ));
                lines.push((NORMAL, format!("  {change:<25}  Resets {reset}")));
                lines.push((NORMAL, String::new()));
            } else if height >= 10 {
                lines.push((NORMAL, format!("  {change}  ·  {ago} ago")));
                lines.push((NORMAL, format!("  Reset {reset}")));
            }
        }
        if report.windows.iter().any(|row| row.warning.is_some()) {
            lines.push((
                Color::DarkYellow,
                "  Check concurrent sessions before starting more work.".into(),
            ));
        }
        let active = sessions.iter().filter(|s| s.state == "active").count();
        let nested = sessions
            .iter()
            .filter(|s| s.state == "active" && s.depth.is_some_and(|d| d >= 2))
            .count();
        if sessions.iter().any(|s| s.loop_warning) {
            lines.push((
                Color::Red,
                "  Repeated command failures · inspect retries".into(),
            ));
        }
        if sessions.is_empty() {
            lines.push((NORMAL, "  Session activity unknown".into()));
        } else {
            lines.push((
                if nested > 0 {
                    Color::DarkYellow
                } else {
                    NORMAL
                },
                format!("  Active threads   {active}   ·   {nested} nested"),
            ));
        }
        if !compact {
            for s in sessions.iter().filter(|s| s.recent()).take(3) {
                lines.push((tone(s), format!("    {}", summary(s))));
            }
        }
    }
    let mut footer = vec![];
    if failed {
        footer.push((Color::DarkYellow, "  Desktop notification failed".into()));
    }
    if report.unidentified > 0 {
        footer.push((
            Color::DarkYellow,
            format!("  {} files without session metadata", report.unidentified),
        ));
    }
    if report.skipped_records > 0 || report.read_errors > 0 {
        footer.push((
            Color::DarkYellow,
            format!(
                "  {} skipped · {} read errors",
                report.skipped_records, report.read_errors
            ),
        ));
    }
    let keys = match activity {
        Some((_, true)) => "q quit   Tab quota   t recent   ↑↓ scroll",
        Some((_, false)) => "q quit   Tab quota   t tree   ↑↓ scroll",
        None => "q quit   Tab activity",
    };
    if !compact && lines.len() + footer.len() + 1 < height {
        lines.push((NORMAL, String::new()));
    }
    footer.push((ACCENT, format!("  {keys}")));
    lines.truncate(height.saturating_sub(footer.len()).max(3));
    lines.extend(footer);
    lines
}

// Start with roots and unresolved threads. Only resolved edges are followed,
// so cycles stay visible without re-enqueuing their members.
fn tree_order(sessions: &[Session]) -> Vec<&Session> {
    let mut children = std::collections::HashMap::<usize, Vec<&Session>>::new();
    let mut stack = Vec::new();
    for s in sessions.iter().rev() {
        if let (Some(parent), Some(_)) = (s.parent, s.depth) {
            children.entry(parent).or_default().push(s);
        } else {
            stack.push(s);
        }
    }
    let mut ordered = Vec::with_capacity(sessions.len());
    while let Some(s) = stack.pop() {
        ordered.push(s);
        if let Some(list) = children.remove(&s.label) {
            stack.extend(list);
        }
    }
    ordered
}

fn tone(s: &Session) -> Color {
    if s.loop_warning {
        Color::Red
    } else if s.partial || s.depth.is_none() || s.depth.is_some_and(|d| d > 1) {
        Color::DarkYellow
    } else {
        NORMAL
    }
}

pub fn summary(s: &Session) -> String {
    let link = match (s.parent, s.depth) {
        (Some(parent), Some(depth)) => format!("{} of #{parent} · depth {depth}", s.lineage),
        _ => s.lineage.to_owned(),
    };
    let state = if s.loop_warning {
        "retry loop?"
    } else {
        s.state
    };
    let partial = if s.partial { " · partial" } else { "" };
    let children = match s.children {
        0 => String::new(),
        1 => " · 1 child".into(),
        count => format!(" · {count} children"),
    };
    format!("#{:<4} {state:<11} {link}{children}{partial}", s.label)
}
#[cfg(test)]
mod tests {
    use super::*;
    use wtftokens::{Meter, Reading};

    #[test]
    fn compact_missing_stale_and_expired_snapshots() {
        let mut meter = Meter::default();
        meter.ingest(
            Reading {
                minutes: 10080,
                at: 10,
                used: 96.,
                reset: 500,
            },
            10,
        );
        let frame = |now| {
            let report = Report {
                windows: meter.status(now),
                read_errors: 0,
                unidentified: 0,
                skipped_records: 0,
            };
            layout(&report, &[], None, false, 39, 8)
                .into_iter()
                .map(|(_, text)| text)
                .collect::<Vec<_>>()
                .join("\n")
        };
        assert_eq!(
            frame(131),
            "  wtftokens   Account quota\n  Weekly    4.0% left  stale\n  5 hours    No reading\n  Session activity unknown\n  q quit   Tab activity"
        );
        assert!(frame(130).contains("critical"));
        assert!(frame(500).contains("Reset passed"));
        assert!(!frame(500).contains("4.0%"));
    }
}
