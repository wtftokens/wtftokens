use crate::Thresholds;
use std::collections::BTreeMap;

#[cfg_attr(feature = "cli", derive(serde::Serialize))]
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Reading {
    pub at: i64,
    pub minutes: u32,
    pub used: f64,
    pub reset: i64,
}

#[derive(Default)]
pub struct Meter {
    thresholds: Thresholds,
    // One sample per second, bounded by the ten-minute alert horizon.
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

const HISTORY_SECONDS: i64 = 600;
const RESET_JITTER_SECONDS: u64 = 60;

impl Status {
    pub fn stale(&self) -> bool {
        self.age_seconds > MAX_AGE_SECONDS
    }
}
const MAX_AGE_SECONDS: i64 = 120;

impl Meter {
    pub fn with_thresholds(thresholds: Thresholds) -> Self {
        Self {
            thresholds,
            ..Self::default()
        }
    }

    // Each shard already validated event times. Its last ten minutes contain
    // every sample that could survive the combined history cutoff.
    pub(crate) fn merge(&mut self, other: Self) {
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
        let history = self.samples.entry(reading.minutes).or_default();
        let entry = history.entry(reading.at).or_insert(reading);
        if (reading.used, reading.reset) > (entry.used, entry.reset) {
            *entry = reading;
        }
        if let Some((&latest, _)) = history.last_key_value() {
            while history
                .first_key_value()
                .is_some_and(|(&t, _)| t < latest.saturating_sub(HISTORY_SECONDS))
            {
                history.pop_first();
            }
        }
    }

    pub fn status(&self, now: i64) -> Vec<Status> {
        self.samples
            .values()
            .filter_map(|history| {
                let reading = *history.range(..=now).next_back()?.1;
                let mut first = reading;
                for candidate in history.range(..=now).rev().map(|(_, r)| r) {
                    // Reset estimates can jitter by seconds even within one window.
                    if candidate.reset.abs_diff(reading.reset) > RESET_JITTER_SECONDS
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
