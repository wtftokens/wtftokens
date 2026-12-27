use crate::Thresholds;
use std::collections::BTreeMap;

#[cfg_attr(feature = "cli", derive(serde::Serialize, serde::Deserialize))]
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Reading {
    pub at: i64,
    pub minutes: u32,
    pub used: f64,
    pub reset: i64,
}

#[derive(Default)]
pub struct Meter {
    pub(crate) compare: bool,
    pub(crate) budget_from: Option<i64>,
    thresholds: Thresholds,
    weekly: BTreeMap<i64, Reading>,
    // One sample per second, bounded by the one-hour comparison horizon.
    samples: BTreeMap<u32, BTreeMap<i64, Reading>>,
}

#[cfg_attr(feature = "cli", derive(serde::Serialize))]
#[derive(Debug)]
pub struct Status {
    pub reading: Reading,
    pub age_seconds: i64,
    pub expired: bool,
    pub rise_points: f64,
    pub span_seconds: i64,
    pub warning: Option<&'static str>,
}

const HISTORY_SECONDS: i64 = 3600;
const ALERT_SECONDS: i64 = 600;
const RESET_JITTER_SECONDS: u64 = 60;

impl Status {
    pub fn stale(&self) -> bool {
        self.age_seconds > MAX_AGE_SECONDS
    }
}
const MAX_AGE_SECONDS: i64 = 120;

impl Meter {
    // Only one-shot menu requests with active budgets retain weekly detail.
    pub fn enable_budgets(&mut self, start_ms: Option<i64>, now: i64) {
        self.budget_from = start_ms.map(|ms| (ms / 1000).max(now.saturating_sub(604800)));
    }

    pub fn weekly_samples(&self) -> impl Iterator<Item = Reading> + '_ {
        self.samples
            .get(&10080)
            .into_iter()
            .flat_map(|rows| rows.values().copied())
    }

    pub fn enable_comparison(&mut self) {
        self.compare = true;
    }
    pub fn with_thresholds(thresholds: Thresholds) -> Self {
        Self {
            thresholds,
            ..Self::default()
        }
    }

    // Each shard already validated event times. Its last hour contains
    // every sample that could survive the combined history cutoff.
    pub(crate) fn merge(&mut self, other: Self) {
        for reading in other.weekly.into_values() {
            self.record_week(reading);
        }
        for history in other.samples.into_values() {
            for reading in history.into_values() {
                self.ingest(reading, reading.at);
            }
        }
    }

    pub fn ingest(&mut self, reading: Reading, now: i64) {
        if reading.at > now
            || reading.reset <= reading.at
            || !(0.0..=100.0).contains(&reading.used)
            || !matches!(reading.minutes, 300 | 10080)
        {
            return;
        }
        if reading.minutes == 10080 {
            self.record_week(reading);
        }
        let history = self.samples.entry(reading.minutes).or_default();
        let entry = history.entry(reading.at).or_insert(reading);
        if (reading.used, reading.reset) > (entry.used, entry.reset) {
            *entry = reading;
        }
        if let Some((&latest, _)) = history.last_key_value() {
            let mut cutoff = latest.saturating_sub(if self.compare {
                HISTORY_SECONDS
            } else {
                ALERT_SECONDS
            });
            if reading.minutes == 10080
                && let Some(from) = self.budget_from
            {
                cutoff = cutoff.min(from);
            }
            while history.first_key_value().is_some_and(|(&t, _)| t < cutoff) {
                history.pop_first();
            }
        }
    }

    /// A single observed interval for a matching local usage report.
    /// Prefer weekly movement, then short-window movement, then a flat pair.
    pub fn comparison(&self, now: i64) -> Option<[Reading; 2]> {
        self.samples
            .values()
            .filter_map(|samples| {
                let last = *samples.range(..=now).next_back()?.1;
                if last.reset <= now || last.at < now.saturating_sub(1800) {
                    return None;
                }
                let mut first = last;
                for &older in samples
                    .range(now.saturating_sub(HISTORY_SECONDS)..last.at)
                    .rev()
                    .map(|(_, v)| v)
                {
                    if older.reset.abs_diff(last.reset) > RESET_JITTER_SECONDS
                        || older.reset <= last.at
                        || older.used > first.used
                        || first.at - older.at > 1800
                    {
                        break;
                    }
                    first = older;
                }
                (first.at < last.at).then_some([first, last])
            })
            .max_by_key(|[first, last]| (last.used > first.used, last.minutes))
    }

    pub fn status(&self, now: i64) -> Vec<Status> {
        self.samples
            .values()
            .filter_map(|history| {
                let reading = *history.range(..=now).next_back()?.1;
                let mut first = reading;
                for candidate in history.range(..=now).rev().map(|(_, r)| r) {
                    // Reset estimates can jitter by seconds even within one window.
                    if candidate.at < reading.at.saturating_sub(ALERT_SECONDS)
                        || candidate.reset.abs_diff(reading.reset) > RESET_JITTER_SECONDS
                        || candidate.reset <= reading.at
                        || candidate.used > first.used
                    {
                        break;
                    }
                    first = *candidate;
                }
                let rise_points = reading.used - first.used;
                let age_seconds = now.saturating_sub(reading.at);
                let expired = now >= reading.reset;
                let warning = if expired || age_seconds > MAX_AGE_SECONDS {
                    None
                } else {
                    self.thresholds
                        .warning(reading.minutes, reading.used, rise_points)
                };
                Some(Status {
                    reading,
                    age_seconds,
                    expired,
                    rise_points,
                    span_seconds: reading.at - first.at,
                    warning,
                })
            })
            .collect()
    }
}

#[derive(Debug, serde::Serialize)]
pub struct Forecast {
    pub daily_budget: Option<f64>,
    pub daily_rate: Option<f64>,
    pub runs_out: Option<i64>,
}

impl Meter {
    // Keep the latest reading per 15 minutes. This also makes shard merges
    // independent of the order in which files complete.
    fn record_week(&mut self, r: Reading) {
        let key = r.at.div_euclid(900);
        let old = self.weekly.entry(key).or_insert(r);
        if (r.at, r.used, r.reset) > (old.at, old.used, old.reset) {
            *old = r;
        }
        while self.weekly.len() > 673 {
            self.weekly.pop_first();
        }
    }

    pub fn forecast(&self, now: i64) -> Option<Forecast> {
        const DAY: i64 = 86400;
        let last = self.weekly.values().next_back()?;
        let left = 100. - last.used;
        let until = last.reset.saturating_sub(last.at);
        if last.at > now
            || now.saturating_sub(last.at) > 6 * 3600
            || last.reset <= now
            || until > 7 * DAY
            || left <= 0.
        {
            return None;
        }
        let mut result = Forecast {
            daily_budget: (until >= DAY).then_some(left * DAY as f64 / until as f64),
            daily_rate: None,
            runs_out: None,
        };
        let mut first = last;
        let mut count = 0;
        for r in self.weekly.values().rev() {
            if r.reset.abs_diff(last.reset) > RESET_JITTER_SECONDS
                || r.used > first.used
                || r.at < last.reset.saturating_sub(7 * DAY + 60)
            {
                break;
            }
            count += 1;
            first = r;
        }
        let span = last.at - first.at;
        let rise = last.used - first.used;
        if count >= 4 && span >= DAY && rise >= 2. {
            result.daily_rate = Some(rise * DAY as f64 / span as f64);
            let seconds = left * span as f64 / rise;
            if seconds < until as f64 {
                let end = last.at.saturating_add(seconds as i64);
                if end <= now {
                    return None;
                }
                result.runs_out = Some(end);
            }
        }
        Some(result)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn sample(at: i64, used: f64) -> Reading {
        Reading {
            minutes: 10080,
            at,
            used,
            reset: 3000,
        }
    }

    #[test]
    fn thresholds_and_freshness() {
        let mut meter = Meter::default();
        for (t, used, expected) in [
            (1, 12.0, None),
            (10, 17.0, Some("rapid usage")),
            (611, 18.0, None),
            (612, 90.0, Some("low allowance")),
            (613, 95.0, Some("critical")),
            (614, 100.0, Some("limit reached")),
        ] {
            meter.ingest(sample(t, used), t);
            assert_eq!(meter.status(t)[0].warning, expected);
        }
        assert_eq!(meter.status(735)[0].warning, None);
        assert!(meter.status(3000)[0].expired);
    }

    #[test]
    fn does_not_bridge_resets_or_drops() {
        let mut meter = Meter::default();
        meter.ingest(sample(1, 50.0), 1);
        meter.ingest(sample(2, 20.0), 2);
        meter.ingest(
            Reading {
                reset: 5000,
                ..sample(3, 40.0)
            },
            3,
        );
        assert_eq!(meter.status(3)[0].rise_points, 0.0);
    }

    #[test]
    fn duplicate_and_out_of_order_readings() {
        let mut meter = Meter::default();
        for t in [10, 15, 10, 15, 900] {
            meter.ingest(sample(t, t as f64), 15);
        }
        let rows = meter.status(15);
        assert_eq!(rows[0].rise_points, 5.0);
        assert_eq!(rows[0].span_seconds, 5);
    }

    #[test]
    fn memory_bounded_by_time_range() {
        let mut meter = Meter::default();
        for t in 1..2900 {
            meter.ingest(sample(t, 43.0), t);
        }
        assert_eq!(meter.samples[&10080].len(), 601);
    }
}

#[test]
fn weekly_pace_uses_elapsed_time_and_rejects_stale_or_changed_cycles() {
    let mut meter = Meter::default();
    let mut shard = Meter::default();
    let event = |at, used, reset| Reading {
        at,
        used,
        reset,
        minutes: 10080,
    };
    for (t, u) in [(86400, 30.), (43200, 18.), (0, 10.), (3600, 12.)] {
        shard.ingest(event(t, u, 604800), 90000);
    }
    meter.merge(shard);
    let f = meter.forecast(86400).unwrap();
    assert_eq!(f.daily_rate, Some(20.));
    assert_eq!(f.runs_out, Some(388800));
    assert!(meter.forecast(120000).is_none());
    meter.ingest(event(172800, 31., 604800), 172800);
    assert_eq!(meter.forecast(172800).unwrap().runs_out, None);
    meter.ingest(event(176400, 1., 604800), 176400);
    assert_eq!(meter.forecast(176400).unwrap().daily_rate, None);
    meter.ingest(event(180000, 20., 700000), 180000);
    assert_eq!(meter.forecast(180000).unwrap().daily_rate, None);
    assert!(meter.forecast(700000).is_none());
}

#[test]
fn local_comparison_stays_inside_one_fresh_window() {
    let mut meter = Meter::default();
    meter.enable_comparison();
    let r = |at, used, reset| Reading {
        at,
        used,
        reset,
        minutes: 10080,
    };
    for row in [
        r(900, 10., 9900),
        r(1200, 15., 10000),
        r(2600, 19., 10002),
        r(3900, 20., 10000),
    ] {
        meter.ingest(row, 4000);
    }
    let pair = meter.comparison(4000).unwrap();
    assert_eq!((pair[0].at, pair[1].at), (1200, 3900));
    assert_eq!(meter.status(4000)[0].rise_points, 0.);
    assert!(meter.comparison(5900).is_none());
    meter.ingest(r(3950, 5., 10000), 4000);
    assert!(meter.comparison(4000).is_none());
    meter.ingest(r(3960, 6., 15000), 4000);
    assert!(meter.comparison(4000).is_none());
    meter.ingest(r(6200, 9., 15000), 6200);
    assert!(meter.comparison(6200).is_none());
}
