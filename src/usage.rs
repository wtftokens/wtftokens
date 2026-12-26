//! Per-response diagnostics. Input cache hits are a subset of input tokens.
//! These counts do not estimate subscription percentages or monetary cost.
use serde::Serialize;
use std::collections::{HashMap, HashSet};

const WINDOW_MS: i64 = 300_000;
const FRESH_MS: i64 = 60_000;
const MAX_RESPONSES: usize = 8192;
const MIN_RESPONSES: usize = 12;
const MAX_GAP_MS: i64 = 120_000;
const LARGE_RESPONSE: u64 = 4096;
const MIN_SPAN_MS: i64 = 120_000;
const SUSTAINED_TOKENS: u64 = 100_000;
const BASELINE: usize = 5;
const MISSES: usize = 3;
const MIN_INPUT: u64 = 4096;
const MIN_UNCACHED: u64 = 16_384;

#[derive(Clone, Copy, PartialEq, Eq)]
pub(crate) struct Sample {
    pub at: i64,
    pub turn: u64,
    pub model: u64,
    pub input: u32,
    pub cached: u32,
    pub output: u32,
}

impl Sample {
    fn uncached(self) -> u64 {
        u64::from(self.input - self.cached)
    }
    pub(crate) fn work(self) -> u64 {
        self.uncached() + u64::from(self.output)
    }
}

#[derive(Default)]
pub(crate) struct Responses {
    entries: HashMap<u64, Sample>,
    conflicts: HashSet<u64>,
    // Don't join observations across missing or conflicting detailed data.
    barrier: Option<i64>,
    overflow: bool,
}

#[derive(Debug, Serialize, PartialEq, Eq)]
pub struct Evidence {
    pub responses: usize,
    pub span_seconds: i64,
    pub uncached_input: u64,
    pub output: u64,
    pub possible_runaway: bool,
    pub cache_drop: bool,
}

impl Responses {
    pub fn gap(&mut self, at: i64) {
        self.barrier = self.barrier.max(Some(at));
    }

    pub fn insert(&mut self, id: u64, sample: Sample) {
        if let Some(prev) = self.entries.get(&id) {
            if *prev != sample {
                self.conflicts.insert(id);
                self.gap(prev.at.max(sample.at));
            }
        } else if self.entries.len() < MAX_RESPONSES {
            self.entries.insert(id, sample);
        } else {
            self.overflow = true;
        }
    }

    pub fn samples(&self) -> impl Iterator<Item = (u64, Sample, bool)> + '_ {
        self.entries
            .iter()
            .map(|(&id, &s)| (id, s, self.conflicts.contains(&id)))
    }

    pub fn incomplete(&self) -> bool {
        self.overflow || self.barrier.is_some()
    }

    pub fn merge(&mut self, other: &Self) {
        self.barrier = self.barrier.max(other.barrier);
        self.overflow |= other.overflow;
        for (&id, &sample) in &other.entries {
            self.insert(id, sample);
        }
    }

    pub fn recent_work(&self, now: i64) -> Option<(u64, u64, i64)> {
        let end = now.saturating_mul(1000).saturating_add(999);
        let start = end.saturating_sub(WINDOW_MS);
        if self.overflow || self.barrier.is_some_and(|t| t > start) {
            return None;
        }
        let mut total = 0;
        let mut first = i64::MAX;
        let mut last = i64::MIN;
        let mut largest = 0;
        let mut count = 0;
        for s in self
            .entries
            .values()
            .filter(|s| s.at > start && s.at <= end)
        {
            total += s.work();
            if s.work() > 0 {
                first = first.min(s.at);
                last = last.max(s.at);
                largest = largest.max(s.work());
                count += 1;
            }
        }
        if count == 0 || end - last > FRESH_MS {
            return None;
        }
        // The sustained mode discounts the largest response, so one big paste
        // surrounded by small messages cannot trigger the bar by itself.
        let sustained = if count >= 3 && last - first >= MIN_SPAN_MS {
            total - largest
        } else {
            0
        };
        Some((total, sustained, last / 1000))
    }

    pub fn evaluate(&self, turn: u64, start: i64, now_ms: i64) -> Option<Evidence> {
        if self.overflow {
            return None;
        }
        let cutoff = start.max(now_ms.saturating_sub(WINDOW_MS));
        let mut window: Vec<_> = self
            .entries
            .values()
            .copied()
            .filter(|s| {
                s.turn == turn
                    && (cutoff..=now_ms).contains(&s.at)
                    && self.barrier.is_none_or(|at| s.at > at)
            })
            .collect();
        window.sort_unstable_by_key(|s| s.at);
        let last = window.last()?;
        if now_ms - last.at > FRESH_MS {
            return None;
        }
        // A context switch, a long pause or ambiguous ordering breaks continuity.
        let begin = window
            .windows(2)
            .rposition(|pair| {
                let [a, b] = [pair[0], pair[1]];
                a.model != b.model || b.at - a.at > MAX_GAP_MS
            })
            .map_or(0, |i| i + 1);
        let samples = &window[begin..];
        if samples.windows(2).any(|pair| pair[0].at == pair[1].at) {
            return None;
        }
        let span = last.at - samples[0].at;
        let uncached_input: u64 = samples.iter().map(|s| s.uncached()).sum();
        let output: u64 = samples.iter().map(|s| u64::from(s.output)).sum();
        // One large prompt or tool result must not be enough to trip this rule.
        let largest = samples.iter().map(|s| s.work()).max().unwrap_or_default();
        let possible_runaway = samples.len() >= MIN_RESPONSES
            && span >= MIN_SPAN_MS
            && uncached_input + output - largest >= SUSTAINED_TOKENS
            && samples
                .iter()
                .filter(|s| s.work() >= LARGE_RESPONSE)
                .count()
                >= MIN_RESPONSES / 2
            && samples
                .iter()
                .rev()
                .take(3)
                .filter(|s| s.work() >= LARGE_RESPONSE)
                .count()
                >= 2;
        Some(Evidence {
            responses: samples.len(),
            span_seconds: span / 1000,
            uncached_input,
            output,
            possible_runaway,
            cache_drop: cache_drop(samples),
        })
    }
}

fn cache_drop(samples: &[Sample]) -> bool {
    // Require a stable baseline immediately before the current low-hit streak.
    let low = samples
        .iter()
        .rev()
        .take_while(|s| {
            u64::from(s.input) >= MIN_INPUT && u64::from(s.cached) * 2 <= u64::from(s.input)
        })
        .count();
    if low < MISSES || samples.len() < low + BASELINE {
        return false;
    }
    let split = samples.len() - low;
    samples[split - BASELINE..split].iter().all(|s| {
        u64::from(s.input) >= MIN_INPUT && u64::from(s.cached) * 5 >= u64::from(s.input) * 4
    }) && samples[samples.len() - MISSES..]
        .iter()
        .map(|s| s.uncached())
        .sum::<u64>()
        >= MIN_UNCACHED
}

#[test]
fn sustained_work_requires_span_and_discounts_the_largest_reply() {
    let mut data = Responses::default();
    for (id, at, input) in [(1, 1000, 50000), (2, 80000, 500), (3, 121000, 500)] {
        data.insert(
            id,
            Sample {
                at,
                turn: 1,
                model: 1,
                input,
                cached: 0,
                output: 0,
            },
        );
    }
    assert_eq!(data.recent_work(80), Some((50500, 0, 80)));
    assert_eq!(data.recent_work(121), Some((51000, 1000, 121)));
    data.insert(
        4,
        Sample {
            at: 135000,
            turn: 1,
            model: 1,
            input: 27000,
            cached: 0,
            output: 0,
        },
    );
    assert_eq!(data.recent_work(135), Some((78000, 28000, 135)));
    assert_eq!(data.recent_work(196), None);
}
