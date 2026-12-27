//! Claude Code project transcripts. A streamed message can produce many
//! assistant records. Its last usage replaces previous readings.
use super::{
    Identity, Index, KEYS, Key, Sample, Session, Trace, key, millis, project_name, report,
};
use serde::Deserialize;
use serde_json::Value;
use std::{
    collections::HashMap,
    fs,
    hash::BuildHasher,
    io::{self, BufRead, BufReader, Read},
    path::{Path, PathBuf},
    time::SystemTime,
};

#[derive(Default, Deserialize)]
#[serde(default, rename_all = "camelCase")]
struct Event {
    #[serde(rename = "type")]
    kind: String,
    session_id: Value,
    agent_id: Value,
    is_sidechain: bool,
    timestamp: Value,
    cwd: Option<String>,
    custom_title: Option<String>,
    ai_title: Option<String>,
    message: Option<Message>,
}
#[derive(Deserialize)]
struct Message {
    id: Value,
    usage: Option<Counts>,
}
#[derive(Deserialize)]
struct Counts {
    input_tokens: u32,
    output_tokens: u32,
    #[serde(default)]
    cache_creation_input_tokens: u32,
    #[serde(default)]
    cache_read_input_tokens: u32,
}
impl Counts {
    fn sample(self, at: i64) -> Option<Sample> {
        let cached = self.cache_read_input_tokens;
        let input = self
            .input_tokens
            .checked_add(self.cache_creation_input_tokens)?
            .checked_add(cached)?;
        Some(Sample {
            at,
            turn: 0,
            model: 0,
            input,
            cached,
            output: self.output_tokens,
        })
    }
}

#[derive(Default)]
struct FileData {
    messages: HashMap<Key, (Key, Key, Sample)>,
    titles: HashMap<Key, (bool, String)>,
    projects: HashMap<Key, String>,
    skipped: usize,
}

impl FileData {
    fn ingest(&mut self, path: &Path, line: &[u8], titles: bool, now: i64) -> Option<()> {
        if memchr::memmem::find(line, b"input_tokens").is_none()
            && !(titles && memchr::memmem::find(line, b"-title").is_some())
        {
            return Some(());
        }
        let e: Event = serde_json::from_slice(line).ok()?;
        if e.kind != "assistant" && e.kind != "custom-title" && e.kind != "ai-title" {
            return Some(());
        }
        let root = key(&e.session_id)?;
        if e.kind != "assistant" {
            if titles
                && let Some(title) = e
                    .custom_title
                    .or(e.ai_title)
                    .and_then(|v| crate::reader::clean_title(&v))
            {
                let custom = e.kind == "custom-title";
                if custom || !self.titles.get(&root).is_some_and(|x| x.0) {
                    self.titles.insert(root, (custom, title));
                }
            }
            return Some(());
        }
        let msg = e.message?;
        let id = key(&msg.id)?;
        let at = millis(&e.timestamp)?;
        let s = msg.usage?.sample(at)?;
        if at / 1000 > now || (s.input == 0 && s.output == 0) {
            return Some(());
        }
        let helper = path.parent()?.file_name().is_some_and(|n| n == "subagents")
            || e.is_sidechain
            || key(&e.agent_id).is_some();
        let owner = if helper {
            KEYS.hash_one((
                root,
                key(&e.agent_id).unwrap_or_else(|| KEYS.hash_one(path)),
            ))
        } else {
            root
        };
        if let Some(name) = e.cwd.as_deref().and_then(project_name) {
            self.projects.entry(root).or_insert(name);
        }
        if self.messages.len() >= 65536 && !self.messages.contains_key(&id) {
            return None;
        }
        if self.messages.get(&id).is_none_or(|v| v.2.at <= at) {
            self.messages.insert(id, (root, owner, s));
        }
        Some(())
    }
}

fn parse(path: &Path, now: i64, titles: bool) -> io::Result<FileData> {
    const LIMIT: u64 = 1024 * 1024;
    let f = crate::reader::open_regular(path)?;
    let size = f.metadata()?.len();
    let mut input = BufReader::with_capacity(128 * 1024, f.take(size));
    let mut data = FileData::default();
    let mut line = Vec::new();
    loop {
        line.clear();
        let n = input
            .by_ref()
            .take(LIMIT + 1)
            .read_until(b'\n', &mut line)?;
        if n == 0 {
            break;
        }
        if n as u64 > LIMIT {
            if !line.ends_with(b"\n") {
                input.skip_until(b'\n')?;
            }
            data.skipped += 1;
        } else if line.ends_with(b"\n") && data.ingest(path, &line, titles, now).is_none() {
            data.skipped += 1;
        }
    }
    Ok(data)
}

type Files = Vec<(PathBuf, SystemTime, u64)>;
fn discover(dir: &Path, depth: u8, files: &mut Files, errors: &mut usize) -> io::Result<()> {
    if !dir.symlink_metadata()?.is_dir() {
        return Err(io::ErrorKind::InvalidInput.into());
    }
    for item in fs::read_dir(dir)? {
        let Ok(e) = item else {
            *errors += 1;
            continue;
        };
        let path = e.path();
        let Ok(meta) = path.symlink_metadata() else {
            *errors += 1;
            continue;
        };
        if meta.is_dir() && (depth < 2 || (depth == 2 && e.file_name() == "subagents")) {
            if discover(&path, depth + 1, files, errors).is_err() {
                *errors += 1;
            }
        } else if meta.is_file() && path.extension().is_some_and(|x| x == "jsonl") {
            files.push((path, meta.modified()?, meta.len()));
        }
    }
    Ok(())
}

#[derive(Default)]
struct Summary {
    traces: HashMap<Key, Trace>,
    titles: HashMap<Key, String>,
    skipped: usize,
    errors: usize,
}
impl Summary {
    fn add(&mut self, file: &FileData) {
        self.skipped += file.skipped;
        for (&root, (_, name)) in &file.titles {
            self.titles.insert(root, name.clone());
        }
        for (&id, &(root, owner, s)) in &file.messages {
            let base = self.traces.entry(root).or_default();
            let meta = base.identity.get_or_insert(Identity {
                id: root,
                parent: None,
                created: s.at,
            });
            meta.created = meta.created.min(s.at);
            if base.project.is_none() {
                base.project = file.projects.get(&root).cloned();
            }
            let trace = self.traces.entry(owner).or_default();
            let meta = trace.identity.get_or_insert(Identity {
                id: owner,
                parent: (owner != root).then_some(root),
                created: s.at,
            });
            meta.created = meta.created.min(s.at);
            trace.responses.insert(id, s);
            trace.last = trace.last.max(Some(s.at));
        }
    }
}

fn load(dir: &Path, now: i64, titles: bool, training: bool) -> io::Result<(Summary, Files)> {
    let mut data = Summary::default();
    let mut files = Vec::new();
    discover(dir, 0, &mut files, &mut data.errors)?;
    if training {
        files.retain(|(_, mtime, _)| mtime.elapsed().is_ok_and(|age| age.as_secs() <= 31 * 86400));
    }
    files.sort_by_key(|f| std::cmp::Reverse(f.2));
    std::thread::scope(|scope| {
        let (tx, rx) = std::sync::mpsc::sync_channel(4);
        let limit = files.len().min(4);
        for offset in 0..limit {
            let tx = tx.clone();
            let list = &files;
            scope.spawn(move || {
                for (path, _, _) in list.iter().skip(offset).step_by(limit) {
                    if tx.send(parse(path, now, titles)).is_err() {
                        break;
                    }
                }
            });
        }
        drop(tx);
        for f in rx {
            match f {
                Ok(f) => data.add(&f),
                Err(_) => data.errors += 1,
            }
        }
    });
    Ok((data, files))
}

pub fn pattern(dir: &Path, now: i64) -> io::Result<super::pattern::Pattern> {
    let (data, _) = load(dir, now, false, true)?;
    Ok(super::pattern::Pattern::learn(data.traces.values(), now))
}

pub fn history(
    dir: &Path,
    now: i64,
    day: Option<time::Date>,
    range: Option<std::ops::Range<i64>>,
    titles: bool,
) -> io::Result<report::History> {
    history_replay(dir, now, day, range, titles, None)
}

pub fn history_replay(
    dir: &Path,
    now: i64,
    day: Option<time::Date>,
    range: Option<std::ops::Range<i64>>,
    titles: bool,
    start: Option<i64>,
) -> io::Result<report::History> {
    let (data, files) = load(dir, now, titles, false)?;
    let mut index = Index::default();
    let rows = index.reconstruct(None, data.traces.values(), now);
    let local = range.is_some();
    let period = range.map_or(report::Period::Day(day), |r| {
        report::Period::Local(r, start)
    });
    let mut h = report::build(
        rows,
        &index,
        data.traces.values(),
        period,
        data.skipped,
        data.errors,
        0,
    );
    if local {
        index.link_targets(files.iter().map(|f| f.0.as_path()), &mut h);
    }
    let mut labels: HashMap<_, _> = data
        .titles
        .into_iter()
        .filter_map(|(id, title)| Some((*index.labels.get(&id)?, title)))
        .collect();
    for row in &mut h.sessions {
        row.title = labels.remove(&row.label);
    }
    Ok(h)
}

// Only recent files can contribute to a live burst. Reuse their parsed
// counters until the file changes. Do not scan old transcripts on every poll.
#[derive(Default)]
pub struct Watcher {
    quiet: bool,
    cache: HashMap<PathBuf, (SystemTime, u64, FileData)>,
    index: Index,
}
impl Watcher {
    pub fn quiet(&self) -> bool {
        self.quiet
    }
    // Resolve a helper through its parent transcript, even if the parent hasn't
    // changed recently enough to be in the live cache.
    pub fn alert_target(
        &self,
        label: usize,
        titles: bool,
        now: i64,
    ) -> (Option<String>, Option<String>) {
        for path in self.cache.keys() {
            let Some(parent) = path.parent() else {
                continue;
            };
            let root = if parent.file_name().is_some_and(|s| s == "subagents") {
                let Some(dir) = parent.parent() else { continue };
                dir.with_extension("jsonl")
            } else {
                path.clone()
            };
            let Some(id) = root.file_stem().and_then(|s| s.to_str()) else {
                continue;
            };
            if !self.index.matches_uuid(label, id) {
                continue;
            }
            let title = if titles && root.symlink_metadata().is_ok_and(|m| m.is_file()) {
                parse(&root, now, true)
                    .ok()
                    .and_then(|mut f| f.titles.remove(&KEYS.hash_one(id)).map(|(_, name)| name))
            } else {
                None
            };
            return (Some(id.to_owned()), title);
        }
        (None, None)
    }

    pub fn sessions(&mut self, dir: &Path, now: i64, threshold: u64) -> io::Result<Vec<Session>> {
        let mut files = Vec::new();
        let mut data = Summary::default();
        discover(dir, 0, &mut files, &mut data.errors)?;
        let found = !files.is_empty();
        let mut old = std::mem::take(&mut self.cache);
        for (path, mtime, len) in files {
            if mtime.elapsed().is_ok_and(|age| age.as_secs() > 301) {
                continue;
            }
            let file = match old.remove(&path) {
                Some((t, n, f)) if t == mtime && n == len => f,
                _ => match parse(&path, now, false) {
                    Ok(f) => f,
                    Err(_) => {
                        data.errors += 1;
                        continue;
                    }
                },
            };
            data.add(&file);
            self.cache.insert(path, (mtime, len, file));
        }
        self.quiet = found
            && data.errors == 0
            && data.skipped == 0
            && data.traces.values().all(|t| t.quiet(now));
        let mut rows = self.index.reconstruct(None, data.traces.values(), now);
        for row in &mut rows {
            row.high_usage = row.recent_work.is_some_and(|n| n >= threshold);
        }
        Ok(rows)
    }
}
