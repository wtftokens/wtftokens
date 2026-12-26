use serde_json::{Value, json};
use std::{fs, io::Write, path::PathBuf, process::Command};
use wtftokens::sessions::claude::{Watcher, history};

struct Tree(PathBuf);
impl Tree {
    fn new(tag: &str) -> Self {
        let path =
            std::env::temp_dir().join(format!("wtftokens-claude-{tag}-{}", std::process::id()));
        fs::create_dir(&path).unwrap();
        fs::create_dir_all(path.join("project/secret/subagents")).unwrap();
        Self(path)
    }
    fn add(&self, name: &str, event: Value) {
        let mut f = fs::OpenOptions::new()
            .append(true)
            .create(true)
            .open(self.0.join(name))
            .unwrap();
        writeln!(f, "{event}").unwrap();
    }
}
impl Drop for Tree {
    fn drop(&mut self) {
        fs::remove_dir_all(&self.0).unwrap();
    }
}
fn sample(id: &str, at: i64, output: u32) -> Value {
    let timestamp = time::OffsetDateTime::from_unix_timestamp(at)
        .unwrap()
        .format(&time::format_description::well_known::Rfc3339)
        .unwrap();
    json!({"type":"assistant","sessionId":"secret","timestamp":timestamp,"message":{"id":id,"content":"private prompt","usage":{"input_tokens":10,"cache_creation_input_tokens":40,"cache_read_input_tokens":50000,"output_tokens":output}}})
}
#[test]
fn latest_stream_record_counts_once_and_helpers_roll_up() {
    let tree = Tree::new("stream");
    let file = "project/secret.jsonl";
    tree.add(file, sample("secret-a", 12, 1));
    tree.add(file, sample("secret-a", 13, 100));
    tree.add(
        file,
        json!({"type":"custom-title","customTitle":"Garden","sessionId":"secret"}),
    );
    tree.add(
        "project/secret/subagents/agent.jsonl",
        sample("secret-b", 14, 200),
    );
    let h = history(&tree.0, 20, None, Some(13..15), true).unwrap();
    assert_eq!(h.total.unwrap().total, 100400);
    assert_eq!(h.subagent_total.unwrap().total, 50250);
    assert_eq!(h.total.unwrap().responses, 2);
    assert!(
        h.sessions
            .iter()
            .any(|s| s.title.as_deref() == Some("Garden"))
    );
    let run = Command::new(env!("CARGO_BIN_EXE_wtftokens"))
        .arg("--sessions")
        .arg(&tree.0)
        .args(["menu", "13", "15", "--claude"])
        .output()
        .unwrap();
    assert!(run.status.success());
    let text = String::from_utf8(run.stdout).unwrap();
    assert!(!text.contains("secret") && !text.contains("Garden") && !text.contains("private"));
    let report: Value = serde_json::from_str(&text).unwrap();
    assert_eq!(report["chats"][0]["helpers"], 250);
    assert_eq!(report["chats"][0]["work"], 400);
    assert_eq!(report["chats"][0]["peak"], 250);
    assert_eq!(report["windows"], json!([]));
}
#[test]
fn watcher_rechecks_changes_and_ignores_cache_and_stale_messages() {
    let tree = Tree::new("watch");
    let mut w = Watcher::default();
    let file = "project/secret.jsonl";
    tree.add(file, sample("one", 12, 5));
    assert!(!w.sessions(&tree.0, 12, 100).unwrap()[0].high_usage);
    tree.add(file, sample("two", 14, 5));
    assert!(w.sessions(&tree.0, 14, 100).unwrap()[0].high_usage);
    assert!(!w.sessions(&tree.0, 80, 100).unwrap()[0].high_usage);
    fs::write(tree.0.join(file), b"").unwrap();
    assert!(w.sessions(&tree.0, 81, 100).unwrap().is_empty());
}
#[test]
fn conflicts_and_invalid_records_are_excluded() {
    let tree = Tree::new("conflict");
    let f = "project/secret.jsonl";
    tree.add(f, sample("same", 12, 2));
    let mut other = sample("same", 13, 30);
    other["sessionId"] = json!("copy");
    tree.add("project/copy.jsonl", other);
    let mut bad = sample("overflow", 14, 10);
    bad["message"]["usage"]["input_tokens"] = json!(u32::MAX);
    tree.add(f, bad);
    let h = history(&tree.0, 20, None, None, false).unwrap();
    assert!(h.total.is_none());
    assert_eq!(h.conflicts, 1);
    assert_eq!(h.skipped_records, 1);
}
