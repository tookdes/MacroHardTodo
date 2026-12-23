#include "../CoreC/mht_cn_holidays.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

enum { ORDINARY, HOLIDAY, MAKEUP };
static int calendar[3][13][32];

/* Read the two arrays per year, not unrelated festival and lunar constants. */
static int read_calendar(FILE *source)
{
    char line[1024];
    int kind = ORDINARY, counts[3] = {0};
    while (fgets(line, sizeof line, source)) {
        if (strstr(line, "const COMPILED_CALENDARS")) break;
        char *comment = strstr(line, "//");
        if (comment) *comment = '\0';
        if (strstr(line, "holidays: [")) kind = HOLIDAY;
        if (strstr(line, "makeupWorkdays: [")) kind = MAKEUP;
        if (kind == ORDINARY) continue;
        const char *p = line;
        while ((p = strchr(p, '"')) != NULL) {
            int y, m, d, consumed = 0;
            sscanf(p, "\"%4d-%2d-%2d\"%n", &y, &m, &d, &consumed);
            if (consumed != 12 || y < 2025 || y > 2027 || m < 1 || m > 12 ||
                d < 1 || d > 31 || calendar[y - 2025][m][d]) return 0;
            calendar[y - 2025][m][d] = kind;
            ++counts[kind];
            p += consumed;
        }
        if (strchr(line, ']')) kind = ORDINARY;
    }
    return !ferror(source) && kind == ORDINARY && counts[HOLIDAY] == 90 && counts[MAKEUP] == 16;
}

static void check(int year, int month, int day, int expected)
{
    int actual = mht_is_cn_statutory_workday(year, month, day);
    if (actual != expected) {
        fprintf(stderr, "%04d-%02d-%02d: expected %d, got %d\n", year, month, day, expected, actual);
        exit(EXIT_FAILURE);
    }
}

int main(int argc, char **argv)
{
    const char *path = argc > 1 ? argv[1] : "packages/core/src/domain/cnHolidays.ts";
    FILE *source = fopen(path, "r");
    if (!source) {
        perror(path);
        return EXIT_FAILURE;
    }
    int valid = read_calendar(source);
    fclose(source);
    if (!valid) {
        fprintf(stderr, "Unexpected holiday calendar in %s\n", path);
        return EXIT_FAILURE;
    }

    /* Walk every date, starting Monday 2024-01-01, including both fallback years. */
    int weekday = 0;
    for (int y = 2024; y <= 2028; ++y) {
        int lengths[] = {0, 31, y == 2024 || y == 2028 ? 29 : 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31};
        for (int m = 1; m <= 12; ++m) {
            for (int d = 1; d <= lengths[m]; ++d) {
                int kind = y >= 2025 && y <= 2027 ? calendar[y - 2025][m][d] : ORDINARY;
                check(y, m, d, kind == ORDINARY ? weekday < 5 : kind == MAKEUP);
                weekday = (weekday + 1) % 7;
            }
            check(y, m, lengths[m] + 1, 0);
        }
    }
    check(2000, 2, 29, 1);
    check(1900, 2, 29, 0);
    check(0, 1, 1, 0);
    check(10000, 1, 1, 0);
    check(2025, 0, 1, 0);
    check(2025, 13, 1, 0);
    check(2025, 1, 0, 0);
    puts("CN workdays: 2024-2028 parity and invalid dates passed");
    return EXIT_SUCCESS;
}
