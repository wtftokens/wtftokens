//! Read-only replay of weekly quota movement during chat activity. No provider handles or control actions.
use serde::{Deserialize, Serialize};
use std::io::{self, BufRead};
use wtftokens::{Meter, Reading, sessions::report::Thread};

#[derive(Deserialize)]
pub struct Budget {
    id: String,
    start: i64, // Unix milliseconds
    limit: u8,
    reset: i64,
}

pub fn read(input: impl BufRead) -> io::Result<Vec<Budget>> {
    let invalid = || io::Error::other("invalid budget input");
    let mut bytes = Vec::new();
    input.take(8193).read_until(b'\n', &mut bytes)?;
    if bytes.len() > 8192 || bytes.last() != Some(&b'\n') {
        return Err(invalid());
    }
    let rows: Vec<Budget> = serde_json::from_slice(&bytes).map_err(|_| invalid())?;
    if rows.len() > 32
        || rows.iter().enumerate().any(|(i, b)| {
            b.start <= 0
                || !(1..=100).contains(&b.limit)
                || b.reset <= b.start / 1000
                || b.id.len() != 36
                || rows[..i]
                    .iter()
                    .any(|other| other.id.eq_ignore_ascii_case(&b.id))
        })
    {
        return Err(invalid());
    }
    Ok(rows)
}

pub fn earliest(rows: &[Budget]) -> Option<i64> {
    rows.iter().map(|b| b.start).min()
}

// These are changes in the account meter during observed work. Never
// convert token counts to percentages or apportion a shared interval.
#[derive(Default, Serialize)]
struct Progress {
    used: f64,
    shared: f64,
    crossed: Option<i64>,
    rapid: bool,
    partial: bool,
    ended: bool,
    updated: Option<i64>,
}

pub struct Replay<'a> {
    budgets: &'a [Budget],
    roots: Vec<Option<usize>>,
    events: Vec<(i64, usize)>,
}

impl<'a> Replay<'a> {
    pub fn new(budgets: &'a [Budget]) -> Self {
        Self {
            budgets,
            roots: vec![None; budgets.len()],
            events: Vec::new(),
        }
    }

    pub fn include(&mut self, root: &Thread, row: &Thread) {
        if self.budgets.is_empty() {
            return;
        }
        if root.label == row.label
            && let Some(id) = &root.destination
            && let Some(i) = self
                .budgets
                .iter()
                .position(|b| b.id.eq_ignore_ascii_case(id))
        {
            self.roots[i] = Some(root.label);
        }
        self.events.extend(
            row.budget_events
                .iter()
                .filter(|(_, work)| *work > 0)
                .map(|(at, _)| (*at, root.label)),
        );
    }

    pub fn finish(mut self, incomplete: bool, meter: &Meter, now: i64) -> impl Serialize {
        self.events.sort_unstable();
        self.budgets
            .iter()
            .zip(self.roots)
            .map(|(plan, root)| {
                root.map(|key| {
                    plan.measure(key, &self.events, meter.weekly_samples(), now, incomplete)
                })
            })
            .collect::<Vec<_>>()
    }
}

impl Budget {
    fn measure(
        &self,
        root: usize,
        events: &[(i64, usize)],
        readings: impl Iterator<Item = Reading>,
        now: i64,
        incomplete: bool,
    ) -> Progress {
        let mut p = Progress {
            partial: incomplete,
            ended: now >= self.reset,
            ..Default::default()
        };
        let mut previous_at = None;
        let mut high = 0i64;
        let mut events = &events[events.partition_point(|&(t, _)| t < self.start)..];
        let mut points = 0i64;
        let mut shared = 0i64;
        // Keep only complete, exclusive intervals. Never prorate a sparse reading.
        let mut recent = std::collections::VecDeque::new();
        let limit = i64::from(self.limit) * 100;
        let hundredths = |v: f64| (v * 100.).round() as i64;
        for r in readings {
            if r.at > now {
                break;
            }
            // Do not charge the interval that straddles the user setting a budget.
            if r.at < self.start / 1000 {
                continue;
            }
            if r.at >= self.reset {
                break;
            }
            if r.reset.abs_diff(self.reset) > 60 {
                // A different window cannot expire this plan or bridge two samples.
                previous_at = None;
                p.partial = true;
                continue;
            }
            // A correction can lower the account meter during the same week.
            // Count only new highs, even after gaps and other chats' activity.
            let current = hundredths(r.used);
            p.partial |= current < high;
            let delta = (current - high).max(0);
            high = high.max(current);
            if r.at == self.start / 1000 {
                previous_at = Some(r.at);
                continue;
            }
            let end = events.partition_point(|&(t, _)| t / 1000 <= r.at);
            let (batch, rest) = events.split_at(end);
            events = rest;
            let Some(before) = previous_at.replace(r.at) else {
                p.partial |= batch.iter().any(|&(_, k)| k == root);
                continue;
            };
            p.updated = Some(r.at);
            if !batch.iter().any(|&(_, k)| k == root) {
                continue;
            }
            if r.at - before > 1800 {
                p.partial = true;
                continue;
            }
            if batch.iter().any(|&(_, k)| k != root) {
                shared += delta;
            } else {
                points += delta;
                if p.crossed.is_none() && delta > 0 {
                    recent.push_back((before, delta));
                    while recent.front().is_some_and(|&(at, _)| r.at - at > 300) {
                        recent.pop_front();
                    }
                    if points >= limit {
                        p.crossed = Some(r.at * 1000);
                        // The report-wide partial flag can describe unrelated chats.
                        // As for used, count only observed, attributable movement.
                        p.rapid = recent.iter().map(|(_, d)| d).sum::<i64>() * 2 >= limit;
                    }
                }
            }
        }
        p.used = points as f64 / 100.;
        p.shared = shared as f64 / 100.;
        p
    }
}

#[test]
fn only_matching_work_in_a_single_week_counts() {
    let plan = Budget {
        id: String::new(),
        start: 10000,
        limit: 20,
        reset: 5000,
    };
    let sample = |at, used| Reading {
        at,
        used,
        minutes: 10080,
        reset: 5000,
    };
    let events = [
        (9999, 1),
        (11999, 2),
        (13000, 1),
        (14000, 1),
        (14000, 2),
        (15000, 1),
        (16000, 1),
    ];
    let rows = [
        sample(10, 30.),
        sample(12, 40.),
        sample(13, 52.3),
        sample(14, 62.),
        sample(15, 69.7),
        sample(16, 70.),
    ];
    let p = plan.measure(1, &events, rows.into_iter(), 15, false);
    assert_eq!((p.used, p.shared, p.crossed), (20., 9.7, Some(15000)));
    assert!(!p.ended);
    for end in [
        sample(16, 5.),
        Reading {
            reset: 8000,
            ..sample(16, 90.)
        },
    ] {
        let p = plan.measure(
            1,
            &events,
            rows[..5].iter().copied().chain([end]),
            16,
            false,
        );
        assert!(!p.ended && p.partial);
        assert_eq!(p.used, 20.);
    }
    let p = plan.measure(
        1,
        &events,
        [sample(10, 30.), sample(2000, 70.)].into_iter(),
        2000,
        false,
    );
    assert!(p.partial && p.crossed.is_none() && p.used == 0.);
    let p = plan.measure(1, &events, std::iter::empty(), 5000, false);
    assert!(p.ended && p.updated.is_none());
}

#[test]
fn rapid_uses_only_complete_exclusive_intervals_at_first_crossing() {
    let plan = Budget {
        id: String::new(),
        start: 10000,
        limit: 5,
        reset: 5000,
    };
    let run = |samples: &[(i64, f64)], other: Option<i64>| {
        let mut events: Vec<_> = samples
            .iter()
            .skip(1)
            .map(|&(t, _)| (t * 1000, 1))
            .collect();
        if let Some(t) = other {
            events.push((t * 1000, 2));
            events.sort_unstable();
        }
        let rows = samples.iter().map(|&(at, used)| Reading {
            at,
            used,
            minutes: 10080,
            reset: 5000,
        });
        plan.measure(1, &events, rows, 2000, false)
    };
    let exact = run(&[(10, 0.), (410, 2.5), (510, 4.), (710, 5.)], None);
    assert!(exact.rapid);
    assert!(!run(&[(10, 0.), (410, 2.51), (710, 5.)], None).rapid);
    assert!(!run(&[(10, 0.), (410, 2.5), (711, 5.)], None).rapid);
    assert!(!run(&[(10, 0.), (210, 4.99)], None).rapid);
    let mixed = run(&[(10, 0.), (410, 3.), (510, 7.), (610, 9.)], Some(510));
    assert_eq!((mixed.shared, mixed.used, mixed.rapid), (4., 5., false));
    assert!(!run(&[(10, 0.), (410, 5.), (415, 10.)], None).rapid);
    assert!(run(&[(10, 0.), (11, 6.), (900, 8.)], None).rapid);
}

#[test]
fn weekly_corrections_neither_expire_nor_double_charge() {
    let plan = Budget {
        id: String::new(),
        start: 10000,
        limit: 5,
        reset: 5000,
    };
    let sample = |at, used| Reading {
        at,
        used,
        minutes: 10080,
        reset: 5000,
    };
    let events = [
        (11000, 1),
        (12000, 1),
        (13000, 1),
        (14000, 1),
        (15000, 1),
        (16000, 1),
        (17000, 1),
    ];
    let rows = [
        sample(10, 40.),
        sample(11, 44.),
        sample(12, 43.),
        sample(13, 44.),
        Reading {
            reset: 9000,
            ..sample(14, 99.)
        },
        sample(15, 44.5),
        sample(16, 45.),
        sample(17, 45.5),
    ];
    let replay = |now| plan.measure(1, &events, rows.into_iter(), now, false);
    for now in 12..=15 {
        let p = replay(now);
        assert!(p.partial && !p.ended);
        assert_eq!((p.used, p.crossed), (4., None));
    }
    assert_eq!(replay(16).used, 4.5);
    let p = replay(17);
    assert_eq!((p.used, p.crossed), (5., Some(17000)));
    assert!(!replay(4999).ended);
    assert!(replay(5000).ended);
}
