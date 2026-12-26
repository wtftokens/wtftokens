//! Consecutive command failures are a diagnostic signal, never proof of a runaway.
const RETRY_WINDOW_MS: i64 = 120_000;
#[derive(Clone, Copy, PartialEq, Eq)]
pub(crate) struct Attempt {
    pub at: i64,
    pub turn: u64,
    pub signature: Option<u64>,
    pub failed: Option<bool>,
}

pub(crate) fn loops<'a>(
    period: Option<&std::ops::Range<i64>>,
    attempts: impl Iterator<Item = &'a Attempt>,
) -> (usize, Option<(u64, i64)>) {
    let mut commands: Vec<_> = attempts.collect();
    commands.sort_by_key(|a| a.at);
    let mut run = Vec::new();
    let mut count = 0;
    let mut warning = None;
    let mut previous: Option<&Attempt> = None;
    for (index, cmd) in commands.iter().copied().enumerate() {
        // Equal timestamps provide no safe ordering for consecutive retries.
        if commands
            .get(index + 1)
            .is_some_and(|next| next.at == cmd.at)
            || previous.is_some_and(|p| p.at == cmd.at)
        {
            run.clear();
            warning = None;
            previous = Some(cmd);
            continue;
        }
        if previous.is_some_and(|p| p.turn != cmd.turn || p.signature != cmd.signature) {
            run.clear();
        }
        previous = Some(cmd);
        if cmd.signature.is_none() || cmd.failed != Some(true) {
            run.clear();
        } else {
            run.push(cmd.at);
        }
        let n = run.len();
        if n >= 3 && cmd.at - run[n - 3] <= RETRY_WINDOW_MS {
            if (warning.is_none() || n == 3)
                && period.is_none_or(|p| p.contains(&cmd.at.div_euclid(1000)))
            {
                count += 1;
            }
            warning = Some((cmd.turn, cmd.at));
        } else {
            warning = None;
        }
    }
    (count, warning)
}
