use crate::{
    Meter, decode,
    sessions::{Index, Session, Trace},
};
use std::collections::HashMap;
use std::fs::{self, File, Metadata};
use std::io::{self, BufRead, BufReader, Read, Seek, SeekFrom};
use std::path::{Path, PathBuf};

const PROBE_LIMIT: u64 = 16 * 1024 * 1024;
const LARGE_ROLLOUT: u64 = 256 * 1024 * 1024;
const MAX_LINE: usize = 1024 * 1024;

#[derive(Default)]
pub struct Reader {
    cursors: HashMap<PathBuf, Cursor>,
    index: Index,
    track: bool,
    pub skipped: usize,
    pub oversized: usize,
    pub inaccessible: usize,
}

#[derive(Default)]
struct Cursor {
    trace: Trace,
    seen: bool,
    observed: Option<(u64, std::time::SystemTime)>,
    identity: (u64, u64),
    offset: u64,
    discarding: bool,
}

#[cfg(unix)]
fn identity(m: &Metadata) -> (u64, u64) {
    use std::os::unix::fs::MetadataExt;
    (m.dev(), m.ino())
}

#[cfg(not(unix))]
fn identity(m: &Metadata) -> (u64, u64) {
    let created = m
        .created()
        .ok()
        .and_then(|t| t.duration_since(std::time::UNIX_EPOCH).ok());
    created.map_or((0, 0), |d| (d.as_secs(), u64::from(d.subsec_nanos())))
}

// Recheck the opened descriptor. A directory entry may have changed
// since discovery. On Unix never follow a swapped link or wait on a FIFO.
pub(crate) fn open_regular(path: &Path) -> io::Result<File> {
    let mut options = File::options();
    options.read(true);
    #[cfg(unix)]
    {
        use std::os::unix::fs::OpenOptionsExt;
        options.custom_flags(libc::O_NOFOLLOW | libc::O_NONBLOCK);
    }
    let file = options.open(path)?;
    if !file.metadata()?.is_file() {
        return Err(io::ErrorKind::InvalidInput.into());
    }
    Ok(file)
}

impl Reader {
    pub fn with_sessions() -> Self {
        Self {
            track: true,
            ..Self::default()
        }
    }

    pub fn unidentified_files(&self) -> usize {
        self.cursors
            .values()
            .filter(|c| !c.trace.identified())
            .count()
    }

    pub fn history(
        &mut self,
        now: i64,
        day: Option<time::Date>,
    ) -> crate::sessions::report::History {
        self.period(now, crate::sessions::report::Period::Day(day))
    }

    pub fn menu_history(
        &mut self,
        now: i64,
        range: std::ops::Range<i64>,
    ) -> crate::sessions::report::History {
        self.menu_replay(now, range, None)
    }

    pub fn menu_replay(
        &mut self,
        now: i64,
        range: std::ops::Range<i64>,
        start: Option<i64>,
    ) -> crate::sessions::report::History {
        let mut h = self.period(now, crate::sessions::report::Period::Local(range, start));
        self.index
            .link_targets(self.cursors.keys().map(|p| p.as_path()), &mut h);
        h
    }

    fn period(
        &mut self,
        now: i64,
        period: crate::sessions::report::Period,
    ) -> crate::sessions::report::History {
        let range = match &period {
            crate::sessions::report::Period::Local(r, _) => Some(r),
            _ => None,
        };
        let rows = self
            .index
            .reconstruct(range, self.cursors.values().map(|c| &c.trace), now);
        crate::sessions::report::build(
            rows,
            &self.index,
            self.cursors.values().map(|c| &c.trace),
            period,
            self.skipped,
            self.inaccessible,
            self.unidentified_files(),
        )
    }

    pub fn pattern(&self, now: i64) -> crate::sessions::pattern::Pattern {
        crate::sessions::pattern::Pattern::learn(self.cursors.values().map(|c| &c.trace), now)
    }

    pub fn snapshot_total(&self) -> u64 {
        self.cursors
            .values()
            .map(|c| c.trace.snapshot_total())
            .fold(0, u64::saturating_add)
    }
    pub fn quiet(&self, now: i64) -> bool {
        self.inaccessible == 0
            && self.cursors.values().any(|c| c.trace.identified())
            && self.cursors.values().all(|c| {
                c.observed.is_some_and(|(len, time)| {
                    time.elapsed().is_ok_and(|age| {
                        !c.trace.active_since(now.saturating_sub(90))
                            && (age.as_secs() > 90
                                || (c.trace.quiet(now)
                                    && c.trace.identified()
                                    && c.offset == len
                                    && !c.discarding))
                    })
                })
            })
    }

    pub fn sessions(&mut self, now: i64) -> Vec<Session> {
        self.index
            .reconstruct(None, self.cursors.values().map(|cursor| &cursor.trace), now)
    }

    pub fn scan(&mut self, root: &Path, meter: &mut Meter, now: i64) -> io::Result<()> {
        self.scan_with_clock(root, meter, &|| now)
    }

    pub fn scan_with_clock(
        &mut self,
        root: &Path,
        meter: &mut Meter,
        clock: &(dyn Fn() -> i64 + Sync),
    ) -> io::Result<()> {
        self.inaccessible = 0;
        if !root.symlink_metadata()?.is_dir() {
            return Err(io::Error::other("expected a real session directory"));
        }
        for cursor in self.cursors.values_mut() {
            cursor.seen = false;
        }
        let mut files = Vec::new();
        self.visit(root, 0, &mut files)?;
        // Parallelize only large first scans. Keep incremental polls single threaded.
        if self.cursors.is_empty()
            && files.len() > 1
            && files.iter().map(|(_, m)| u128::from(m.len())).sum::<u128>() >= 64 * 1024 * 1024
        {
            files.sort_unstable_by_key(|(_, meta)| meta.len());
            let track = self.track;
            // The biggest rollout can dominate the tree by bytes while small
            // files dominate the number of events. Process both concurrently.
            let mut main = Vec::new();
            if track && files.last().is_some_and(|(_, m)| m.len() >= LARGE_ROLLOUT) {
                main.extend(files.pop());
            }
            let mut groups = vec![Vec::new(); if track { 4 } else { 2 }];
            let group_count = groups.len();
            for (index, file) in files.into_iter().rev().enumerate() {
                groups[index % group_count].push(file);
            }
            if main.is_empty() {
                main = std::mem::take(&mut groups[0]);
            }
            std::thread::scope(|scope| -> io::Result<()> {
                let compare = meter.compare;
                let budget_from = meter.budget_from;
                let mut workers = Vec::new();
                for group in groups.into_iter().filter(|g| !g.is_empty()) {
                    workers.push(std::thread::Builder::new().spawn_scoped(scope, move || {
                        let mut reader = Reader {
                            track,
                            ..Reader::default()
                        };
                        let mut partial = Meter::default();
                        partial.compare = compare;
                        partial.budget_from = budget_from;
                        reader.consume(group, &mut partial, clock);
                        (reader, partial)
                    })?);
                }
                self.consume(main, meter, clock);
                for worker in workers {
                    let (reader, partial) = worker
                        .join()
                        .map_err(|_| io::Error::other("scan worker failed"))?;
                    self.cursors.extend(reader.cursors);
                    self.skipped += reader.skipped;
                    self.oversized += reader.oversized;
                    self.inaccessible += reader.inaccessible;
                    meter.merge(partial);
                }
                Ok(())
            })?;
        } else {
            self.consume(files, meter, clock);
        }
        self.cursors.retain(|_, cursor| cursor.seen);
        Ok(())
    }

    fn consume(
        &mut self,
        files: impl IntoIterator<Item = (PathBuf, Metadata)>,
        meter: &mut Meter,
        clock: &dyn Fn() -> i64,
    ) {
        for (path, meta) in files {
            self.inaccessible += usize::from(self.tail(&path, meta, meter, clock).is_err());
        }
    }

    fn visit(
        &mut self,
        dir: &Path,
        depth: usize,
        files: &mut Vec<(PathBuf, Metadata)>,
    ) -> io::Result<()> {
        for entry in fs::read_dir(dir)? {
            let Ok(entry) = entry else {
                self.inaccessible += 1;
                continue;
            };
            let path = entry.path();
            let Ok(meta) = path.symlink_metadata() else {
                self.inaccessible += 1;
                continue;
            };
            let result = if meta.is_dir() && depth < 3 {
                self.visit(&path, depth + 1, files)
            } else if meta.is_file() && path.extension().is_some_and(|ext| ext == "jsonl") {
                files.push((path, meta));
                Ok(())
            } else {
                continue;
            };
            self.inaccessible += usize::from(result.is_err());
        }
        Ok(())
    }

    fn tail(
        &mut self,
        path: &Path,
        meta: Metadata,
        meter: &mut Meter,
        clock: &dyn Fn() -> i64,
    ) -> io::Result<()> {
        let id = identity(&meta);
        let fresh = || Cursor {
            trace: Trace::default(),
            seen: true,
            observed: None,
            identity: id,
            offset: 0,
            discarding: false,
        };
        let cursor = self.cursors.entry(path.to_owned()).or_insert_with(fresh);
        cursor.seen = true;
        let stamp = meta.modified().ok().map(|time| (meta.len(), time));
        if cursor.identity != id
            || cursor.offset > meta.len()
            || cursor.observed.is_some_and(|(len, time)| {
                len > meta.len() || (len == meta.len() && stamp.is_some_and(|(_, t)| t != time))
            })
        {
            *cursor = fresh();
        }
        if cursor.offset == meta.len() || (stamp.is_some() && cursor.observed == stamp) {
            cursor.observed = stamp;
            return Ok(());
        }
        let file = open_regular(path)?;
        if identity(&file.metadata()?) != id {
            return Err(io::Error::other("file changed during scan"));
        }
        // Freeze the byte budget before sampling time so concurrent appends
        // cannot starve other files or get rejected as future readings.
        let now = clock();
        let remaining = meta.len() - cursor.offset;
        let mut scan = Scan {
            meter,
            track: self.track,
            now,
            skipped: &mut self.skipped,
            oversized: &mut self.oversized,
        };
        if cursor.offset == 0 && self.track && remaining >= LARGE_ROLLOUT {
            scan.large_file(path, file, remaining, cursor)?;
        } else {
            scan.read(file, meta.len(), cursor)?;
        }
        cursor.observed = stamp;
        Ok(())
    }
}

struct Scan<'a> {
    meter: &'a mut Meter,
    skipped: &'a mut usize,
    oversized: &'a mut usize,
    track: bool,
    now: i64,
}

impl Scan<'_> {
    // Seed every range with the same first metadata record. Fall back to the
    // serial path for unusual ordering or if a probe finds no nearby newline.
    fn large_file(
        &mut self,
        path: &Path,
        mut file: File,
        len: u64,
        cursor: &mut Cursor,
    ) -> io::Result<()> {
        let mut line = Vec::new();
        let mut probe = BufReader::with_capacity(256 * 1024, &mut file);
        let mut seed = Trace::default();
        probe
            .by_ref()
            .take(MAX_LINE as u64)
            .read_until(b'\n', &mut line)?;
        if !line.ends_with(b"\n") || seed.record(&line, self.now).is_err() || !seed.identified() {
            return self.read(file, len, cursor);
        }
        let middle = len / 2;
        probe.seek(SeekFrom::Start(middle))?;
        let skipped = probe.by_ref().take(PROBE_LIMIT).skip_until(b'\n')? as u64;
        let split = middle + skipped;
        if skipped == 0 || skipped == PROBE_LIMIT || split >= len {
            return self.read(file, len, cursor);
        }
        let second = open_regular(path)?;
        if identity(&second.metadata()?) != cursor.identity {
            return Err(io::Error::other("file changed during scan"));
        }
        let now = self.now;
        let compare = self.meter.compare;
        let budget_from = self.meter.budget_from;
        let read_part = |input, start, end| -> io::Result<_> {
            let mut part = Cursor {
                offset: start,
                trace: seed.seed(),
                ..Cursor::default()
            };
            let mut meter = Meter::default();
            meter.compare = compare;
            meter.budget_from = budget_from;
            let mut skipped = 0;
            let mut oversized = 0;
            Scan {
                meter: &mut meter,
                skipped: &mut skipped,
                oversized: &mut oversized,
                track: true,
                now,
            }
            .read(input, end, &mut part)?;
            Ok((part, meter, skipped, oversized))
        };
        let (first, last) = std::thread::scope(|scope| -> io::Result<_> {
            let worker = std::thread::Builder::new()
                .spawn_scoped(scope, || read_part(second, split, len))?;
            let first = read_part(file, 0, split)?;
            let last = worker
                .join()
                .map_err(|_| io::Error::other("scan worker failed"))??;
            Ok((first, last))
        })?;
        if first.0.offset != split || first.0.discarding {
            return Err(io::Error::other("record boundary changed"));
        }
        // Commit only after both reads succeed. Preserve the suffix cursor
        // so an incomplete final line resumes on the next poll.
        for (part, meter, skipped, oversized) in [first, last] {
            seed.merge(&part.trace);
            cursor.offset = part.offset;
            cursor.discarding = part.discarding;
            self.meter.merge(meter);
            *self.skipped += skipped;
            *self.oversized += oversized;
        }
        cursor.trace = seed;
        Ok(())
    }

    fn read(&mut self, mut file: File, end: u64, cursor: &mut Cursor) -> io::Result<()> {
        file.seek(SeekFrom::Start(cursor.offset))?;
        let remaining = end - cursor.offset;
        let mut input =
            BufReader::with_capacity(remaining.min(1024 * 1024) as usize, file.take(remaining));
        let marker = memchr::memmem::Finder::new(b"token_count");
        let event_marker = memchr::memmem::Finder::new(b"event_msg");
        let usage_marker = memchr::memmem::Finder::new(b"token_usage_record");
        let meta_marker = memchr::memmem::Finder::new(b"session_meta");
        let mut line = Vec::new();
        loop {
            let buf = input.fill_buf()?;
            if buf.is_empty() {
                if input.get_ref().limit() != 0 {
                    return Err(io::ErrorKind::UnexpectedEof.into());
                }

                // Leave partial records uncommitted until their newline arrives.
                return Ok(());
            }
            let newline = memchr::memchr(b'\n', buf);
            let n = newline.map_or(buf.len(), |i| i + 1);
            if !cursor.discarding && line.len() + n > MAX_LINE {
                cursor.discarding = true;
                *self.skipped += 1;
                *self.oversized += 1;
                cursor.offset += line.len() as u64;
                line.clear();
            }
            if cursor.discarding {
                cursor.offset += n as u64;
                cursor.discarding = newline.is_none();
            } else if newline.is_none() {
                line.extend_from_slice(&buf[..n]);
            } else {
                let record = if line.is_empty() {
                    &buf[..n]
                } else {
                    line.extend_from_slice(&buf[..n]);
                    line.as_slice()
                };
                cursor.offset += record.len() as u64;
                let mut invalid = false;
                let kind = compact_type(record);
                if self.track
                    && match kind {
                        Some(b"event_msg" | b"session_meta" | b"token_usage_record") => true,
                        Some(_) => false,
                        None => {
                            event_marker.find(record).is_some()
                                || meta_marker.find(record).is_some()
                                || usage_marker.find(record).is_some()
                        }
                    }
                {
                    invalid = cursor.trace.record(record, self.now).is_err();
                }
                if matches!(kind, None | Some(b"event_msg")) && marker.find(record).is_some() {
                    match decode(record) {
                        Ok(samples) => {
                            for sample in samples {
                                self.meter.ingest(sample, self.now);
                            }
                        }
                        Err(_) => invalid = true,
                    }
                }
                *self.skipped += usize::from(invalid);
                line.clear();
            }
            input.consume(n);
        }
    }
}

// Recognize only the compact top-level prefix Codex writes. Unknown layouts
// use the full marker search. Never classify an event by its message body.
fn compact_type(record: &[u8]) -> Option<&[u8]> {
    let rest = record.strip_prefix(br#"{"timestamp":""#)?;
    let end = memchr::memchr2(b'"', b'\\', rest)?;
    let mut rest = rest[end..].strip_prefix(b"\"")?;
    if let Some(number) = rest.strip_prefix(br#","ordinal":"#) {
        let digits = number.iter().take_while(|v| v.is_ascii_digit()).count();
        if digits == 0 {
            return None;
        }
        rest = &number[digits..];
    }
    let kind = rest.strip_prefix(br#","type":""#)?;
    let end = memchr::memchr2(b'"', b'\\', kind)?;
    kind[end..].strip_prefix(br#"","payload":{"#)?;
    Some(&kind[..end])
}

impl Reader {
    /// Only called for a menu request with title display enabled. No prompt fallback.
    pub fn add_titles(&self, history: &mut crate::sessions::report::History, path: &Path) {
        let mut rows: HashMap<_, _> = history.sessions.iter_mut().map(|s| (s.label, s)).collect();
        self.visit_index(path, |label, _, title| {
            if let Some(row) = rows.get_mut(&label) {
                row.title = clean_title(title);
            }
        });
    }

    pub fn alert_target(
        &self,
        root: &Path,
        target: usize,
        titles: bool,
    ) -> (Option<String>, Option<String>) {
        let mut id = self.cursors.keys().find_map(|path| {
            let stem = path.file_stem()?.to_str()?;
            let candidate = stem.get(stem.len().checked_sub(36)?..)?;
            self.index
                .matches_uuid(target, candidate)
                .then(|| candidate.to_owned())
        });
        let mut title = None;
        if titles && let Some(home) = root.parent() {
            self.visit_index(&home.join("session_index.jsonl"), |label, value, name| {
                if label == target {
                    title = clean_title(name);
                    if self.index.matches_uuid(target, value) {
                        id = Some(value.to_owned());
                    }
                }
            });
        }
        (id, title)
    }

    fn visit_index(&self, path: &Path, mut visit: impl FnMut(usize, &str, &str)) {
        const LIMIT: u64 = 8 * 1024 * 1024;
        let Ok(meta) = path.symlink_metadata() else {
            return;
        };
        if !meta.is_file() || meta.len() > LIMIT {
            return;
        }
        let Ok(file) = open_regular(path) else { return };
        let mut data = Vec::new();
        if file.take(LIMIT + 1).read_to_end(&mut data).is_err() || data.len() as u64 > LIMIT {
            return;
        }
        for line in data.split_inclusive(|c| *c == b'\n') {
            if !line.ends_with(b"\n") || line.len() > 16384 {
                continue;
            }
            let Ok(record) = serde_json::from_slice::<serde_json::Value>(line) else {
                continue;
            };
            let Some(label) = self.index.label_for(&record["id"]) else {
                continue;
            };
            if let (Some(id), Some(title)) = (record["id"].as_str(), record["thread_name"].as_str())
            {
                visit(label, id, title);
            }
        }
    }
}

pub(crate) fn clean_title(title: &str) -> Option<String> {
    let clean = title.chars().filter(|c|!c.is_control() && !matches!(c,'\u{202a}'..='\u{202e}'|'\u{2066}'..='\u{2069}'|'\u{200e}'|'\u{200f}')).take(120).collect::<String>();
    let clean = clean.split_whitespace().collect::<Vec<_>>().join(" ");
    (!clean.is_empty()).then_some(clean)
}

#[cfg(all(test, unix))]
mod file_tests {
    use super::*;
    use std::os::unix::fs::symlink;

    #[test]
    fn open_rejects_symlinks_and_non_files() -> io::Result<()> {
        let dir = std::env::temp_dir().join(format!("wtftokens-files-{}", std::process::id()));
        fs::create_dir(&dir)?;
        let file = dir.join("record");
        fs::write(&file, b"{}")?;
        let link = dir.join("link");
        symlink(&file, &link)?;
        assert!(open_regular(&link).is_err());
        assert!(open_regular(&dir).is_err());
        assert_eq!(open_regular(&file)?.metadata()?.len(), 2);
        fs::remove_dir_all(dir)
    }
}
