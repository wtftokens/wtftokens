use std::fs::{self, OpenOptions};
use std::io::Write;
use wtftokens::{Meter, Reading, decode, reader::Reader};

const SAMPLE: &str = include_str!("fixtures/example.jsonl");

fn weekly(at: i64, used: f64) -> Reading {
    Reading {
        at,
        used,
        minutes: 10080,
        reset: 5000,
    }
}

#[test]
fn slot_changes_and_duplicate_events() {
    let mut meter = Meter::default();
    let expected = [
        None,
        Some("rapid usage"),
        Some("rapid usage"),
        Some("low allowance"),
        Some("critical"),
        Some("limit reached"),
        None,
    ];
    for (line, warning) in SAMPLE.lines().zip(expected) {
        let records = decode(line.as_bytes()).unwrap();
        let now = records[0].at;
        for record in records {
            meter.ingest(record, now);
        }
        let rows = meter.status(now);
        assert_eq!(rows.len(), 2);
        assert_eq!(rows[1].warning, warning);
    }
}

#[test]
fn old_out_of_order_and_expired_samples() {
    let mut meter = Meter::default();
    for t in [800, 100, 800] {
        meter.ingest(weekly(t, if t == 800 { 80.0 } else { 5.0 }), 800);
    }
    assert_eq!(meter.status(800)[0].warning, None);
    meter.ingest(weekly(810, 95.0), 810);
    assert_eq!(meter.status(931)[0].warning, None);
    assert!(meter.status(5000)[0].expired);
}

#[test]
fn no_prompt_or_other_limit_as_account_usage() {
    assert!(
        decode(br#"{"type":"response_item","payload":{"type":"token_count"}}"#)
            .unwrap()
            .is_empty()
    );
    let other = SAMPLE.lines().next().unwrap().replace("codex", "other");
    assert!(decode(other.as_bytes()).unwrap().is_empty());
    assert!(decode(b"{").is_err());
}

#[test]
fn incomplete_lines_truncation_and_large_records() {
    let dir = std::env::temp_dir().join(format!("wtftokens-test-{}", std::process::id()));
    fs::create_dir(&dir).unwrap();
    let file = dir.join("events.jsonl");
    let mut reader = Reader::default();
    let mut meter = Meter::default();
    let now = 1798758300;
    fs::write(&file, SAMPLE.lines().next().unwrap()).unwrap();
    reader.scan(&dir, &mut meter, now).unwrap();
    assert!(meter.status(now).is_empty());
    let mut writer = OpenOptions::new().append(true).open(&file).unwrap();
    writeln!(writer, "\n{}", "x".repeat(1_100_000)).unwrap();
    drop(writer);
    reader.scan(&dir, &mut meter, now).unwrap();
    assert_eq!(reader.skipped, 1);
    assert_eq!(meter.status(now).len(), 2);
    fs::write(&file, SAMPLE).unwrap();
    reader.scan(&dir, &mut meter, now).unwrap();
    assert_eq!(meter.status(now)[1].reading.used, 1.0);
    fs::remove_dir_all(dir).unwrap();
}

#[test]
fn json_output_never_echoes_prompt_or_path() {
    let dir = std::env::temp_dir().join(format!("secret-path-{}", std::process::id()));
    fs::create_dir(&dir).unwrap();
    let mut data = String::from("{\"type\":\"message\",\"text\":\"secret-prompt\"}\n");
    data.push_str(SAMPLE);
    fs::write(dir.join("session.jsonl"), data).unwrap();
    let output = std::process::Command::new(env!("CARGO_BIN_EXE_wtftokens"))
        .args(["status", "--json", "--sessions"])
        .arg(&dir)
        .output()
        .unwrap();
    fs::remove_dir_all(dir).unwrap();
    assert!(output.status.success());
    assert!(output.stderr.is_empty());
    let text = String::from_utf8(output.stdout).unwrap();
    assert!(!text.contains("secret-"));
    let report: serde_json::Value = serde_json::from_str(&text).unwrap();
    assert!(report["windows"].is_array());
}

#[test]
fn tied_resets_are_order_independent_and_clock_rollback_hides_future_data() {
    let early = weekly(10, 45.0);
    let late = Reading {
        reset: 5010,
        ..early
    };
    for order in [[early, late], [late, early]] {
        let mut meter = Meter::default();
        for sample in order {
            meter.ingest(sample, 10);
        }
        assert_eq!(meter.status(10)[0].reading, late);
        assert!(meter.status(9).is_empty());
    }
}

#[test]
fn malformed_bucket_cannot_impersonate_account() {
    let line = SAMPLE.lines().next().unwrap();
    for id in ["null", "false", "42", "{}"] {
        assert!(
            decode(line.replace("\"codex\"", id).as_bytes())
                .unwrap()
                .is_empty()
        );
    }
}

#[test]
fn invalid_values_and_extreme_times_are_safe() {
    let mut meter = Meter::default();
    for used in [f64::NAN, -1., 101.] {
        meter.ingest(weekly(1, used), 1);
    }
    assert!(meter.status(1).is_empty());
    meter.ingest(weekly(i64::MIN, 95.), 1);
    assert!(meter.status(i64::MAX)[0].stale());
}

#[test]
fn scan_defers_concurrent_appends_and_releases_deleted_paths() {
    let dir = std::env::temp_dir().join(format!("watch-race-{}", std::process::id()));
    fs::create_dir(&dir).unwrap();
    let file = dir.join("events.jsonl");
    let mut reader = Reader::default();
    let mut meter = Meter::default();
    let now = 1798758300;
    fs::write(&file, format!("{}\n", SAMPLE.lines().next().unwrap())).unwrap();
    reader
        .scan_with_clock(&dir, &mut meter, &|| {
            let mut writer = OpenOptions::new().append(true).open(&file).unwrap();
            writer.write_all(SAMPLE.as_bytes()).unwrap();
            now
        })
        .unwrap();
    assert_eq!(meter.status(now)[1].reading.used, 42.);
    reader.scan(&dir, &mut meter, now).unwrap();
    assert_eq!(meter.status(now)[1].reading.used, 1.);
    fs::rename(&file, dir.join("hidden")).unwrap();
    reader.scan(&dir, &mut meter, now).unwrap();
    fs::rename(dir.join("hidden"), &file).unwrap();
    let mut replay = Meter::default();
    reader.scan(&dir, &mut replay, now).unwrap();
    assert_eq!(replay.status(now).len(), 2);
    fs::remove_dir_all(dir).unwrap();
}

#[cfg(unix)]
#[test]
fn skips_symlinks_and_rejects_linked_root() {
    use std::os::unix::fs::symlink;
    let dir = std::env::temp_dir().join(format!("watch-link-{}", std::process::id()));
    fs::create_dir(&dir).unwrap();
    fs::write(dir.join("outside"), SAMPLE).unwrap();
    symlink(dir.join("outside"), dir.join("link.jsonl")).unwrap();
    symlink(&dir, dir.join("loop")).unwrap();
    let mut reader = Reader::default();
    let mut meter = Meter::default();
    reader.scan(&dir, &mut meter, 1798758300).unwrap();
    assert!(meter.status(1798758300).is_empty());
    assert!(
        reader
            .scan(&dir.join("loop"), &mut meter, 1798758300)
            .is_err()
    );
    fs::remove_dir_all(dir).unwrap();
}

#[test]
fn parallel_history_preserves_both_shards_and_offsets() {
    let dir = std::env::temp_dir().join(format!("watch-shards-{}", std::process::id()));
    fs::create_dir(&dir).unwrap();
    let mut reader = Reader::default();
    let mut meter = Meter::default();
    for (i, line) in SAMPLE.lines().take(2).enumerate() {
        let mut file = fs::File::create(dir.join(format!("{i}.jsonl"))).unwrap();
        file.set_len(32 * 1024 * 1024).unwrap();
        use std::io::{Seek, SeekFrom};
        file.seek(SeekFrom::End(0)).unwrap();
        writeln!(file, "\n{line}").unwrap();
    }
    let now = 1798758060;
    for _ in 0..2 {
        reader.scan(&dir, &mut meter, now).unwrap();
        assert_eq!(reader.skipped, 2);
        assert_eq!(meter.status(now)[1].rise_points, 5.);
    }
    fs::remove_dir_all(dir).unwrap();
}

#[test]
fn positional_arrays_cannot_impersonate_quota_objects() {
    let event: serde_json::Value = serde_json::from_str(SAMPLE.lines().next().unwrap()).unwrap();
    let array = serde_json::json!(["event_msg", event["timestamp"], event["payload"]]);
    let bad_payload = serde_json::json!({"type":"event_msg","timestamp":event["timestamp"],
        "payload":["token_count",event["payload"]["rate_limits"]]});
    assert!(
        decode(&serde_json::to_vec(&array).unwrap())
            .unwrap()
            .is_empty()
    );
    assert!(decode(&serde_json::to_vec(&bad_payload).unwrap()).is_err());
}
