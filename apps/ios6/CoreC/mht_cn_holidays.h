#ifndef MHT_CN_HOLIDAYS_H
#define MHT_CN_HOLIDAYS_H

/* Gregorian YYYY-MM-DD (years 1..9999). Invalid dates return 0.
 * Outside the published calendars, Monday through Friday are workdays. */
int mht_is_cn_statutory_workday(int year, int month, int day);

#endif
