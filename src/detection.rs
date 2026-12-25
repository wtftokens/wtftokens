#[derive(Clone, Copy, Debug)]
pub struct Thresholds {
    warn: u8,
    critical: u8,
    rapid: u8,
}

pub const DEFAULT_WARN: u8 = 90;
pub const DEFAULT_CRITICAL: u8 = 95;
pub const DEFAULT_RAPID: u8 = 5;

impl Default for Thresholds {
    fn default() -> Self {
        Self {
            warn: DEFAULT_WARN,
            critical: DEFAULT_CRITICAL,
            rapid: DEFAULT_RAPID,
        }
    }
}

impl Thresholds {
    pub fn new(warn: u8, critical: u8, rapid: u8) -> Result<Self, &'static str> {
        if warn == 0 || warn >= critical || critical >= 100 {
            return Err("expected 0 < warn-at < critical-at < 100");
        }
        if !(1..=100).contains(&rapid) {
            return Err("rapid-points must be between 1 and 100");
        }
        Ok(Self {
            warn,
            critical,
            rapid,
        })
    }

    pub(crate) fn warning(self, minutes: u32, used: f64, rise: f64) -> Option<&'static str> {
        if used >= 100.0 {
            Some("limit reached")
        } else if used >= f64::from(self.critical) {
            Some("critical")
        } else if used >= f64::from(self.warn) {
            Some("low allowance")
        } else if minutes == 10080 && rise + 100.0 * f64::EPSILON >= f64::from(self.rapid) {
            // Subtracting decimal percentage readings can round just below a threshold.
            Some("rapid usage")
        } else {
            None
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn custom_levels_preserve_priority_and_weekly_scope() {
        let rules = Thresholds::new(70, 80, 3).unwrap();
        assert_eq!(rules.warning(300, 50., 4.), None);
        assert_eq!(rules.warning(10080, 33.3, 33.3 - 30.3), Some("rapid usage"));
        assert_eq!(rules.warning(10080, 70., 4.), Some("low allowance"));
        assert_eq!(rules.warning(300, 80., 4.), Some("critical"));
        assert_eq!(rules.warning(300, 100., 4.), Some("limit reached"));
        for (warn, critical, rapid) in [
            (90, 90, 5),
            (0, 95, 5),
            (90, 100, 5),
            (90, 95, 0),
            (90, 95, 101),
        ] {
            assert!(Thresholds::new(warn, critical, rapid).is_err());
        }
    }
}
