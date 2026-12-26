// Private pipe to the W menu. A heartbeat also detects a closed parent pipe.
use crate::{alerts::Bursts, claude_dir, unix_time};
use std::{
    io::{self, Write},
    path::Path,
    time::{Duration, Instant},
};
use wtftokens::{
    Meter,
    reader::Reader,
    sessions::{Session, claude::Watcher},
};

fn peak(rows: &[Session], sent: &mut Bursts, limit: u64, sustained: bool) -> Option<u64> {
    let mut hot = Vec::new();
    let mut max = 0;
    for row in rows {
        if let Some(work) = row.recent_work
            && work >= limit
            && (!sustained || row.sustained_work >= limit.div_ceil(2))
        {
            hot.push(row.label);
            max = max.max(work);
        }
    }
    sent.check(&hot, Instant::now()).then_some(max)
}

pub fn run(
    root: &Path,
    limits: bool,
    include_claude: bool,
    sustained: bool,
    tokens: Option<u64>,
) -> io::Result<()> {
    let mut reader = if tokens.is_some() {
        Reader::with_sessions()
    } else {
        Reader::default()
    };
    let mut meter = Meter::default();
    let mut claude = Watcher::default();
    let mut codex_sent = Bursts::default();
    let mut claude_sent = Bursts::default();
    let mut out = io::stdout().lock();
    loop {
        let mut codex_peak = None;
        let mut claude_peak = None;
        if (limits || tokens.is_some())
            && reader.scan_with_clock(root, &mut meter, &unix_time).is_ok()
            && let Some(limit) = tokens
        {
            codex_peak = peak(
                &reader.sessions(unix_time()),
                &mut codex_sent,
                limit,
                sustained,
            );
        }
        if include_claude
            && let Some(limit) = tokens
            && let Some(dir) = claude_dir()
            && let Ok(rows) = claude.sessions(&dir, unix_time(), limit)
        {
            claude_peak = peak(&rows, &mut claude_sent, limit, sustained);
        }
        let windows = if limits {
            meter.status(unix_time())
        } else {
            vec![]
        };
        let frame = serde_json::json!({"windows":windows,"codex":codex_peak,"claude":claude_peak});
        writeln!(out, "{frame}")?;
        out.flush()?;
        std::thread::sleep(Duration::from_secs(5));
    }
}
