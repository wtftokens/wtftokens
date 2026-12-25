use crate::{Report, reset_time};
use crossterm::{
    cursor::{Hide, MoveTo, Show},
    event::{self, Event, KeyCode, KeyEventKind, KeyModifiers},
    execute, queue,
    style::{Attribute, Color, Print, ResetColor, SetAttribute, SetForegroundColor},
    terminal::{self, Clear, ClearType, EnterAlternateScreen, LeaveAlternateScreen},
};
use std::io::{self, Write};
use std::sync::{
    Arc,
    atomic::{AtomicBool, Ordering},
};
use std::time::{Duration, Instant};
use wtftokens::sessions::{Session, Warning};

pub struct Screen {
    stop: Arc<AtomicBool>,
    color: bool,
    activity: bool,
    diagnostics: bool,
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
            diagnostics: false,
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
            let (cols, height) = terminal::size()?;
            let width = usize::from(cols.saturating_sub(1)).min(96);
            self.offset = self.offset.min(sessions.len().saturating_sub(1));
            let page = usize::from(height.saturating_sub(7)).max(1);
            let page = if width >= 78 { page } else { (page / 2).max(1) };
            let lines = if self.diagnostics {
                diagnostics(report, failed, width, height.into())
            } else {
                layout(
                    report,
                    sessions,
                    self.activity.then_some((self.offset, self.tree)),
                    failed,
                    width,
                    height.into(),
                )
            };
            let mut out = io::stdout().lock();
            if self.size != (usize::from(cols), height) {
                queue!(out, Clear(ClearType::All))?;
                self.previous.clear();
                self.size = (usize::from(cols), height);
            }
            let origin = cols.saturating_sub(width as u16) / 2;
            for y in 0..height {
                let index = usize::from(y);
                if self.previous.get(index) == lines.get(index) {
                    continue;
                }
                queue!(out, MoveTo(origin, y), Clear(ClearType::CurrentLine))?;
                if let Some((color, text)) = lines.get(usize::from(y)) {
                    if self.color {
                        queue!(out, SetForegroundColor(*color))?;
                        if y == 0 {
                            queue!(out, SetAttribute(Attribute::Bold))?;
                        }
                    }
                    queue!(out, Print(text.chars().take(width).collect::<String>()))?;
                    if self.color && y == 0 {
                        queue!(out, SetAttribute(Attribute::NormalIntensity))?;
                    }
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
                    KeyCode::Char('d') => self.diagnostics = !self.diagnostics,
                    KeyCode::Esc | KeyCode::Tab if self.diagnostics => self.diagnostics = false,
                    KeyCode::Char('q') | KeyCode::Esc => return Ok(true),
                    KeyCode::Char('c') if key.modifiers.contains(KeyModifiers::CONTROL) => {
                        return Ok(true);
                    }
                    _ if self.diagnostics => {}
                    KeyCode::Tab | KeyCode::Left | KeyCode::Right => self.activity = !self.activity,
                    KeyCode::Char('t') if self.activity => {
                        self.tree = !self.tree;
                        self.offset = 0;
                    }
                    KeyCode::Home => self.offset = 0,
                    KeyCode::PageUp => self.offset = self.offset.saturating_sub(page),
                    KeyCode::PageDown => self.offset += page,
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

// All cells use fixed labels, numbers or single-column terminal glyphs.
fn paired(width: usize, left: &str, right: &str) -> String {
    let gap = width.saturating_sub(4 + left.chars().count() + right.chars().count());
    format!("  {left}{}{right}", " ".repeat(gap.max(1)))
}

fn layout(
    report: &Report,
    sessions: &[Session],
    activity: Option<(usize, bool)>,
    failed: bool,
    width: usize,
    height: usize,
) -> Vec<Line> {
    let compact = width < 64 || height < 18;
    let title = match activity {
        Some((_, true)) => "Session tree",
        Some(_) => "Session history",
        None => "Account quota",
    };
    let heading = if compact {
        format!("  wtftokens   {title}")
    } else {
        paired(width, "wtftokens  /  Codex", title)
    };
    let mut lines = vec![(ACCENT, heading)];
    if !compact {
        lines.push((NORMAL, String::new()));
    }
    let mut footer = Vec::new();
    if failed {
        footer.push((Color::DarkYellow, "  Desktop notification failed".into()));
    }
    if report.read_errors > 0 {
        footer.push((
            Color::DarkYellow,
            "  Incomplete scan · d diagnostics".into(),
        ));
    }
    let keys = match activity {
        Some((_, true)) => "q quit   Tab quota   t recent   ↑↓ scroll",
        Some(_) => "q quit   Tab quota   t tree   ↑↓ scroll",
        None => "q quit   Tab activity   d diagnostics",
    };
    let mut hint = String::new();
    if let Some((offset, tree)) = activity {
        if offset == 0
            && !tree
            && height >= 12
            && let Some(s) = sessions.first()
            && let (Some(alert), Some(usage)) = (s.warning(), s.usage.as_ref())
        {
            let detail = match alert {
                Warning::Runaway => Some(format!(
                    "{} responses in {} · {} uncached input + output tokens",
                    usage.responses,
                    age(usage.span_seconds as u64),
                    usage.uncached_input + usage.output
                )),
                Warning::CacheDrop => {
                    Some("Cache reuse fell from ≥80% to ≤50% for 3+ responses".to_owned())
                }
                Warning::RepeatedFailures => None,
            };
            if let Some(detail) = detail
                && width >= 64
            {
                lines.push((tone(s), format!("  #{}   {detail}", s.label)));
            }
        }
        if offset == 0
            && !tree
            && height >= 12
            && width >= 58
            && let Some((work, label)) = sessions
                .iter()
                .filter(|s| s.high_usage)
                .filter_map(|s| Some((s.recent_work?, s.label)))
                .max()
        {
            lines.push((
                Color::DarkYellow,
                format!("  #{label}   {work} uncached input + output in 5m"),
            ));
        }
        let available = height.saturating_sub(lines.len() + footer.len() + 1);
        let shown = history(&mut lines, sessions, offset, tree, width, available);
        if !compact && shown > 0 {
            hint = format!("{}–{} of {}", offset + 1, offset + shown, sessions.len());
        }
    } else {
        quota(&mut lines, report, width, height);
        overview(&mut lines, sessions, width, compact);
        let room = height.saturating_sub(footer.len() + 1);
        if lines.len() > room
            && sessions.iter().any(|s| s.warning().is_some())
            && let Some(action) = lines.pop()
        {
            lines.insert(1, action);
        }
    }
    footer.push((ACCENT, paired(width, keys, &hint).trim_end().to_string()));
    let room = height.saturating_sub(footer.len()).max(3);
    lines.truncate(room);
    if !compact {
        lines.resize(room, (NORMAL, String::new()));
    }
    lines.extend(footer);
    lines.truncate(height);
    lines
}

fn history(
    lines: &mut Vec<Line>,
    sessions: &[Session],
    offset: usize,
    tree: bool,
    width: usize,
    available: usize,
) -> usize {
    let linked = sessions.iter().filter(|s| s.parent.is_some()).count();
    let nested = sessions
        .iter()
        .filter(|s| s.depth.is_some_and(|d| d >= 2))
        .count();
    lines.push((
        NORMAL,
        format!(
            "  {} threads   {linked} linked   {nested} nested",
            sessions.len()
        ),
    ));
    if sessions.is_empty() {
        lines.push((NORMAL, "  No session metadata".into()));
        return 0;
    }
    let ordered = if tree {
        tree_order(sessions)
    } else {
        sessions.iter().collect()
    };
    let table = width >= 78;
    // Reserve fixed numeric columns and give extra width to the tree.
    let label_width = width.saturating_sub(67);
    if table {
        lines.push((
            ACCENT,
            format!(
                "  {:<label_width$}{:<13}{:<16}{:>6}{:>6}{:>7}{:>7}{:>8}",
                "THREAD", "STATE", "ORIGIN", "TURNS", "CMDS", "FAILED", "LOOPS", "AGE"
            ),
        ));
    }
    let count = if table {
        available.saturating_sub(2)
    } else {
        available.saturating_sub(1) / 2
    };
    for s in ordered.iter().skip(offset).take(count) {
        let indent = if tree {
            "  ".repeat(s.depth.unwrap_or(0).min(4))
        } else {
            String::new()
        };
        let when = s
            .age_seconds
            .map(|age_s| age(age_s as u64))
            .unwrap_or_else(|| "—".into());
        if table {
            let label = format!("#{}", s.label);
            let padding = indent
                .len()
                .min(label_width.saturating_sub(label.len() + 1));
            let label = format!("{}{label}", &indent[..padding]);
            let origin = match (s.parent, s.depth) {
                (Some(parent), Some(d)) => format!("#{parent} · depth {d}"),
                _ if s.lineage == "conflicting parents" => "conflict".into(),
                _ => s.lineage.to_owned(),
            };
            let state = state_label(s);
            lines.push((
                tone(s),
                format!(
                    "  {label:<label_width$}{state:<13}{origin:<16}{:>6}{:>6}{:>7}{:>7}{:>8}",
                    s.turns, s.commands, s.failures, s.failure_loops, when
                ),
            ));
        } else {
            lines.push((tone(s), format!("  {indent}{}", summary(s))));
            lines.push((
                NORMAL,
                format!(
                    "    {} failed   {} loops   {when}",
                    s.failures, s.failure_loops
                ),
            ));
        }
    }
    count.min(sessions.len().saturating_sub(offset))
}

fn countdown(seconds: i64) -> String {
    match seconds {
        0..60 => "<1m".into(),
        60..3600 => format!("{}m", seconds / 60),
        3600..86400 => format!("{}h {}m", seconds / 3600, seconds % 3600 / 60),
        _ => format!("{}d {}h", seconds / 86400, seconds % 86400 / 3600),
    }
}

fn quota(lines: &mut Vec<Line>, report: &Report, width: usize, height: usize) {
    let compact = width < 64 || height < 18;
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
        let color = match state {
            "critical" | "limit reached" => Color::Red,
            "current" => ACCENT,
            _ => Color::DarkYellow,
        };
        let change = if row.span_seconds == 0 || row.stale() {
            "Change unknown".into()
        } else {
            format!(
                "+{:.1} pts in {}",
                row.rise_points,
                age(row.span_seconds as u64)
            )
        };
        let reset = reset_time(row.reading.reset);
        let ago = age(row.age_seconds as u64);
        if compact {
            lines.push((color, format!("  {label:<7} {left:>5.1}% left  {state}")));
            if height >= 10 {
                lines.push((NORMAL, format!("  {change}  ·  {ago} ago")));
                lines.push((NORMAL, format!("  Reset {reset}")));
            }
        } else {
            lines.push((
                color,
                paired(width, &format!("{label:<12}{left:>5.1}% left"), state),
            ));
            let n = width - 4;
            let filled = (left * n as f64 / 100.).round() as usize;
            lines.push((
                color,
                format!("  {}{}", "━".repeat(filled), "·".repeat(n - filled)),
            ));
            let observed = format!("{change}  ·  {ago} ago");
            let remaining = row
                .reading
                .reset
                .saturating_sub(row.reading.at)
                .saturating_sub(row.age_seconds);
            let relative = countdown(remaining);
            let mut timing = format!("Reset in {relative}  ·  {reset}");
            if observed.chars().count() + timing.chars().count() + 6 > width {
                timing = format!("Resets {reset}");
            }
            lines.push((NORMAL, paired(width, &observed, &timing)));
            lines.push((NORMAL, String::new()));
        }
    }
}

fn overview(lines: &mut Vec<Line>, sessions: &[Session], width: usize, compact: bool) {
    if sessions.is_empty() {
        lines.push((NORMAL, "  Session activity unknown".into()));
        return;
    }
    let active = sessions.iter().filter_map(|s| s.running_seconds);
    let count = active.clone().count();
    if !compact && lines.last().is_some_and(|(_, text)| !text.is_empty()) {
        lines.push((NORMAL, String::new()));
    }
    let last = sessions.iter().filter_map(|s| s.age_seconds).min();
    let (label, value) = if let Some(seconds) = active.max() {
        (
            if count > 1 {
                "Longest running"
            } else {
                "Running time"
            },
            age(seconds as u64),
        )
    } else if let Some(seconds) = last {
        ("Last activity", format!("{} ago", age(seconds as u64)))
    } else {
        lines.push((NORMAL, "  Session activity unknown".into()));
        return;
    };
    lines.push((
        ACCENT,
        paired(width, "Activity", &format!("{count} active")),
    ));
    lines.push((NORMAL, paired(width, label, &value)));
    if let Some(warning) = sessions.iter().filter_map(Session::warning).min() {
        let (tone, action) = match warning {
            Warning::RepeatedFailures => (Color::Red, "Repeated failures · Tab to inspect"),
            Warning::Runaway if width < 64 => (Color::Red, "High usage · Tab to review agent"),
            Warning::Runaway => (
                Color::Red,
                "Possible runaway · Tab to check progress, pause if stalled",
            ),
            Warning::CacheDrop if width < 64 => {
                (Color::DarkYellow, "Cache drop · check context changes")
            }
            Warning::CacheDrop => (
                Color::DarkYellow,
                "Cache drop · Tab to inspect, keep shared context stable",
            ),
        };
        lines.push((tone, format!("  {action}")));
    }
}

fn diagnostics(report: &Report, failed: bool, width: usize, height: usize) -> Vec<Line> {
    let mut lines = vec![(ACCENT, "  wtftokens   Diagnostics".into())];
    if height >= 12 {
        lines.push((NORMAL, String::new()));
    }
    for (name, value) in [
        ("Records skipped", report.skipped_records),
        ("  Over 1 MiB", report.oversized),
        (
            "  Could not parse",
            report.skipped_records.saturating_sub(report.oversized),
        ),
        ("Files without metadata", report.unidentified),
        ("Read errors", report.read_errors),
    ] {
        lines.push((NORMAL, paired(width, name, &value.to_string())));
    }
    if height >= 10 {
        lines.push((NORMAL, String::new()));
        lines.push((NORMAL, "  Skips since launch, not token usage.".into()));
        if width >= 64 {
            lines.push((
                NORMAL,
                "  Large records are skipped to limit memory use.".into(),
            ));
        }
    }
    if failed {
        lines.push((Color::DarkYellow, "  Desktop notification failed".into()));
    }
    lines.resize(height.saturating_sub(1), (NORMAL, String::new()));
    lines.push((ACCENT, "  d back   q quit".into()));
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

fn state_label(s: &Session) -> &'static str {
    match s.warning() {
        Some(Warning::RepeatedFailures) => "retry loop?",
        Some(Warning::Runaway) => "runaway?",
        Some(Warning::CacheDrop) => "cache drop",
        None if s.high_usage => "high usage",
        None if s.partial => "partial",
        None => s.state,
    }
}

fn tone(s: &Session) -> Color {
    if s.warning() == Some(Warning::CacheDrop) {
        Color::DarkYellow
    } else if s.warning().is_some() {
        Color::Red
    } else if s.high_usage || s.partial || s.depth.is_none() || s.depth.is_some_and(|d| d > 1) {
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
    let state = state_label(s);
    let children = match s.children {
        0 => String::new(),
        1 => " · 1 child".into(),
        count => format!(" · {count} children"),
    };
    format!("#{:<4} {state:<11} {link}{children}", s.label)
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
                oversized: 0,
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
            "  wtftokens   Account quota\n  Weekly    4.0% left  stale\n  5 hours    No reading\n  Session activity unknown\n  q quit   Tab activity   d diagnostics"
        );
        assert!(frame(130).contains("critical"));
        assert!(frame(500).contains("Reset passed"));
        assert!(!frame(500).contains("4.0%"));
    }
    #[test]
    fn wide_frame_aligns_resets_and_keeps_controls_at_the_bottom() {
        let mut meter = Meter::default();
        for minutes in [300, 10080] {
            meter.ingest(
                Reading {
                    minutes,
                    at: 10,
                    used: 76.,
                    reset: 9010,
                },
                10,
            );
        }
        let report = Report {
            windows: meter.status(10),
            skipped_records: 4,
            read_errors: 0,
            unidentified: 0,
            oversized: 0,
        };
        for width in [64, 79, 96] {
            let frame = layout(&report, &[], None, false, width, 24);
            assert_eq!(frame.len(), 24);
            assert!(frame[23].1.contains("Tab activity"));
            assert!(!frame.iter().any(|(_, line)| line.contains("skipped")));
            let details = diagnostics(&report, false, width, 24);
            assert!(
                details
                    .iter()
                    .any(|(_, line)| line.contains("Records skipped") && line.ends_with('4'))
            );
            assert!(frame.iter().all(|(_, line)| line.chars().count() <= width));
            assert!(frame[4].1.ends_with("UTC"));
            assert_eq!(frame[4].1, frame[8].1);
            if width >= 79 {
                assert!(frame[4].1.contains("Reset in 2h 30m"));
            }
        }
    }
}
