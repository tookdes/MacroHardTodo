#import "../MacroHardTodo/MHTDomain.h"
#import "../MacroHardTodo/MHTModels.h"
#include <stdio.h>
#include <stdlib.h>

// Keep the checks live under NS_BLOCK_ASSERTIONS and NDEBUG too.
#define Check(...) do { if (!(__VA_ARGS__)) { fprintf(stderr, "domain check failed at line %d: %s\n", __LINE__, #__VA_ARGS__); abort(); } } while (0)
static NSString *const Today = @"2026-02-13";

static NSArray *IDs(NSDictionary *db, NSString *view, NSString *query) {
    return [[MHTDomain tasksForView:view database:db query:query today:Today] valueForKey:@"id"];
}

static void Views(NSDictionary *fixture) {
    Check([[MHTDomain sidebar:fixture] isEqual:@[@{@"kind":@"group", @"id":@"group-1", @"listIds":@[@"list-1"]}]]);
    Check([IDs(fixture, @"list:list-1", @"zhuanzhu hd FILE.txt 备忘") isEqual:@[@"rich-1"]]);
    Check([IDs(fixture, @"important", @"") isEqual:@[@"rich-1"]]);
    Check([IDs(fixture, @"all", @"日程") count] == 0);
    NSMutableDictionary *db = MHTMutableCopy(@{@"settings":@{@"sortBy":@{}, @"language":@"en"},
        @"groups":@[@{@"id":@"g"}, @{@"id":@"gone", @"deletedAt":@1}],
        @"lists":@[@{@"id":@"list_default"}, @{@"id":@"x", @"groupId":@"gone"},
                   @{@"id":@"b", @"groupId":@"g", @"order":@2}, @{@"id":@"a", @"groupId":@"g", @"order":@1}],
        @"tasks":@[
            @{@"id":@"a", @"title":@"Item 10", @"order":@1, @"createdAt":@3, @"myDay":Today, @"dueDate":Today},
            @{@"id":@"b", @"title":@"Item 2", @"order":@2, @"createdAt":@1, @"dueDate":Today, @"dueTime":@"10:00"},
            @{@"id":@"c", @"title":@"Review", @"order":@3, @"createdAt":@2, @"importance":@"high", @"dueDate":@"2026-02-12",
              @"tags":@[@"Work"], @"notes":@"Design", @"steps":@[@{@"title":@"old", @"deletedAt":@1}], @"attachments":@[@{@"name":@"gone", @"deletedAt":@1}]},
            @{@"id":@"e", @"kind":@"event", @"startDate":@"2026-02-12", @"dueDate":@"2026-02-14"},
            @{@"id":@"d", @"completed":@YES, @"completedAt":@1}, @{@"id":@"f", @"completed":@YES, @"completedAt":@2},
            @{@"id":@"deleted", @"deletedAt":@1, @"importance":@"high"}
        ]});
    Check([[MHTDomain sidebar:db][0][@"id"] isEqual:@"x"]);
    db[@"groups"][0][@"sidebarOrder"] = @1;
    Check([[MHTDomain sidebar:db][0][@"listIds"] isEqual:@[@"a", @"b"]]);
    Check([IDs(db, @"myday", nil) isEqual:@[@"e", @"a", @"b"]]);
    Check([IDs(db, @"tomorrow", nil) isEqual:@[@"e"]]);
    Check([IDs(db, @"planned", nil) isEqual:@[@"c", @"a", @"b"]]);
    Check([IDs(db, @"calendar", nil) isEqual:@[@"e", @"c", @"a", @"b"]]);
    Check([IDs(db, @"completed", nil) isEqual:@[@"f", @"d"]]);
    Check([IDs(db, @"all", @"  work\tDESIGN rev ") isEqual:@[@"c"]]);
    Check(!IDs(db, @"all", @"old").count && !IDs(db, @"all", @"gone").count);
    db[@"settings"][@"eventsEnabled"] = @NO;
    db[@"settings"][@"showDueTodayInMyDay"] = @NO;
    db[@"settings"][@"showOverdueInMyDay"] = @YES;
    Check([IDs(db, @"smart:myday", nil) isEqual:@[@"a", @"c"]]);
    NSDictionary *orders = @{@"manual":@"abc", @"added":@"bca", @"due":@"cba", @"importance":@"cab", @"alpha":@"bac"};
    for (NSString *sort in orders) {
        db[@"settings"][@"sortBy"][@"smart:all"] = sort;
        Check([[IDs(db, @"all", nil) componentsJoinedByString:@""] isEqual:orders[sort]]);
    }
    NSDictionary *groups = @{@"2026-02-12":@"overdue", Today:@"today", @"2026-02-14":@"tomorrow", @"2026-02-15":@"later", @"2026-03-01":@"later"};
    for (NSString *date in groups) Check([[MHTDomain plannedGroup:@{@"dueDate":date} today:Today] isEqual:groups[date]]);
    Check([[MHTDomain plannedGroup:db[@"tasks"][3] today:Today] isEqual:@"today"]);
}

static void QuickAndRollover(void) {
    NSMutableDictionary *db = MHTNewDatabase();
    NSMutableDictionary *task = [MHTDomain createTask:@" C#  !重要 明天 #同步 #同步 #A https://a/#b " view:@"myday" database:db today:Today];
    Check([task[@"title"] isEqual:@"C# https://a/#b"] && [task[@"tags"] isEqual:@[@"同步", @"A"]]);
    Check([task[@"myDay"] isEqual:Today] && [task[@"dueDate"] isEqual:@"2026-02-14"] && [task[@"importance"] isEqual:@"high"]);
    Check(![db[@"tasks"] count] && [task[@"listId"] isEqual:@"list_default"]);
    [db[@"tasks"] addObject:task];
    db[@"settings"][@"language"] = @"zh-CN";
    Check([IDs(db, @"all", @"任务 Tasks") isEqual:@[task[@"id"]]]);
    Check([[MHTDomain createTask:@"Test 今天" view:@"tomorrow" database:db today:Today][@"order"] isEqual:@(-1)]);
    db[@"settings"][@"addTasksOnTop"] = @NO;
    NSDictionary *planned = [MHTDomain createTask:@"Plan" view:@"planned" database:db today:Today];
    Check([planned[@"order"] isEqual:@1] && [planned[@"dueDate"] isEqual:Today]);
    Check(![MHTDomain createTask:@"!IMPORTANT today #only" view:@"all" database:db today:Today]);
    Check(![MHTDomain createTask:@"Task" view:@"list:deleted" database:db today:Today]);
    db[@"tasks"] = MHTMutableCopy(@[@{@"id":@"old", @"myDay":@"2026-02-08"},
        @{@"id":@"carry", @"myDay":@"2026-02-09", @"updatedAt":@9000000000000LL, @"extra":@2, @"order":@2},
        @{@"id":@"due", @"myDay":@"2026-02-10", @"dueDate":Today}, @{@"id":@"first", @"myDay":@"2026-02-12"},
        @{@"id":@"done", @"completed":@YES, @"myDay":@"2026-02-12"}, @{@"id":@"event", @"kind":@"event", @"myDay":@"2026-02-12"}]);
    db[@"settings"][@"myDayRolloverWatermark"] = @"2026-02-09";
    Check(![MHTDomain pendingRollover:db today:Today].count);
    db[@"settings"][@"myDayRollover"] = @"prompt";
    Check([[MHTDomain pendingRollover:db today:Today] isEqual:@[@"first", @"carry"]]);
    NSMutableDictionary *dismiss = MHTMutableCopy(db);
    [MHTDomain applyRollover:dismiss today:Today accept:NO];
    Check([dismiss[@"tasks"] isEqual:db[@"tasks"]] && ![MHTDomain pendingRollover:dismiss today:Today].count);
    db[@"settings"][@"myDayRollover"] = @"auto";
    [MHTDomain applyRollover:db today:Today accept:YES];
    [MHTDomain applyRollover:db today:Today accept:YES];
    NSDictionary *carry = db[@"tasks"][1];
    Check([carry[@"myDay"] isEqual:Today] && [carry[@"updatedBy"] isEqual:db[@"deviceId"]] && [carry[@"extra"] isEqual:@2]);
    Check([carry[@"updatedAt"] isEqual:@9000000000001LL] && [db[@"settings"][@"myDayRolloverWatermark"] isEqual:Today]);
}

// Core toggleImportance: newly starred tasks move ahead of live siblings in the same list.
static void Starring(void) {
    NSMutableDictionary *db = MHTMutableCopy(@{@"settings":@{}, @"tasks":@[
        @{@"id":@"a", @"listId":@"l", @"order":@2}, @{@"id":@"b", @"listId":@"l", @"order":@0.5},
        @{@"id":@"c", @"listId":@"l", @"order":@1}, @{@"id":@"gone", @"listId":@"l", @"order":@(-9), @"deletedAt":@1},
        @{@"id":@"other", @"listId":@"m", @"order":@(-5)}]});
    NSMutableDictionary *a = db[@"tasks"][0], *b = db[@"tasks"][1], *c = db[@"tasks"][2];
    [MHTDomain setTask:a starred:YES database:db];
    Check([a[@"importance"] isEqual:@"high"] && [a[@"order"] isEqual:@(-0.5)]);
    [MHTDomain setTask:a starred:YES database:db];
    [MHTDomain setTask:a starred:NO database:db];
    Check([a[@"importance"] isEqual:@"normal"] && [a[@"order"] isEqual:@(-0.5)]);
    [MHTDomain setTask:b starred:YES database:db];
    Check([b[@"order"] isEqual:@(-1.5)]);
    db[@"settings"][@"moveStarredToTop"] = @NO;
    [MHTDomain setTask:c starred:YES database:db];
    Check([c[@"importance"] isEqual:@"high"] && [c[@"order"] isEqual:@1]);
}

static NSString *Next(NSString *due, NSDictionary *rule) {
    return [MHTDomain buildNextTask:@{@"id":@"t", @"dueDate":due, @"recurrence":rule} database:@{@"deviceId":@"dev"} today:Today][@"dueDate"];
}

static void Recurrence(void) {
    Check([Next(Today, @{@"freq":@"daily", @"interval":@2.9, @"endDate":@"2026-02-15"}) isEqual:@"2026-02-15"]);
    Check([Next(Today, @{@"freq":@"weekly", @"interval":@2}) isEqual:@"2026-02-27"]);
    NSDictionary *week = @{@"freq":@"weekly", @"interval":@2, @"byWeekday":@[@1, @3]};
    Check([Next(Today, week) isEqual:@"2026-02-23"] && [Next(@"2026-02-09", week) isEqual:@"2026-02-11"]);
    Check([Next(@"2024-01-31", @{@"freq":@"monthly"}) isEqual:@"2024-02-29"]);
    Check([Next(@"2024-02-29", @{@"freq":@"monthly", @"anchorDay":@31}) isEqual:@"2024-03-31"]);
    Check([Next(@"2024-02-29", @{@"freq":@"yearly"}) isEqual:@"2025-02-28"]);
    Check([Next(@"2027-04-01", @{@"freq":@"yearly", @"anchorMonth":@1, @"anchorDay":@29}) isEqual:@"2028-02-29"]);
    Check([Next(Today, @{@"freq":@"cn_workday"}) isEqual:@"2026-02-14"]);
    Check([Next(Today, @{@"freq":@"cn_workday", @"interval":@2}) isEqual:@"2026-02-24"]);
    Check(!Next(Today, @{@"freq":@"daily", @"totalOccurrences":@1}));
    Check(!Next(Today, @{@"freq":@"daily", @"endDate":Today}));
    Check(!Next(Today, @{@"freq":@"weekly", @"byWeekday":@[@9]}));
    Check(!Next(@"2026-02-29", @{@"freq":@"daily"}));
    Check(!Next(Today, @{@"freq":@"future"}));
}

// UTC fixture instants for 2026-02-10 11:00:33.123 and the shifted occurrence.
static void Reminders(void) {
    NSNumber *old = @1770721233123LL, *shifted = @1771066833123LL;
    NSDictionary *task = @{@"id":@"t", @"seriesId":@"s", @"startDate":@"2026-02-10", @"startTime":@"10:00", @"dueDate":@"2026-02-12",
        @"completed":@YES, @"completedAt":@1, @"timeblock":@{}, @"sourceId":@"src", @"myDay":Today, @"extra":[NSNull null],
        @"attachments":@[@{@"id":@"a", @"extra":@42}, @{@"id":@"removed-file", @"deletedAt":@1}],
        @"steps":@[@{@"id":@"removed-step", @"deletedAt":@1}, @{@"id":@"old", @"completed":@YES, @"extra":@7}],
        @"recurrence":@{@"freq":@"daily", @"occurrenceIndex":@2, @"basis":@"completion", @"extra":@YES},
        @"reminders":@[@{@"kind":@"absolute", @"at":old, @"extra":@YES}, @{@"kind":@"dayOffset", @"days":@(-1), @"time":@"08:00"},
            @{@"kind":@"offset", @"minutes":@(-15)}, @{@"kind":@"offset", @"minutes":@(-15)}]};
    NSMutableDictionary *db = MHTNewDatabase();
    NSMutableDictionary *next = [MHTDomain buildNextTask:task database:db today:Today];
    Check([next[@"startDate"] isEqual:@"2026-02-14"] && [next[@"dueDate"] isEqual:@"2026-02-16"]);
    Check([next[@"occurrenceKey"] isEqual:@"s:2026-02-14"] && [next[@"recurrence"][@"occurrenceIndex"] isEqual:@3]);
    Check(![next[@"id"] isEqual:@"t"] && !next[@"completedAt"] && !next[@"sourceId"] && !next[@"timeblock"]);
    Check([next[@"completed"] isEqual:@NO] && [next[@"myDay"] isEqual:[NSNull null]] && [next[@"extra"] isEqual:[NSNull null]]);
    Check([next[@"steps"][0][@"extra"] isEqual:@7] && [next[@"steps"][0][@"completed"] isEqual:@NO] && ![next[@"steps"][0][@"id"] isEqual:@"old"]);
    Check([next[@"steps"] count] == 1 && [task[@"steps"][0][@"deletedAt"] isEqual:@1]);
    Check([next[@"attachments"] isEqual:@[task[@"attachments"][0]]] && next[@"attachments"][0] != task[@"attachments"][0]);
    Check([task[@"attachments"][1][@"deletedAt"] isEqual:@1]);
    Check([next[@"reminders"][0][@"extra"] isEqual:@YES] && [task[@"reminders"][0][@"at"] isEqual:old]);
    NSArray *times = @[@1770969600000LL, @1771062300000LL, shifted];
    Check([[MHTDomain reminderTimes:next] isEqual:times]);
    NSNumber *primary = times[0];
    for (NSNumber *time in times) if ([time compare:next[@"createdAt"]] == NSOrderedDescending) { primary = time; break; }
    Check([next[@"reminderAt"] isEqual:primary]);
    [db[@"tasks"] addObject:next];
    Check(![MHTDomain buildNextTask:task database:db today:Today]);
    next[@"deletedAt"] = @1;
    Check([MHTDomain buildNextTask:task database:db today:Today]);
    NSMutableDictionary *legacy = [@{@"id":@"legacy", @"dueDate":@"2026-02-10", @"reminderAt":old, @"recurrence":@{@"freq":@"daily"}} mutableCopy];
    Check([[MHTDomain reminderTimes:legacy] isEqual:@[old]]);
    Check([[MHTDomain buildNextTask:legacy database:db today:Today][@"reminderAt"] isEqual:@1770807600000LL]);
    legacy[@"kind"] = @"event";
    Check(![MHTDomain buildNextTask:legacy database:db today:Today]);
    Check(![MHTDomain reminderTimes:@{@"reminders":@[@{@"kind":@"unknown"}], @"reminderAt":old}].count);
    Check([[MHTDomain reminderTimes:@{@"dueDate":Today, @"isAllDay":@YES, @"dueTime":@"11:00", @"reminders":@[@{@"kind":@"offset", @"minutes":@0}]}] isEqual:@[@1770973200000LL]]);
}

void MHTTestDomain(NSDictionary *fixture) {
    NSTimeZone *saved = [NSTimeZone defaultTimeZone];
    @try {
        [NSTimeZone setDefaultTimeZone:[NSTimeZone timeZoneForSecondsFromGMT:0]];
        Views(fixture);
        QuickAndRollover();
        Starring();
        Recurrence();
        Reminders();
        [NSTimeZone setDefaultTimeZone:[NSTimeZone timeZoneWithName:@"America/New_York"]];
        // March 8 switches to EDT. Day offsets preserve wall time, not elapsed hours.
        NSDictionary *task = @{@"dueDate":@"2026-03-08", @"reminders":@[@{@"kind":@"dayOffset", @"days":@(-1), @"time":@"09:00"}, @{@"kind":@"offset", @"minutes":@0}]};
        NSArray *times = [MHTDomain reminderTimes:task];
        Check([times[1] longLongValue] - [times[0] longLongValue] == 23 * 3600000);
        Check([[MHTDomain plannedGroup:@{@"reminderAt":times[0]} today:@"2026-03-08"] isEqual:@"overdue"]);
    } @finally {
        [NSTimeZone setDefaultTimeZone:saved];
    }
}
