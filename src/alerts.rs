use std::collections::BTreeMap;
use std::io;
use std::process::{Command, Stdio};
use std::time::{Duration, Instant};
use wtftokens::Status;

#[derive(Default)]
pub struct Alerts {
    // Keep the last fresh state through telemetry gaps.
    previous: BTreeMap<u32, (i64, Option<&'static str>)>,
    child: Option<(std::process::Child, Instant)>,
    pending: bool,
    bursts: Bursts,
}

#[derive(Default)]
pub(crate) struct Bursts {
    sent: BTreeMap<usize, Instant>,
}

impl Bursts {
    // Keep the latch while above threshold, and for five minutes after sending.
    pub(crate) fn check(&mut self, hot: &[usize], now: Instant) -> bool {
        !self.crossings(hot, now).is_empty()
    }

    pub(crate) fn crossings(&mut self, hot: &[usize], now: Instant) -> Vec<usize> {
        self.sent.retain(|id, at| {
            now.duration_since(*at) < Duration::from_secs(300) || hot.contains(id)
        });
        let mut changed = Vec::new();
        for &id in hot {
            if let std::collections::btree_map::Entry::Vacant(entry) = self.sent.entry(id) {
                entry.insert(now);
                changed.push(id);
            }
        }
        changed
    }
}

impl Alerts {
    fn changed(&mut self, row: &Status) -> bool {
        if row.expired || row.stale() {
            return false;
        }
        let r = row.reading;
        let old = self.previous.insert(r.minutes, (r.reset, row.warning));
        row.warning.is_some()
            && old.is_none_or(|(reset, warning)| reset <= r.at || warning != row.warning)
    }

    pub fn update(
        &mut self,
        rows: &[Status],
        sessions: &[wtftokens::sessions::Session],
    ) -> io::Result<()> {
        for row in rows {
            self.pending |= self.changed(row);
        }
        if let Some((child, started)) = &mut self.child {
            match child.try_wait()? {
                Some(status) => {
                    self.child = None;
                    if !status.success() {
                        return Err(io::Error::other("notification failed"));
                    }
                }
                None if started.elapsed() > Duration::from_secs(10) => {
                    child.kill()?;
                    child.wait()?;
                    self.child = None;
                    return Err(io::ErrorKind::TimedOut.into());
                }
                None => return Ok(()),
            }
        }
        let quota = std::mem::take(&mut self.pending)
            && rows
                .iter()
                .any(|row| row.warning.is_some() && !row.stale() && !row.expired);
        let hot: Vec<_> = sessions
            .iter()
            .filter(|s| s.high_usage)
            .map(|s| s.label)
            .collect();
        // Serialize helpers. Recheck session evidence on the next poll after a quota alert.
        if quota || self.bursts.check(&hot, Instant::now()) {
            let child = desktop_command(!quota)?
                .stdin(Stdio::null())
                .stdout(Stdio::null())
                .stderr(Stdio::null())
                .spawn()?;
            self.child = Some((child, Instant::now()));
        }
        Ok(())
    }
}

fn desktop_command(burst: bool) -> io::Result<Command> {
    let mut command;
    if cfg!(target_os = "macos") {
        command = Command::new("/usr/bin/osascript");
        if burst {
            command.args(["-e",r#"display notification "One chat used a lot of tokens in five minutes. Check wtftokens." with title "wtftokens · Session alert""#]);
        } else {
            command.args(["-e", r#"display notification "Check allowance and active sessions before continuing." with title "wtftokens · Usage warning""#]);
        }
    } else if cfg!(target_os = "linux") {
        command = Command::new("/usr/bin/notify-send");
        if burst {
            command.args([
                "wtftokens · Session alert",
                "One chat used a lot of tokens in five minutes. Check wtftokens.",
            ]);
        } else {
            command.args([
                "wtftokens · Usage warning",
                "Check allowance and active sessions before continuing.",
            ]);
        }
    } else {
        return Err(io::ErrorKind::Unsupported.into());
    }
    Ok(command)
}

#[cfg(test)]
mod tests {
    use super::*;
    use wtftokens::{Meter, Reading};

    #[test]
    fn gaps_and_jitter_do_not_repeat_alerts() {
        let mut alerts = Alerts::default();
        let mut meter = Meter::default();
        for (at, used, reset, expected) in [
            (1, 91., 500, true),
            (2, 91., 501, false),
            (3, 95., 500, true),
            (4, 96., 500, false),
            (5, 70., 500, false),
            (6, 95., 500, true),
            (501, 95., 1000, true),
        ] {
            meter.ingest(
                Reading {
                    at,
                    used,
                    reset,
                    minutes: 300,
                },
                at,
            );
            assert_eq!(alerts.changed(&meter.status(at)[0]), expected);
            assert!(!alerts.changed(&meter.status(at + 121)[0]));
        }
    }
}

#[test]
fn bursts_rearm_independently_after_cooling_down() {
    let mut b = Bursts::default();
    let t = Instant::now();
    assert!(b.check(&[1], t));
    assert!(!b.check(&[1], t));
    assert!(b.check(&[1, 2], t));
    assert!(!b.check(&[], t));
    assert!(!b.check(&[1], t + Duration::from_secs(299)));
    assert!(!b.check(&[1], t + Duration::from_secs(301)));
    assert!(b.check(&[1, 2], t + Duration::from_secs(302)));
}
