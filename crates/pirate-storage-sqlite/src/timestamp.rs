use time::UtcDateTime;

/// Current UTC time in the RFC 3339 representation used by existing wallets.
pub fn now_rfc3339() -> String {
    format_timestamp(UtcDateTime::now())
}

fn format_timestamp(timestamp: UtcDateTime) -> String {
    // Preserve the explicit offset and groups of three fractional digits
    // used by Chrono. Some queries order these values as SQLite TEXT.
    let (hour, minute, second, nanos) = timestamp.as_hms_nano();
    let fraction = match nanos {
        0 => String::new(),
        n if n % 1_000_000 == 0 => format!(".{:03}", n / 1_000_000),
        n if n % 1_000 == 0 => format!(".{:06}", n / 1_000),
        n => format!(".{n:09}"),
    };
    format!(
        "{}T{hour:02}:{minute:02}:{second:02}{fraction}+00:00",
        timestamp.date()
    )
}

#[cfg(test)]
mod tests {
    use super::*;
    use time::{format_description::well_known::Rfc3339, OffsetDateTime};

    #[test]
    fn preserve_wallet_timestamp_precision() {
        for fraction in ["", ".010", ".000010", ".000000010"] {
            let expected = format!("2026-01-02T03:04:05{fraction}+00:00");
            let parsed = OffsetDateTime::parse(&expected, &Rfc3339).unwrap();
            assert_eq!(format_timestamp(parsed.to_utc()), expected);
        }
    }
}
