#include "mht_cn_holidays.h"

#include <stddef.h>

/* Inclusive YYYYMMDD ranges from packages/core/src/domain/cnHolidays.ts. */
static const struct { long first, last; } holidays[] = {
    {20250101, 20250101}, {20250128, 20250204}, {20250404, 20250406},
    {20250501, 20250505}, {20250531, 20250602}, {20251001, 20251008},
    {20260101, 20260103}, {20260215, 20260223}, {20260404, 20260406},
    {20260501, 20260505}, {20260619, 20260621}, {20260925, 20260927},
    {20261001, 20261007},
    {20270101, 20270103}, {20270205, 20270213}, {20270403, 20270405},
    {20270501, 20270505}, {20270609, 20270609}, {20270915, 20270915},
    {20271001, 20271007}
};

static const long makeup_workdays[] = {
    20250126, 20250208, 20250427, 20250928, 20251011,
    20260104, 20260214, 20260228, 20260509, 20260920, 20261010,
    20270131, 20270214, 20270508, 20270926, 20271009
};

int mht_is_cn_statutory_workday(int year, int month, int day)
{
    static const int lengths[] = {31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31};
    static const int offsets[] = {0, 3, 2, 5, 0, 3, 5, 1, 4, 6, 2, 4};
    if (year < 1 || year > 9999 || month < 1 || month > 12) return 0;
    int leap = year % 4 == 0 && (year % 100 != 0 || year % 400 == 0);
    if (day < 1 || day > lengths[month - 1] + (month == 2 && leap)) return 0;

    long date = year * 10000L + month * 100 + day;
    for (size_t i = 0; i < sizeof holidays / sizeof holidays[0]; ++i) {
        if (date >= holidays[i].first && date <= holidays[i].last) return 0;
    }
    for (size_t i = 0; i < sizeof makeup_workdays / sizeof makeup_workdays[0]; ++i) {
        if (date == makeup_workdays[i]) return 1;
    }

    /* Sakamoto's Gregorian weekday formula (Sunday = 0), independent of time_t. */
    int y = year - (month < 3);
    int weekday = (y + y / 4 - y / 100 + y / 400 + offsets[month - 1] + day) % 7;
    return weekday >= 1 && weekday <= 5;
}
