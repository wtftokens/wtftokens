//! Numeric, provider-local baseline. Nothing is persisted between runs.
use super::{Session, Trace};
use serde::Serialize;
use std::collections::{BTreeMap, HashMap, HashSet};

#[derive(Default, Clone, Copy, Serialize, Debug, PartialEq)]
pub struct Pattern {
    pub periods: usize,
    pub days: usize,
    pub median: u64,
    pub high: u64,
}

impl Pattern {
    pub(crate) fn learn<'a>(traces: impl Iterator<Item = &'a Trace>, now: i64) -> Self {
        // Omit the current bin and the previous one: the live rolling window
        // must never raise the threshold for its own alert.
        let end = now.div_euclid(300) - 1;
        let start = now.div_euclid(300) - 30 * 288;
        let mut unique = HashMap::new();
        for trace in traces {
            let Some(owner) = trace.identity.filter(|_| !trace.partial) else {
                continue;
            };
            for (id, s, conflict) in trace.responses.samples() {
                let at = s.at.div_euclid(1000);
                if at < (start - 1) * 300 || at >= end * 300 {
                    continue;
                }
                let entry = unique.entry(id).or_insert((owner.id, s, false));
                entry.2 |= conflict || entry.0 != owner.id || entry.1 != s;
            }
        }
        let mut threads: HashMap<_, Vec<_>> = HashMap::new();
        for (owner, s, bad) in unique.into_values() {
            let work = s.work();
            if !bad && work > 0 {
                threads
                    .entry(owner)
                    .or_default()
                    .push((s.at.div_euclid(1000), work))
            }
        }
        let mut bins = BTreeMap::<i64, u64>::new();
        for mut events in threads.into_values() {
            events.sort_unstable();
            let (mut left, mut total) = (0, 0);
            for &(at, work) in &events {
                total += work;
                while events[left].0 <= at - 300 {
                    total -= events[left].1;
                    left += 1;
                }
                let bin = at.div_euclid(300);
                if bin >= start {
                    let peak = bins.entry(bin).or_default();
                    *peak = (*peak).max(total);
                }
            }
        }
        Self::from_bins(bins)
    }

    fn from_bins(bins: BTreeMap<i64, u64>) -> Self {
        let days = bins
            .keys()
            .map(|t| t.div_euclid(288))
            .collect::<HashSet<_>>()
            .len();
        let mut values: Vec<_> = bins.into_values().collect();
        let periods = values.len();
        if periods < 24 || days < 2 {
            return Self {
                days,
                periods,
                ..Self::default()
            };
        }
        values.sort_unstable();
        Self {
            periods,
            days,
            median: values[(periods - 1) / 2],
            high: values[(95 * periods).div_ceil(100) - 1],
        }
    }

    pub fn threshold(self, floor: u64) -> u64 {
        if self.high == 0 {
            return floor.max(100_000);
        }
        floor.max(self.high).max(self.median.saturating_mul(2))
    }

    pub fn reason(self, row: &Session, floor: u64) -> Option<&'static str> {
        let work = row.recent_work?;
        if row.partial || work < floor {
            return None;
        }
        if row.loop_warning {
            return Some("retry");
        }
        if row.usage.as_ref().is_some_and(|e| e.possible_runaway) {
            return Some("runaway");
        }
        self.volume(work, row.sustained_work, floor)
    }

    fn volume(self, work: u64, others: u64, floor: u64) -> Option<&'static str> {
        let threshold = self.threshold(floor);
        (work >= threshold && others >= threshold.div_ceil(2)).then_some(if self.high == 0 {
            "sustained"
        } else {
            "unusual"
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn learns_from_multiple_days_preserves_floor_and_ignores_one_huge_response() {
        let mut bins: BTreeMap<_, _> = (0..30).map(|t| (t, 32000)).collect();
        assert_eq!(Pattern::from_bins(bins.clone()).high, 0);
        bins.insert(300, 5_000_000);
        let p = Pattern::from_bins(bins);
        assert_eq!(
            (p.median, p.high, p.threshold(50000)),
            (32000, 32000, 64000)
        );
        assert_eq!(p.threshold(100000), 100000);
        assert_eq!(p.volume(500000, 1000, 50000), None);
        assert_eq!(p.volume(64000, 32000, 50000), Some("unusual"));
        assert_eq!(Pattern::default().volume(99000, 80000, 50000), None);
    }
}
