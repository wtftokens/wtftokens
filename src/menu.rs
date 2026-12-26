//! Private one-shot pipe to the native menu. No provider identifiers.
use serde::Serialize;
use std::{collections::HashMap, io};
use wtftokens::{Status, sessions::report::History};

#[derive(Serialize, Default)]
struct Chat {
    project: Option<String>,
    title: Option<String>,
    started: i64,
    work: u64,
    reused: u64,
    helpers: u64,
    active: bool,
    retries: usize,
    peak: u64,
    peak_at: i64,
    helper_peak: bool,
}

pub fn send(
    h: History,
    windows: Vec<Status>,
    forecast: Option<wtftokens::Forecast>,
) -> io::Result<()> {
    let index: HashMap<_, _> = h.sessions.iter().map(|t| (t.label, t)).collect();
    let mut chats = HashMap::new();
    let mut alerts = Vec::new();
    for t in &h.sessions {
        let mut root = t;
        for _ in 0..t.depth.unwrap_or(0) {
            let Some(parent) = root.parent.and_then(|p| index.get(&p)) else {
                break;
            };
            root = parent;
        }
        if let Some(issue) = t.issue {
            alerts.push(serde_json::json!({"issue":issue,"title":root.title,"project":root.project,"started":root.started,"helper":root.label!=t.label}));
        }
        let chat = chats.entry(root.label).or_insert_with(|| Chat {
            project: root.project.clone(),
            title: root.title.clone(),
            started: root.started,
            ..Default::default()
        });
        chat.active |= t.active;
        chat.retries += t.retries;
        if t.peak > (chat.peak, chat.peak_at) {
            (chat.peak, chat.peak_at) = t.peak;
            chat.helper_peak = t.label != root.label;
        }
        if let Some(tokens) = t.tokens {
            let work = tokens.total - tokens.cached_input;
            chat.work += work;
            chat.reused += tokens.cached_input;
            if root.label != t.label {
                chat.helpers += work;
            }
        }
    }
    let mut chats: Vec<_> = chats
        .into_values()
        .filter(|c| c.work + c.reused > 0 || c.retries > 0)
        .collect();
    chats.sort_by_key(|c| std::cmp::Reverse((c.work, c.started)));
    let partial = h.skipped_records + h.read_errors + h.unidentified_files + h.conflicts > 0
        || h.sessions
            .iter()
            .any(|s| s.partial || s.snapshot_total.is_some());
    serde_json::to_writer(
        io::stdout().lock(),
        &serde_json::json!({
            "forecast":forecast,"windows":windows,"chats":chats,"alerts":alerts,"partial":partial,
            "active":h.sessions.iter().filter(|t|t.active).count()
        }),
    )?;
    Ok(())
}
