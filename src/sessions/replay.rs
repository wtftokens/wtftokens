use super::*;
use std::io::{BufRead, BufReader, Read};

// Replay lifecycle transitions in append order. Only aggregate counts leave
// the process. This optional check needs a trusted local session tree.
#[test]
#[ignore = "set WTFTOKENS_REPLAY_DIR to an authorized Codex session directory"]
fn local_usage_history() -> std::io::Result<()> {
    let root = std::path::PathBuf::from(
        std::env::var_os("WTFTOKENS_REPLAY_DIR").expect("missing replay directory"),
    );
    assert!(root.symlink_metadata()?.is_dir());
    let mut dirs = vec![(root, 0)];
    let mut files = 0;
    let mut coverage = 0;
    let mut records = 0;
    let mut eligible = 0;
    let mut spikes = 0;
    let mut runaway = 0;
    let mut drops = 0;
    while let Some((dir, depth)) = dirs.pop() {
        for entry in std::fs::read_dir(dir)? {
            let item = entry?;
            let kind = item.file_type()?;
            if kind.is_dir() && depth < 3 {
                dirs.push((item.path(), depth + 1));
                continue;
            }
            if !kind.is_file() || item.path().extension().is_none_or(|e| e != "jsonl") {
                continue;
            }
            files += 1;
            let mut trace = Trace::default();
            let mut index = Index::default();
            let mut input = BufReader::new(std::fs::File::open(item.path())?);
            let mut line = Vec::new();
            let before = eligible;
            loop {
                line.clear();
                if input
                    .by_ref()
                    .take(1_048_577)
                    .read_until(b'\n', &mut line)?
                    == 0
                {
                    break;
                }
                if !line.ends_with(b"\n") {
                    input.skip_until(b'\n')?;
                    continue;
                }
                if line.len() > 1_048_576 {
                    continue;
                }
                if ![
                    b"session_meta".as_slice(),
                    b"task_started",
                    b"task_complete",
                    b"turn_aborted",
                    b"token_usage_record",
                ]
                .iter()
                .any(|marker| memchr::memmem::find(&line, marker).is_some())
                {
                    continue;
                }
                let Ok(event) = serde_json::from_slice::<Event>(&line) else {
                    continue;
                };
                let Some(at) = millis(&event.timestamp) else {
                    continue;
                };
                trace.record(&line, at / 1000)?;
                if event.r#type != "token_usage_record" {
                    continue;
                }
                records += 1;
                let rows = index.reconstruct(None, std::iter::once(&trace), at / 1000);
                if let Some(e) = rows.first().and_then(|r| r.usage.as_ref()) {
                    eligible += 1;
                    spikes += usize::from(
                        e.responses >= 12
                            && e.span_seconds >= 120
                            && e.uncached_input + e.output >= 100_000,
                    );
                    runaway += usize::from(e.possible_runaway);
                    drops += usize::from(e.cache_drop);
                }
            }
            coverage += usize::from(eligible > before);
        }
    }
    println!(
        "files={files} covered={coverage} records={records} eligible={eligible} volume_only={spikes} runaway={runaway} cache_drop={drops}"
    );
    assert!(eligible > 0);
    Ok(())
}
