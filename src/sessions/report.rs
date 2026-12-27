//! Each detailed response contributes to exactly one UTC day and one thread.
//! Cumulative snapshots have no reliable daily attribution.
use super::{Index, Trace};
use crate::usage::Sample;
use serde::Serialize;
use std::collections::{BTreeMap, HashMap};
use time::{Date, OffsetDateTime};

#[derive(Default, Serialize, Clone, Copy)]
pub struct Tokens {
    pub responses: u64,
    pub input: u64,
    pub cached_input: u64,
    pub output: u64,
    pub total: u64,
}

impl Tokens {
    fn add(&mut self, s: Sample) {
        self.responses += 1;
        self.input += u64::from(s.input);
        self.cached_input += u64::from(s.cached);
        self.output += u64::from(s.output);
        self.total = self.input + self.output;
    }
}

#[derive(Serialize)]
pub struct Thread {
    #[serde(skip)]
    pub project: Option<String>,
    #[serde(skip)]
    pub title: Option<String>,
    #[serde(skip)]
    pub destination: Option<String>,
    #[serde(skip)]
    pub started: i64,
    #[serde(skip)]
    pub active: bool,
    #[serde(skip)]
    pub retries: usize,
    #[serde(skip)]
    pub peak: (u64, i64),
    #[serde(skip)]
    pub issue: Option<&'static str>,
    pub label: usize,
    pub parent: Option<usize>,
    pub lineage: &'static str,
    pub depth: Option<usize>,
    pub started_utc: Option<String>,
    pub tokens: Option<Tokens>,
    #[serde(skip)]
    pub budget_events: Vec<(i64, u64)>,
    #[serde(skip)]
    pub previous_work: u64,
    pub snapshot_total: Option<u64>,
    pub partial: bool,
}

#[derive(Default, Serialize)]
pub struct History {
    #[serde(skip)]
    pub previous: Option<Previous>,
    pub day_utc: Option<String>,
    pub days: BTreeMap<String, Tokens>,
    pub sessions: Vec<Thread>,
    pub total: Option<Tokens>,
    pub subagent_total: Option<Tokens>,
    pub conflicts: usize,
    pub skipped_records: usize,
    pub read_errors: usize,
    pub unidentified_files: usize,
}

// Private menu data only. Both periods use the same deduplicated responses.
#[derive(Default)]
pub struct Previous {
    pub work: u64,
    pub helpers: u64,
    pub reaches_start: bool,
}

const WEEK: i64 = 7 * 86400;

fn timestamp(ms: i64) -> Option<OffsetDateTime> {
    OffsetDateTime::from_unix_timestamp(ms.div_euclid(1000)).ok()
}

pub(crate) enum Period {
    Day(Option<Date>),
    Local(std::ops::Range<i64>, Option<i64>),
}

pub(crate) fn build<'a>(
    rows: Vec<super::Session>,
    index: &Index,
    traces: impl Iterator<Item = &'a Trace>,
    period: Period,
    skipped_records: usize,
    read_errors: usize,
    unidentified_files: usize,
) -> History {
    let day = match period {
        Period::Day(d) => d,
        Period::Local(..) => None,
    };
    let mut history = History {
        previous:
            matches!(&period, Period::Local(r, _) if r.end.checked_sub(r.start) == Some(WEEK))
                .then(Previous::default),
        day_utc: day.map(|d| d.to_string()),
        days: BTreeMap::new(),
        sessions: Vec::new(),
        total: None,
        subagent_total: None,
        conflicts: 0,
        skipped_records,
        read_errors,
        unidentified_files,
    };
    let mut by_label: HashMap<_, _> = rows
        .into_iter()
        .map(|s| {
            (
                s.label,
                Thread {
                    retries: if s.partial { 0 } else { s.failure_loops },
                    peak: (0, 0),
                    project: None,
                    title: None,
                    destination: None,
                    started: 0,
                    active: s.state == "active",
                    issue: match s.warning() {
                        Some(super::Warning::RepeatedFailures) => Some("retry"),
                        Some(super::Warning::Runaway) => Some("runaway"),
                        Some(super::Warning::CacheDrop) => Some("cache"),
                        None if s.recent_work.is_some_and(|n| n >= 50000) => Some("fast"),
                        None => None,
                    },
                    label: s.label,
                    parent: s.parent,
                    lineage: s.lineage,
                    depth: s.depth,
                    started_utc: None,
                    tokens: None,
                    budget_events: Vec::new(),
                    previous_work: 0,
                    snapshot_total: None,
                    partial: s.partial,
                },
            )
        })
        .collect();
    let mut unique = HashMap::new();
    let mut snapshots = HashMap::new();
    let mut detailed = std::collections::HashSet::new();
    for trace in traces {
        let Some(meta) = trace.identity else { continue };
        let label = index.labels[&meta.id];
        let Some(row) = by_label.get_mut(&label) else {
            continue;
        };
        if matches!(period, Period::Local(..)) {
            row.project.clone_from(&trace.project);
            row.started = meta.created.div_euclid(1000);
        }
        row.started_utc = timestamp(meta.created).and_then(|t| {
            t.format(time::macros::format_description!(
                "[year]-[month]-[day] [hour]:[minute]"
            ))
            .ok()
        });
        row.partial |= trace.responses.incomplete();
        if let Some(snapshot) = trace.snapshot {
            let last = snapshots.entry(label).or_insert(snapshot);
            *last = (*last).max(snapshot);
        }
        for (id, sample, conflict) in trace.responses.samples() {
            detailed.insert(label);
            let entry = unique.entry(id).or_insert((label, sample, false));
            if conflict || entry.0 != label || entry.1 != sample {
                entry.2 = true;
                row.partial = true;
            }
        }
    }
    let mut activity = HashMap::<usize, Vec<(i64, u64)>>::new();
    for (label, s, conflict) in unique.into_values() {
        let Some(row) = by_label.get_mut(&label) else {
            continue;
        };
        if conflict {
            history.conflicts += 1;
            row.partial = true;
            continue;
        }
        let Some(date) = timestamp(s.at).map(|t| t.date()) else {
            continue;
        };
        if let Period::Local(range, start) = &period {
            if start.is_some_and(|ms| s.at >= ms) {
                row.budget_events.push((s.at, s.work()));
            }
            let at = s.at.div_euclid(1000);
            if at < range.start
                && let Some(previous) = &mut history.previous
            {
                let from = range.start.saturating_sub(WEEK);
                previous.reaches_start |= at <= from;
                if at >= from {
                    previous.work += s.work();
                    row.previous_work += s.work();
                    if row.depth.is_some_and(|d| d > 0) {
                        previous.helpers += s.work();
                    }
                }
            }
            if !range.contains(&at) {
                continue;
            }
        }
        if day.is_some_and(|wanted| wanted != date) {
            continue;
        }
        if matches!(period, Period::Local(..)) {
            activity.entry(label).or_default().push((s.at, s.work()));
        }
        row.tokens.get_or_insert_default().add(s);
        history.days.entry(date.to_string()).or_default().add(s);
        history.total.get_or_insert_default().add(s);
        if row.depth.is_some_and(|d| d > 0) {
            history.subagent_total.get_or_insert_default().add(s);
        }
    }
    for mut row in by_label.into_values() {
        if day.is_some() && row.tokens.is_none() {
            continue;
        }
        if !detailed.contains(&row.label) {
            row.snapshot_total = snapshots.get(&row.label).map(|(_, total)| *total);
        }
        if let Some(mut events) = activity.remove(&row.label) {
            events.sort_unstable();
            let (mut start, mut sum) = (0, 0);
            for &(at, work) in &events {
                sum += work;
                while events[start].0 <= at.saturating_sub(300_000) {
                    sum -= events[start].1;
                    start += 1;
                }
                row.peak = row.peak.max((sum, at.div_euclid(1000)));
            }
        }
        history.sessions.push(row);
    }
    history.sessions.sort_by_key(|r| {
        (
            std::cmp::Reverse(r.tokens.map(|t| t.total)),
            std::cmp::Reverse(r.snapshot_total),
            r.label,
        )
    });
    history
}
