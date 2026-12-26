//! Reconstruct Codex threads without retaining commands or exposing identifiers.
pub mod claude;
pub mod pattern;
pub mod report;
use crate::retries::{Attempt, loops};
use crate::usage::{Evidence, Responses, Sample};
use serde::{Deserialize, Serialize};
use serde_json::Value;
use std::collections::{BTreeMap, HashMap, HashSet};
use std::hash::{BuildHasher, RandomState};
use std::sync::LazyLock;
use time::{OffsetDateTime, format_description::well_known::Rfc3339};

// Process-local keys let independent reader workers recognize the same events.
type Key = u64;
static KEYS: LazyLock<RandomState> = LazyLock::new(RandomState::new);
const MAX_EVENTS: usize = 8192;
const RECENT_SECONDS: i64 = 120;

fn key(value: &Value) -> Option<Key> {
    let text = value.as_str()?;
    (!text.is_empty()).then(|| KEYS.hash_one(text))
}

fn millis(value: &Value) -> Option<i64> {
    let time = OffsetDateTime::parse(value.as_str()?, &Rfc3339).ok()?;
    i64::try_from(time.unix_timestamp_nanos() / 1_000_000).ok()
}

#[derive(Clone, Copy, PartialEq, Eq)]
struct Identity {
    id: Key,
    parent: Option<Key>,
    created: i64,
}

#[derive(Clone, Copy, PartialEq, Eq, PartialOrd, Ord)]
enum Phase {
    Started,
    Completed,
    Failed,
    Aborted,
}

#[derive(Default)]
pub(crate) struct Trace {
    identity: Option<Identity>,
    project: Option<String>,
    last: Option<i64>,
    turns: HashMap<Key, (i64, Phase)>,
    commands: HashMap<Key, Attempt>,
    responses: Responses,
    snapshot: Option<(i64, u64)>,
    partial: bool,
}

// Deserialize only the fields needed for correlation. Never allocate message
// bodies, full tool outputs or base instructions.
#[derive(Default, Deserialize)]
#[serde(default)]
struct Event {
    r#type: Value,
    timestamp: Value,
    #[serde(deserialize_with = "crate::payload_object")]
    payload: Payload,
}

#[derive(Default, Deserialize)]
#[serde(default)]
struct Payload {
    r#type: Value,
    timestamp: Value,
    id: Value,
    parent_thread_id: Value,
    cwd: Value,
    source: Value,
    turn_id: Value,
    thread_id: Value,
    response_id: Value,
    model: Value,
    usage: Value,
    info: Option<SnapshotInfo>,
    error: Option<serde::de::IgnoredAny>,
    #[serde(deserialize_with = "crate::payload_object")]
    item: Item,
}

#[derive(Default, Deserialize)]
#[serde(default)]
struct SnapshotInfo {
    total_token_usage: Value,
}

#[derive(Default, Deserialize)]
#[serde(default)]
struct Item {
    r#type: Value,
    id: Value,
    command: Value,
    cwd: Value,
    status: Value,
    exit_code: Value,
}

impl Payload {
    fn sample(&self, at: i64) -> Option<(Key, Sample)> {
        let tokens = |field: &str| u32::try_from(self.usage[field].as_u64()?).ok();
        let input = tokens("input_tokens")?;
        let cached = tokens("cached_input_tokens")?;
        if input == 0 || cached > input {
            return None;
        }
        Some((
            key(&self.response_id)?,
            Sample {
                at,
                turn: key(&self.turn_id)?,
                model: key(&self.model)?,
                input,
                cached,
                output: tokens("output_tokens")?,
            },
        ))
    }
}

impl Trace {
    pub(crate) fn snapshot_total(&self) -> u64 {
        self.snapshot.map_or(0, |(_, n)| n)
    }
    pub(crate) fn active_since(&self, cutoff: i64) -> bool {
        self.last.is_some_and(|at| at.div_euclid(1000) >= cutoff)
    }

    pub(crate) fn quiet(&self, now: i64) -> bool {
        !self.active_since(now.saturating_sub(90)) && !self.partial && !self.responses.incomplete()
    }

    pub(crate) fn identified(&self) -> bool {
        self.identity.is_some()
    }

    pub(crate) fn record(&mut self, line: &[u8], now: i64) -> Result<(), serde_json::Error> {
        if !line.trim_ascii_start().starts_with(b"{") {
            return Ok(());
        }
        let event: Event = serde_json::from_slice(line)?;
        let p = &event.payload;
        if event.r#type == "session_meta" {
            let Some(id) = key(&p.id) else {
                self.partial = true;
                return Ok(());
            };
            let parent = (!p.parent_thread_id.is_null())
                .then_some(&p.parent_thread_id)
                .or_else(|| p.source.pointer("/subagent/thread_spawn/parent_thread_id"));
            let created = millis(&p.timestamp).or_else(|| millis(&event.timestamp));
            self.partial |= created.is_none();
            let identity = Identity {
                id,
                parent: parent.and_then(key),
                created: created.unwrap_or(0),
            };
            if let Some(existing) = self.identity {
                // A fork can replay another session's metadata.
                self.partial |= existing != identity;
            } else {
                self.partial |= parent.is_some() && identity.parent.is_none();
                self.project = p.cwd.as_str().and_then(project_name);
                self.identity = Some(identity);
            }
            return Ok(());
        }
        let Some(identity) = self.identity else {
            return Ok(());
        };
        if event.r#type != "event_msg" && event.r#type != "token_usage_record" {
            return Ok(());
        }
        let Some(at) = millis(&event.timestamp) else {
            return Ok(());
        };
        if at < identity.created || at / 1000 > now {
            return Ok(());
        }
        let owner = key(&p.thread_id);
        if !p.thread_id.is_null() && owner != Some(identity.id) {
            return Ok(());
        }
        if event.r#type == "event_msg" && p.r#type == "token_count" {
            if let Some(total) = p
                .info
                .as_ref()
                .and_then(|info| info.total_token_usage["total_tokens"].as_u64())
                .filter(|n| *n > 0)
            {
                self.snapshot = self.snapshot.max(Some((at, total)));
            }
            return Ok(());
        }
        if event.r#type == "token_usage_record" {
            if owner != Some(identity.id) {
                return Ok(());
            }
            if let Some((id, sample)) = p.sample(at) {
                self.responses.insert(id, sample);
                self.last = self.last.max(Some(at));
            } else {
                self.responses.gap(at);
            }
            return Ok(());
        }
        let Some(turn) = key(&p.turn_id) else {
            return Ok(());
        };
        let phase = match p.r#type.as_str() {
            Some("task_started") => Some(Phase::Started),
            Some("task_complete") if p.error.is_some() => Some(Phase::Failed),
            Some("task_complete") => Some(Phase::Completed),
            Some("turn_aborted") => Some(Phase::Aborted),
            Some("item_completed") if owner == Some(identity.id) => None,
            _ => return Ok(()),
        };
        self.last = self.last.max(Some(at));
        if let Some(phase) = phase {
            self.turn(turn, (at, phase));
        } else if p.item.r#type == "CommandExecution" {
            self.command(&p.item, at, turn);
        }
        Ok(())
    }

    fn turn(&mut self, id: Key, state: (i64, Phase)) {
        if self.turns.len() >= MAX_EVENTS && !self.turns.contains_key(&id) {
            self.partial = true;
            return;
        }
        self.turns
            .entry(id)
            .and_modify(|v| *v = (*v).max(state))
            .or_insert(state);
    }

    fn command(&mut self, item: &Item, at: i64, turn: Key) {
        let Some(id) = key(&item.id) else {
            self.partial = true;
            return;
        };
        let signature = item
            .command
            .as_array()
            .filter(|args| !args.is_empty() && args.iter().all(Value::is_string))
            .map(|args| KEYS.hash_one((args, item.cwd.as_str())));
        let failed = match (item.status.as_str(), item.exit_code.as_i64()) {
            (Some("failed"), Some(code)) if code != 0 => Some(true),
            (Some("completed"), Some(0)) => Some(false),
            _ => None,
        };
        self.insert(
            id,
            Attempt {
                at,
                turn,
                signature,
                failed,
            },
        );
    }

    fn insert(&mut self, id: Key, attempt: Attempt) {
        if let Some(old) = self.commands.get(&id) {
            self.partial |= *old != attempt;
        } else if self.commands.len() < MAX_EVENTS {
            self.commands.insert(id, attempt);
        } else {
            self.partial = true;
        }
    }

    pub(crate) fn seed(&self) -> Self {
        Self {
            identity: self.identity,
            ..Self::default()
        }
    }

    pub(crate) fn merge(&mut self, other: &Trace) {
        self.snapshot = self.snapshot.max(other.snapshot);
        self.responses.merge(&other.responses);
        self.partial |= other.partial || self.identity != other.identity;
        self.last = self.last.max(other.last);
        for (&id, &turn) in &other.turns {
            self.turn(id, turn);
        }
        for (&id, &cmd) in &other.commands {
            self.insert(id, cmd);
        }
    }
}

#[derive(Serialize, Debug)]
pub struct Session {
    pub label: usize,
    pub parent: Option<usize>,
    pub depth: Option<usize>,
    pub lineage: &'static str,
    pub children: usize,
    pub turns: usize,
    pub state: &'static str,
    pub age_seconds: Option<i64>,
    pub running_seconds: Option<i64>,
    pub commands: usize,
    pub failures: usize,
    pub unknown_outcomes: usize,
    pub failure_loops: usize,
    pub loop_warning: bool,
    pub usage: Option<Evidence>,
    #[serde(skip)]
    pub recent_work: Option<u64>,
    #[serde(skip)]
    pub sustained_work: u64,
    #[serde(skip)]
    pub response_at: Option<i64>,
    #[serde(skip)]
    pub high_usage: bool,
    pub partial: bool,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord)]
pub enum Warning {
    RepeatedFailures,
    Runaway,
    CacheDrop,
}

impl Session {
    pub fn warning(&self) -> Option<Warning> {
        if self.loop_warning {
            return Some(Warning::RepeatedFailures);
        }
        let usage = self.usage.as_ref()?;
        if usage.possible_runaway {
            Some(Warning::Runaway)
        } else if usage.cache_drop {
            Some(Warning::CacheDrop)
        } else {
            None
        }
    }

    pub fn recent(&self) -> bool {
        self.age_seconds.is_some_and(|age| age <= RECENT_SECONDS)
    }
}

#[derive(Default)]
pub(crate) struct Index {
    labels: HashMap<Key, usize>,
    next: usize,
}

impl Index {
    pub(crate) fn link_targets<'a>(
        &self,
        paths: impl Iterator<Item = &'a std::path::Path>,
        history: &mut report::History,
    ) {
        let mut roots: HashMap<_, _> = history
            .sessions
            .iter_mut()
            .filter(|r| r.depth == Some(0) && !r.partial)
            .map(|r| (r.label, r))
            .collect();
        for path in paths {
            if let Some(stem) = path.file_stem().and_then(|s| s.to_str())
                && let Some(id) = stem.get(stem.len().saturating_sub(36)..)
                && let Some(&label) = self.labels.get(&KEYS.hash_one(id))
                && self.matches_uuid(label, id)
                && let Some(row) = roots.get_mut(&label)
            {
                row.destination = Some(id.to_owned());
            }
        }
    }

    pub(crate) fn matches_uuid(&self, label: usize, id: &str) -> bool {
        id.len() == 36
            && id.bytes().enumerate().all(|(i, c)| {
                if matches!(i, 8 | 13 | 18 | 23) {
                    c == b'-'
                } else {
                    c.is_ascii_hexdigit()
                }
            })
            && self.labels.get(&KEYS.hash_one(id)) == Some(&label)
    }

    pub(crate) fn label_for(&self, id: &Value) -> Option<usize> {
        self.labels.get(&key(id)?).copied()
    }

    pub(crate) fn reconstruct<'a>(
        &mut self,
        period: Option<&std::ops::Range<i64>>,
        traces: impl Iterator<Item = &'a Trace>,
        now: i64,
    ) -> Vec<Session> {
        let mut grouped = BTreeMap::<Key, Vec<&Trace>>::new();
        for trace in traces {
            if let Some(identity) = trace.identity {
                grouped.entry(identity.id).or_default().push(trace);
            }
        }
        self.labels.retain(|id, _| grouped.contains_key(id));
        let mut parents = HashMap::new();
        let mut ambiguous = HashSet::new();
        let mut children = HashMap::<Key, usize>::new();
        for (&id, traces) in &grouped {
            self.labels.entry(id).or_insert_with(|| {
                self.next += 1;
                self.next
            });
            let parent = traces[0].identity.and_then(|meta| meta.parent);
            if traces
                .iter()
                .any(|t| t.identity.and_then(|m| m.parent) != parent)
            {
                ambiguous.insert(id);
                continue;
            }
            if let Some(parent) = parent {
                parents.insert(id, parent);
                *children.entry(parent).or_default() += 1;
            }
        }
        let mut rows = Vec::new();
        let mut depths: HashMap<_, _> = ambiguous
            .into_iter()
            .map(|id| (id, (None, "conflicting parents")))
            .collect();
        for (id, traces) in grouped {
            let mut combined = Trace::default();
            let trace = if traces.len() == 1 {
                traces[0]
            } else {
                combined.identity = traces[0].identity;
                for trace in traces {
                    combined.merge(trace);
                }
                &combined
            };
            let (depth, lineage) = lineage(id, &parents, &self.labels, &mut depths);
            let age_seconds = trace
                .last
                .map(|at| now.saturating_sub(at / 1000))
                .filter(|age| *age >= 0);
            let latest = trace.turns.iter().max_by_key(|(_, v)| **v);
            let state = match latest {
                Some((_, (_, Phase::Started)))
                    if age_seconds.is_some_and(|age| age <= RECENT_SECONDS) =>
                {
                    "active"
                }
                Some((_, (_, Phase::Started))) => "stale",
                Some((_, (_, Phase::Completed))) => "completed",
                Some((_, (_, Phase::Failed))) => "failed",
                Some((_, (_, Phase::Aborted))) => "aborted",
                None => "unknown",
            };
            let (failure_loops, last_loop) = loops(period, trace.commands.values());
            let loop_warning = !trace.partial
                && state == "active"
                && last_loop.is_some_and(|(turn, at)| {
                    latest.is_some_and(|(&id, _)| id == turn)
                        && (0..=RECENT_SECONDS).contains(&(now - at / 1000))
                });
            let usage = match latest {
                Some((&turn, (start, Phase::Started))) if state == "active" && !trace.partial => {
                    trace.responses.evaluate(
                        turn,
                        *start,
                        now.saturating_mul(1000).saturating_add(999),
                    )
                }
                _ => None,
            };
            let work = if trace.partial {
                None
            } else {
                trace.responses.recent_work(now)
            };
            rows.push(Session {
                response_at: work.map(|w| w.2),
                recent_work: work.map(|w| w.0),
                sustained_work: work.map_or(0, |w| w.1),
                high_usage: false,
                usage,
                label: self.labels[&id],
                parent: parents.get(&id).and_then(|p| self.labels.get(p)).copied(),
                depth,
                lineage,
                children: children.get(&id).copied().unwrap_or_default(),
                turns: trace.turns.len(),
                state,
                age_seconds,
                running_seconds: match latest {
                    Some((_, (start, Phase::Started))) if state == "active" => {
                        Some(now.saturating_sub(start / 1000))
                    }
                    _ => None,
                },
                commands: trace.commands.len(),
                failures: trace
                    .commands
                    .values()
                    .filter(|a| a.failed == Some(true))
                    .count(),
                unknown_outcomes: trace
                    .commands
                    .values()
                    .filter(|a| a.failed.is_none())
                    .count(),
                failure_loops,
                loop_warning,
                partial: trace.partial,
            });
        }
        rows.sort_by_key(|r| {
            (
                r.warning().is_none(),
                r.warning(),
                r.age_seconds.unwrap_or(i64::MAX),
                r.label,
            )
        });
        rows
    }
}

type Lineage = (Option<usize>, &'static str);

// Iterative traversal avoids stack growth even for malformed, deeply nested graphs.
fn lineage(
    id: Key,
    parents: &HashMap<Key, Key>,
    labels: &HashMap<Key, usize>,
    cache: &mut HashMap<Key, Lineage>,
) -> Lineage {
    let mut path = Vec::new();
    let mut seen = HashSet::new();
    let mut node = id;
    let mut result = loop {
        if let Some(&found) = cache.get(&node) {
            break found;
        }
        if !labels.contains_key(&node) {
            break (None, "missing parent");
        }
        if !seen.insert(node) {
            break (None, "cycle");
        }
        let Some(&parent) = parents.get(&node) else {
            break (Some(0), "root");
        };
        path.push(node);
        node = parent;
    };
    for child in path.into_iter().rev() {
        if let Some(depth) = result.0 {
            result = (Some(depth + 1), if depth == 0 { "child" } else { "nested" });
        }
        cache.insert(child, result);
    }
    result
}

#[cfg(test)]
mod replay;

// A single display component only. Never pass through paths, hidden folders,
// control characters or bidirectional overrides from untrusted metadata.
fn project_name(raw: &str) -> Option<String> {
    let path = std::path::Path::new(raw);
    let name = path.file_name()?.to_str()?;
    // A Mac transcript can be replayed on Windows, where a leading slash
    // alone does not satisfy Path::is_absolute.
    let parent = path.parent()?;
    let dir = parent
        .file_name()
        .and_then(|part| part.to_str())
        .unwrap_or_default();
    ((raw.starts_with('/') || path.is_absolute())
        && !dir.eq_ignore_ascii_case("Users")
        && dir != "home"
        && !name.starts_with('.')
        && name.len() <= 64
        && name
            .chars()
            .all(|c| c.is_alphanumeric() || " _-.".contains(c)))
    .then(|| name.to_owned())
}

#[test]
fn project_names_accept_mac_transcripts_without_exposing_home_names() {
    assert_eq!(
        project_name("/Users/person/work/Planner"),
        Some("Planner".into())
    );
    for path in [
        "/Users/person",
        "/home/person",
        "relative/Planner",
        "/work/.hidden",
    ] {
        assert_eq!(project_name(path), None);
    }
    #[cfg(windows)]
    {
        assert_eq!(project_name(r"C:\Users\person"), None);
        assert_eq!(
            project_name(r"C:\Users\person\Planner"),
            Some("Planner".into())
        );
    }
}
