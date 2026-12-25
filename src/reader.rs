use crate::{
    Meter, decode,
    sessions::{Index, Session, Trace},
};
use std::collections::HashMap;
use std::fs::{self, File, Metadata};
use std::io::{self, BufRead, BufReader, Read, Seek, SeekFrom};
use std::path::{Path, PathBuf};

const MAX_LINE: usize = 1024 * 1024;

#[derive(Default)]
pub struct Reader {
    cursors: HashMap<PathBuf, Cursor>,
    index: Index,
    track: bool,
    pub skipped: usize,
    pub inaccessible: usize,
}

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

    pub fn sessions(&mut self, now: i64) -> Vec<Session> {
        self.index
            .reconstruct(self.cursors.values().map(|cursor| &cursor.trace), now)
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
            let (left, right): (Vec<_>, Vec<_>) =
                files.into_iter().enumerate().partition(|(i, _)| i % 2 == 0);
            let track = self.track;
            std::thread::scope(|scope| -> io::Result<()> {
                let worker = std::thread::Builder::new().spawn_scoped(scope, move || {
                    let mut reader = Reader {
                        track,
                        ..Reader::default()
                    };
                    let mut partial = Meter::default();
                    reader.consume(right.into_iter().map(|(_, f)| f), &mut partial, clock);
                    (reader, partial)
                })?;
                self.consume(left.into_iter().map(|(_, f)| f), meter, clock);
                let (reader, partial) = worker
                    .join()
                    .map_err(|_| io::Error::other("scan worker failed"))?;
                self.cursors.extend(reader.cursors);
                self.skipped += reader.skipped;
                self.inaccessible += reader.inaccessible;
                meter.merge(partial);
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
            return Ok(());
        }
        let file = File::open(path)?;
        if identity(&file.metadata()?) != id {
            return Err(io::Error::other("file changed during scan"));
        }
        // Freeze the byte budget before sampling time so concurrent appends
        // cannot starve other files or get rejected as future readings.
        let now = clock();
        let mut file = file;
        file.seek(SeekFrom::Start(cursor.offset))?;
        // Amortize reads over many records during the initial history scan.
        let remaining = meta.len() - cursor.offset;
        let mut input =
            BufReader::with_capacity(remaining.min(1024 * 1024) as usize, file.take(remaining));
        let marker = memchr::memmem::Finder::new(b"token_count");
        let event_marker = memchr::memmem::Finder::new(b"event_msg");
        let meta_marker = memchr::memmem::Finder::new(b"session_meta");
        let mut line = Vec::new();
        loop {
            let buf = input.fill_buf()?;
            if buf.is_empty() {
                if input.get_ref().limit() != 0 {
                    return Err(io::ErrorKind::UnexpectedEof.into());
                }
                cursor.observed = stamp;
                // Leave partial records uncommitted until their newline arrives.
                return Ok(());
            }
            let newline = memchr::memchr(b'\n', buf);
            let n = newline.map_or(buf.len(), |i| i + 1);
            if !cursor.discarding && line.len() + n > MAX_LINE {
                cursor.discarding = true;
                self.skipped += 1;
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
                if self.track
                    && (event_marker.find(record).is_some() || meta_marker.find(record).is_some())
                {
                    invalid = cursor.trace.record(record, now).is_err();
                }
                if marker.find(record).is_some() {
                    match decode(record) {
                        Ok(samples) => {
                            for sample in samples {
                                meter.ingest(sample, now);
                            }
                        }
                        Err(_) => invalid = true,
                    }
                }
                self.skipped += usize::from(invalid);
                line.clear();
            }
            input.consume(n);
        }
    }
}
