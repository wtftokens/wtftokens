use serde_json::{Value, json};
use std::{fs, io::Write, path::PathBuf, process::Command};
use wtftokens::{Meter, reader::Reader, sessions::Session};

const BASE: i64 = 1_700_000_000;

fn time(seconds: i64) -> String {
    time::OffsetDateTime::from_unix_timestamp(BASE + seconds)
        .unwrap()
        .format(&time::format_description::well_known::Rfc3339)
        .unwrap()
}

fn meta(id: &str, parent: Option<&str>) -> Value {
    json!({"type":"session_meta","timestamp":time(0),"payload":{
        "id":id,"session_id":parent.unwrap_or(id),"parent_thread_id":parent,"timestamp":time(0)
    }})
}

fn turn(at: i64, kind: &str) -> Value {
    json!({"type":"event_msg","timestamp":time(at),"payload":{"type":kind,"turn_id":"shared-turn"}})
}

fn attempt(at: i64, id: &str, thread: &str, failed: bool) -> Value {
    json!({"type":"event_msg","timestamp":time(at),"payload":{
        "type":"item_completed","thread_id":thread,"turn_id":"shared-turn","item":{
          "type":"CommandExecution","command":["secret-command","\u{1b}[2J"],"cwd":"secret-path",
          "id":id,"exit_code":if failed {1}else{0},"status":if failed {"failed"}else{"completed"},
          "aggregated_output":"secret-output"
        }
    }})
}

struct Tree(PathBuf, Reader);
impl Tree {
    fn new(name: &str) -> Self {
        let path = std::env::temp_dir().join(format!("wtftokens-{name}-{}", std::process::id()));
        fs::create_dir(&path).unwrap();
        Self(path, Reader::with_sessions())
    }
    fn append(&self, file: &str, events: &[Value]) {
        let mut f = fs::OpenOptions::new()
            .create(true)
            .append(true)
            .open(self.0.join(file))
            .unwrap();
        for event in events {
            writeln!(f, "{event}").unwrap();
        }
    }
    fn scan(&mut self, now: i64) -> Vec<Session> {
        self.1
            .scan(&self.0, &mut Meter::default(), BASE + now)
            .unwrap();
        self.1.sessions(BASE + now)
    }
}
impl Drop for Tree {
    fn drop(&mut self) {
        fs::remove_dir_all(&self.0).unwrap();
    }
}

#[test]
fn resolves_ancestors_after_append_and_invalidates_deleted_parents() {
    let mut tree = Tree::new("ancestry");
    tree.append("leaf.jsonl", &[meta("grandchild", Some("child"))]);
    let row = tree.scan(2).remove(0);
    assert_eq!(row.lineage, "missing parent");
    tree.append("root.jsonl", &[meta("root", None)]);
    let mut child = meta("child", None);
    child["payload"]["source"] = json!({"subagent":{"thread_spawn":{"parent_thread_id":"root"}}});
    tree.append("child.jsonl", &[child]);
    let rows = tree.scan(3);
    let leaf = rows.iter().find(|s| s.label == row.label).unwrap();
    assert_eq!(leaf.depth, Some(2));
    assert_eq!(leaf.lineage, "nested");
    let parent = rows.iter().find(|s| Some(s.label) == leaf.parent).unwrap();
    assert_eq!((parent.children, parent.depth), (1, Some(1)));
    fs::remove_file(tree.0.join("root.jsonl")).unwrap();
    assert!(tree.scan(4).iter().all(|s| s.depth.is_none()));
}

#[test]
fn cycles_are_not_recursive_work() {
    let mut tree = Tree::new("cycle");
    tree.append("a.jsonl", &[meta("a", Some("b"))]);
    tree.append("b.jsonl", &[meta("b", Some("a"))]);
    assert!(
        tree.scan(1)
            .iter()
            .all(|s| s.lineage == "cycle" && s.depth.is_none())
    );
}

#[test]
fn deduplicates_replay_filters_foreign_history_and_clears_warning() {
    let mut tree = Tree::new("loop");
    let history = [
        meta("secret-thread", None),
        turn(1, "task_started"),
        attempt(3, "two", "secret-thread", true),
        attempt(2, "one", "secret-thread", true),
        attempt(2, "one", "secret-thread", true),
        attempt(4, "foreign", "other", true),
    ];
    tree.append("one.jsonl", &history);
    tree.append("copy.jsonl", &history);
    let rows = tree.scan(4);
    assert_eq!(rows.len(), 1);
    assert_eq!(rows[0].commands, 2);
    assert!(!rows[0].loop_warning);
    tree.append(
        "one.jsonl",
        &[
            attempt(5, "three", "secret-thread", true),
            attempt(6, "four", "secret-thread", true),
        ],
    );
    let active = tree.scan(7).remove(0);
    assert!(active.loop_warning);
    assert_eq!(active.running_seconds, Some(6));
    assert_eq!((active.failure_loops, active.failures), (1, 4));
    assert!(!tree.scan(127)[0].loop_warning);
    let output = Command::new(env!("CARGO_BIN_EXE_wtftokens"))
        .args(["sessions", "--json", "--sessions"])
        .arg(&tree.0)
        .output()
        .unwrap();
    assert!(output.status.success());
    let text = String::from_utf8(output.stdout).unwrap();
    assert!(!text.contains("secret") && !text.contains("shared-turn") && !text.contains("001b"));
    tree.append(
        "one.jsonl",
        &[attempt(128, "success", "secret-thread", false)],
    );
    let recovered = tree.scan(129).remove(0);
    assert!(!recovered.loop_warning);
    assert_eq!(recovered.failure_loops, 1);
    tree.append("one.jsonl", &[turn(130, "task_complete")]);
    assert_eq!(tree.scan(131)[0].state, "completed");
}

#[test]
fn isolated_failures_are_not_loops() {
    let mut tree = Tree::new("isolated");
    let mut other = attempt(3, "3", "a", true);
    other["payload"]["item"]["command"] = json!(["other"]);
    let mut other_turn = attempt(6, "6", "a", true);
    other_turn["payload"]["turn_id"] = json!("other");
    tree.append(
        "a.jsonl",
        &[
            meta("a", None),
            turn(0, "task_started"),
            attempt(1, "1", "a", true),
            attempt(2, "2", "a", true),
            other,
            attempt(4, "4", "a", true),
            attempt(5, "5", "a", true),
            other_turn,
            attempt(7, "7", "a", true),
            attempt(8, "8", "a", true),
            attempt(130, "9", "a", true),
            turn(131, "turn_aborted"),
        ],
    );
    let s = tree.scan(132).remove(0);
    assert_eq!(s.failure_loops, 0);
    assert_eq!(s.state, "aborted");
}

#[test]
fn disputed_parent_and_incomplete_files_are_explicit() {
    let mut tree = Tree::new("conflicts");
    tree.append("a.jsonl", &[meta("a", None)]);
    tree.append("b.jsonl", &[meta("b", None)]);
    tree.append("c.jsonl", &[meta("c", Some("a"))]);
    tree.append("d.jsonl", &[meta("c", Some("b"))]);
    tree.append("e.jsonl", &[turn(1, "task_started")]);
    let rows = tree.scan(2);
    assert_eq!(tree.1.unidentified_files(), 1);
    assert_eq!(rows.len(), 3);
    let disputed = rows.iter().find(|s| s.partial).unwrap();
    assert_eq!(disputed.lineage, "conflicting parents");
    assert_eq!((disputed.parent, disputed.depth), (None, None));
    assert!(rows.iter().all(|s| s.children == 0));
}

#[test]
fn unknown_outcome_and_equal_times_break_retry_runs() {
    let mut tree = Tree::new("uncertain");
    let mut missing = attempt(3, "unknown", "a", true);
    missing["payload"]["item"]["exit_code"] = Value::Null;
    let mut end = turn(8, "task_complete");
    end["payload"]["error"] = json!({"message":"secret"});
    tree.append(
        "a.jsonl",
        &[
            meta("a", None),
            turn(0, "task_started"),
            attempt(1, "1", "a", true),
            attempt(2, "2", "a", true),
            missing,
            attempt(4, "4", "a", true),
            attempt(4, "5", "a", true),
            attempt(6, "6", "a", true),
            attempt(7, "7", "a", true),
            end,
        ],
    );
    let s = tree.scan(9).remove(0);
    assert_eq!(s.state, "failed");
    assert_eq!((s.failures, s.unknown_outcomes, s.failure_loops), (6, 1, 0));
}

#[test]
fn replayed_history_older_than_child_is_not_counted() {
    let mut tree = Tree::new("inheritance");
    let mut child = meta("c", Some("p"));
    child["payload"]["timestamp"] = json!(time(10));
    tree.append(
        "child.jsonl",
        &[
            child,
            turn(1, "task_started"),
            attempt(2, "1", "c", true),
            turn(3, "task_complete"),
            turn(11, "task_started"),
            attempt(12, "2", "p", true),
        ],
    );
    let row = tree.scan(13).remove(0);
    assert_eq!((row.state, row.turns, row.commands), ("active", 1, 0));
    assert_eq!(tree.scan(132)[0].state, "stale");
}

#[test]
fn range_scan_preserves_cross_range_loop_and_partial_tail() {
    use std::io::{Seek, SeekFrom};
    let mut tree = Tree::new("ranges");
    let mut file = fs::File::create(tree.0.join("big.jsonl")).unwrap();
    writeln!(file, "{}", meta("a", None)).unwrap();
    writeln!(file, "{}", turn(0, "task_started")).unwrap();
    // A sparse gap straddles the midpoint probe. Each gap represents
    // one oversized record, regardless of how many buffers it spans.
    let quarter = 64 * 1024 * 1024;
    for i in 1..=3 {
        file.seek(SeekFrom::Start(i * quarter + 4096)).unwrap();
        writeln!(file, "\n{}", attempt(i as i64, &i.to_string(), "a", true)).unwrap();
    }
    file.seek(SeekFrom::Start(4 * quarter)).unwrap();
    write!(file, "\n{}", turn(4, "task_complete")).unwrap();
    file.flush().unwrap();
    let s = tree.scan(5).remove(0);
    assert_eq!((s.commands, s.failure_loops), (3, 1));
    assert!(s.loop_warning);
    assert_eq!(tree.1.skipped, 4);
    assert_eq!(tree.1.oversized, 4);
    writeln!(file).unwrap();
    drop(file);
    assert_eq!(tree.scan(6)[0].state, "completed");
    assert_eq!(tree.1.skipped, 4);
    assert_eq!(tree.1.oversized, 4);
    assert_eq!(tree.1.inaccessible, 0);
}
