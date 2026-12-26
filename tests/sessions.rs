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

fn usage(index: i64, cached: u32) -> Value {
    json!({"type":"token_usage_record","timestamp":time(index*12),
        "payload":{"thread_id":"secret-thread","turn_id":"shared-turn","model":"secret-model",
        "response_id":format!("secret-response-{index}"),
        "usage":{"input_tokens":10000,"cached_input_tokens":cached,"output_tokens":500},
        "thread_token_usage":{"input_tokens":9000000}}})
}

fn started(name: &str) -> Tree {
    let tree = Tree::new(name);
    tree.append(
        "u.jsonl",
        &[meta("secret-thread", None), turn(0, "task_started")],
    );
    tree
}

#[test]
fn runaway_needs_sustained_work_and_clears_on_completion_or_inactivity() {
    let mut tree = started("burn");
    for i in (1..=11).rev() {
        tree.append("u.jsonl", &[usage(i, 0), usage(i, 0)]);
    }
    let mut foreign = usage(12, 0);
    foreign["payload"]["thread_id"] = json!("other");
    tree.append("u.jsonl", &[foreign]);
    assert_eq!(tree.scan(144)[0].warning(), None);
    tree.append("u.jsonl", &[usage(12, 0)]);
    let active = tree.scan(145).remove(0);
    let details = active.usage.as_ref().unwrap();
    assert_eq!(
        (details.responses, details.uncached_input, details.output),
        (12, 120000, 6000)
    );
    assert!(details.possible_runaway);
    assert!(active.warning().is_some());
    assert!(!serde_json::to_string(&active).unwrap().contains("secret"));
    assert!(tree.scan(206)[0].warning().is_none());
    tree.append("u.jsonl", &[turn(150, "task_complete")]);
    assert!(tree.scan(207)[0].warning().is_none());
}

#[test]
fn one_large_prompt_and_healthy_cache_do_not_trigger() {
    let mut tree = started("spike");
    for i in 1..=16 {
        tree.append("u.jsonl", &[usage(i, 9800)]);
    }
    let mut large = usage(17, 0);
    large["payload"]["usage"]["input_tokens"] = json!(250000);
    tree.append("u.jsonl", &[large]);
    let row = tree.scan(205).remove(0);
    assert!(row.usage.is_some());
    assert!(row.warning().is_none());
}

#[test]
fn cache_loss_requires_baseline_multiple_misses_and_recovers() {
    let mut tree = started("cache");
    for i in 1..=7 {
        tree.append("u.jsonl", &[usage(i, if i <= 5 { 9000 } else { 1000 })]);
    }
    assert!(tree.scan(85)[0].warning().is_none());
    tree.append("u.jsonl", &[usage(8, 1000)]);
    assert!(tree.scan(97)[0].usage.as_ref().unwrap().cache_drop);
    tree.append("u.jsonl", &[usage(9, 1000)]);
    assert!(tree.scan(109)[0].warning().is_some());
    tree.append("u.jsonl", &[usage(10, 9500)]);
    assert!(tree.scan(121)[0].warning().is_none());
}

#[test]
fn cache_comparisons_do_not_bridge_gaps_or_changed_models() {
    for reason in [
        "model",
        "missing",
        "invalid",
        "turn",
        "conflict",
        "tiny",
        "timestamp",
    ] {
        let mut tree = started(reason);
        for i in 1..=8 {
            let mut record = usage(i, if i <= 5 { 9500 } else { 0 });
            if i == 6 {
                match reason {
                    "model" => record["payload"]["model"] = json!("different"),
                    "missing" => record["payload"]["usage"]["cached_input_tokens"] = Value::Null,
                    "invalid" => record["payload"]["usage"]["cached_input_tokens"] = json!(10001),
                    "turn" => record["payload"]["turn_id"] = json!("different"),
                    "conflict" => tree.append("u.jsonl", &[usage(i, 8000)]),
                    "tiny" => record["payload"]["usage"]["input_tokens"] = json!(30),
                    "timestamp" => record["timestamp"] = json!(time(60)),
                    _ => unreachable!(),
                }
            }
            tree.append("u.jsonl", &[record]);
        }
        assert!(tree.scan(97)[0].warning().is_none(), "{reason}");
    }
}

#[test]
fn snapshots_never_substitute_for_response_evidence() {
    let mut tree = started("snapshots");
    for i in 1..=15 {
        let mut event = turn(i * 10, "token_count");
        event["payload"]["info"] = json!({"last_token_usage":{
            "input_tokens":200000,"cached_input_tokens":0,"output_tokens":10000}});
        tree.append("u.jsonl", &[event]);
    }
    tree.append("u.jsonl", &[attempt(150, "ok", "secret-thread", false)]);
    let s = tree.scan(151).remove(0);
    assert_eq!(s.state, "active");
    assert!(s.usage.is_none() && s.warning().is_none());
}

#[test]
fn runaway_clears_after_low_cost_responses_even_while_active() {
    let mut tree = started("slowdown");
    for i in 1..=12 {
        tree.append("u.jsonl", &[usage(i, 0)]);
    }
    assert_eq!(
        tree.scan(145)[0].warning(),
        Some(wtftokens::sessions::Warning::Runaway)
    );
    tree.append("u.jsonl", &[usage(13, 9900), usage(14, 9900)]);
    let row = tree.scan(169).remove(0);
    assert_eq!(row.state, "active");
    assert!(row.warning().is_none());
}

#[test]
fn report_counts_direct_responses_once_and_separates_snapshots() {
    let mut tree = started("history");
    tree.append(
        "u.jsonl",
        &[usage(1, 9000), usage(1, 9000), usage(7200, 300)],
    );
    let mut child = usage(2, 200);
    child["payload"]["thread_id"] = json!("secret-child");
    tree.append(
        "child.jsonl",
        &[
            meta("secret-child", Some("secret-thread")),
            usage(3, 0),
            child,
        ],
    );
    tree.append("old.jsonl",&[meta("old",None),json!({"type":"event_msg","timestamp":time(1),"payload":{"type":"token_count","info":{"total_token_usage":{"total_tokens":54321}}}})]);
    tree.scan(90000);
    let h = tree.1.history(BASE + 90000, None);
    assert_eq!(h.days.len(), 2);
    assert_eq!(h.total.unwrap().total, 31500);
    assert_eq!(h.subagent_total.unwrap().cached_input, 200);
    assert_eq!(h.sessions.last().unwrap().snapshot_total, Some(54321));
    assert!(!serde_json::to_string(&h).unwrap().contains("secret"));
    let h = tree
        .1
        .history(BASE + 90000, Some(time::macros::date!(2023 - 11 - 15)));
    assert_eq!(h.total.unwrap().responses, 1);
    assert_eq!(h.sessions.len(), 1);
    tree.append("u.jsonl", &[usage(1, 8000)]);
    tree.scan(90000);
    let h = tree.1.history(BASE + 90000, None);
    assert_eq!(h.conflicts, 1);
    assert_eq!(h.total.unwrap().responses, 2);
}

#[test]
fn burst_counts_across_turns_excluding_cache_duplicates_and_old_work() {
    let mut tree = started("burst");
    let mut next = usage(26, 10000);
    next["payload"]["turn_id"] = json!("next");
    tree.append(
        "u.jsonl",
        &[usage(1, 0), usage(2, 7000), usage(2, 7000), next],
    );
    assert_eq!(tree.scan(312)[0].recent_work, Some(4000));
    assert_eq!(tree.scan(375)[0].recent_work, None);
}

#[test]
fn menu_groups_helpers_by_project_and_respects_local_day_boundaries() {
    let mut tree = Tree::new("menu");
    let mut root = meta("secret-thread", None);
    root["payload"]["cwd"] = json!("/Users/secret-owner/Documents/Garden planner");
    tree.append("root.jsonl", &[root, usage(1, 1000), usage(3, 0)]);
    let mut child = usage(2, 4000);
    child["payload"]["thread_id"] = json!("secret-helper");
    tree.append(
        "child.jsonl",
        &[meta("secret-helper", Some("secret-thread")), child],
    );
    let run = Command::new(env!("CARGO_BIN_EXE_wtftokens"))
        .arg("--sessions")
        .arg(&tree.0)
        .arg("menu")
        .arg((BASE + 12).to_string())
        .arg((BASE + 36).to_string())
        .output()
        .unwrap();
    assert!(run.status.success());
    assert!(!String::from_utf8_lossy(&run.stdout).contains("secret"));
    let report: Value = serde_json::from_slice(&run.stdout).unwrap();
    let chats = report["chats"].as_array().unwrap();
    assert_eq!(chats.len(), 1);
    assert_eq!(chats[0]["project"], "Garden planner");
    assert_eq!(chats[0]["work"], 16000);
    assert_eq!(chats[0]["helpers"], 6500);
    assert_eq!(chats[0]["reused"], 5000);
    tree.scan(60);
    assert!(
        !serde_json::to_string(&tree.1.history(BASE + 60, None))
            .unwrap()
            .contains("Garden planner")
    );
}

#[test]
fn review_limits_peaks_and_retry_episodes_to_selected_dates() {
    let mut tree = started("review");
    tree.append(
        "u.jsonl",
        &[
            usage(1, 0),
            usage(1, 0),
            usage(26, 2000),
            attempt(2, "a", "secret-thread", true),
            attempt(3, "b", "secret-thread", true),
            attempt(4, "c", "secret-thread", true),
        ],
    );
    tree.scan(400);
    let all = tree.1.menu_history(BASE + 400, BASE..BASE + 401);
    assert_eq!(all.sessions[0].peak, (10500, BASE + 12));
    assert_eq!(all.sessions[0].retries, 1);
    let later = tree.1.menu_history(BASE + 400, BASE + 13..BASE + 401);
    assert_eq!(later.sessions[0].peak, (8500, BASE + 312));
    assert_eq!(later.sessions[0].retries, 0);
}

#[test]
fn titles_are_opt_in_bounded_and_only_from_the_index() {
    let mut tree = started("names");
    tree.scan(10);
    let mut h = tree.1.menu_history(BASE + 10, BASE..BASE + 11);
    assert!(h.sessions[0].title.is_none());
    let path = tree.0.join("index");
    fs::write(
        &path,
        concat!(
            "{\"id\":\"secret-thread\",\"thread_name\":\"old\"}\n",
            "{\"id\":\"secret-thread\",\"thread_name\":\"Garden  plan\\u202e\\u001b\"}\n",
            "{\"id\":\"secret-thread\",\"thread_name\":\"partial\"}"
        ),
    )
    .unwrap();
    tree.1.add_titles(&mut h, &path);
    assert_eq!(h.sessions[0].title.as_deref(), Some("Garden plan"));
    assert!(!serde_json::to_string(&h).unwrap().contains("Garden"));
    #[cfg(unix)]
    {
        let link = tree.0.join("link");
        std::os::unix::fs::symlink(&path, &link).unwrap();
        h.sessions[0].title = None;
        tree.1.add_titles(&mut h, &link);
        assert!(h.sessions[0].title.is_none());
    }
}
