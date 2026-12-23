//! Mainland China statutory days, matching packages/core/src/domain/cnHolidays.ts.
use chrono::{Datelike, NaiveDate};

/// Month/day ranges are inclusive. Outside published years use Monday-Friday.
pub fn is_workday(day: NaiveDate) -> bool {
    let mmdd = day.month() * 100 + day.day();
    match (day.year(), mmdd) {
        // State Council notices 2024/12, 2025/7 and 2026/10 respectively.
        (2025, 101 | 128..=204 | 404..=406 | 501..=505 | 531..=602 | 1001..=1008) => false,
        (2025, 126 | 208 | 427 | 928 | 1011) => true,
        (
            2026,
            101..=103 | 215..=223 | 404..=406 | 501..=505 | 619..=621 | 925..=927 | 1001..=1007,
        ) => false,
        (2026, 104 | 214 | 228 | 509 | 920 | 1010) => true,
        (2027, 101..=103 | 205..=213 | 403..=405 | 501..=505 | 609 | 915 | 1001..=1007) => false,
        (2027, 131 | 214 | 508 | 926 | 1009) => true,
        _ => day.weekday().number_from_monday() <= 5,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn every_day_agrees_with_core_calendar() {
        let source = include_str!("../../../packages/core/src/domain/cnHolidays.ts");
        for year in 2025..=2027 {
            let section = source.split_once(&format!("{year}: {{")).unwrap().1;
            let (off, work) = section.split_once("makeupWorkdays: [").unwrap();
            let work = work.split_once(']').unwrap().0;
            for day in NaiveDate::from_ymd_opt(year, 1, 1)
                .unwrap()
                .iter_days()
                .take_while(|d| d.year() == year)
            {
                let iso = day.to_string();
                let expected = work.contains(&iso)
                    || (!off.contains(&iso) && day.weekday().number_from_monday() <= 5);
                assert_eq!(is_workday(day), expected, "{iso}");
            }
        }
        assert!(!is_workday("2028-01-01".parse().unwrap()));
        assert!(is_workday("2028-01-03".parse().unwrap()));
    }
}
