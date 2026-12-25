use crate::{Meter, decode};
use std::collections::HashMap;
use std::fs::{self, File, Metadata};
use std::io::{self, BufRead, BufReader, Read, Seek, SeekFrom};
use std::path::{Path, PathBuf};

const MAX_LINE: usize = 1024 * 1024;

#[derive(Default)]
pub struct Reader {
    cursors: HashMap<PathBuf, Cursor>,
    pub skipped: usize,
    pub inaccessible: usize,
}

struct Cursor {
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
    pub fn scan(&mut self, root: &Path, meter: &mut Meter, now: i64) -> io::Result<()> {
        self.scan_with_clock(root, meter, &|| now)
    }

    pub fn scan_with_clock(
        &mut self,
        root: &Path,
        meter: &mut Meter,
        clock: &dyn Fn() -> i64,
    ) -> io::Result<()> {
        self.inaccessible = 0;
        if !root.symlink_metadata()?.is_dir() {
            return Err(io::Error::other("expected a real session directory"));
        }
        for cursor in self.cursors.values_mut() {
            cursor.seen = false;
        }
        self.visit(root, 0, meter, clock)?;
        self.cursors.retain(|_, cursor| cursor.seen);
        Ok(())
    }

    fn visit(
        &mut self,
        dir: &Path,
        depth: usize,
        meter: &mut Meter,
        clock: &dyn Fn() -> i64,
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
                self.visit(&path, depth + 1, meter, clock)
            } else if meta.is_file() && path.extension().is_some_and(|ext| ext == "jsonl") {
                self.tail(&path, meta, meter, clock)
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
        let mut input = BufReader::new(file.take(meta.len() - cursor.offset));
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
            } else {
                line.extend_from_slice(&buf[..n]);
                if newline.is_some() {
                    cursor.offset += line.len() as u64;
                    if memchr::memmem::find(&line, b"token_count").is_some() {
                        match decode(&line) {
                            Ok(samples) => {
                                for sample in samples {
                                    meter.ingest(sample, now);
                                }
                            }
                            Err(_) => self.skipped += 1,
                        }
                    }
                    line.clear();
                }
            }
            input.consume(n);
        }
    }
}
