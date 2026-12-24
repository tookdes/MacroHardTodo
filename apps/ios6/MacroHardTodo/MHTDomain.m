#import "MHTDomain.h"
#import "MHTModels.h"
#import "../CoreC/mht_cn_holidays.h"
#include <limits.h>
#include <math.h>

// Optional JSON properties may contain explicit null, including in older snapshots.
static NSString *Text(id x) { return [x isKindOfClass:[NSString class]] ? x : nil; }
static NSNumber *Number(id x) { return [x isKindOfClass:[NSNumber class]] && isfinite([x doubleValue]) ? x : nil; }
static NSDictionary *Dict(id x) { return [x isKindOfClass:[NSDictionary class]] ? x : nil; }
static NSArray *Array(id x) { return [x isKindOfClass:[NSArray class]] ? x : nil; }
static BOOL Live(NSDictionary *x) { return Dict(x) && !Number(x[@"deletedAt"]).doubleValue; }
static BOOL Event(NSDictionary *t) { return [t[@"kind"] isEqual:@"event"]; }
static BOOL Done(NSDictionary *t) { return Number(t[@"completed"]).boolValue; }
static BOOL Star(NSDictionary *t) { return [t[@"importance"] isEqual:@"high"]; }
static NSComparisonResult Compare(id a, id b) { return [(Number(a) ?: @0) compare:(Number(b) ?: @0)]; }
static NSComparisonResult Order(NSDictionary *a, NSDictionary *b) { return Compare(a[@"order"], b[@"order"]); }
static NSString *ViewName(NSString *v) { return [v hasPrefix:@"smart:"] ? [v substringFromIndex:6] : v; }
static NSArray *Words(NSString *s) {
    return [s componentsSeparatedByCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
}

// Never add 86400 seconds for a calendar day. Use noon for date-only arithmetic.
static NSCalendar *Calendar(void) {
    NSCalendar *cal = [[NSCalendar alloc] initWithCalendarIdentifier:NSGregorianCalendar];
    cal.timeZone = [NSTimeZone defaultTimeZone];
    return cal;
}
static const NSUInteger YMD = NSYearCalendarUnit | NSMonthCalendarUnit | NSDayCalendarUnit;
static NSString *ISO(NSCalendar *cal, NSDate *date) {
    if (!date) return nil;
    NSDateComponents *c = [cal components:YMD | NSEraCalendarUnit fromDate:date];
    if (c.era != 1 || c.year > 9999) return nil;
    return [NSString stringWithFormat:@"%04ld-%02ld-%02ld", (long)c.year, (long)c.month, (long)c.day];
}
static NSDate *Date(NSCalendar *cal, id value) {
    NSString *s = Text(value);
    if (s.length != 10) return nil;
    NSDateComponents *c = [[NSDateComponents alloc] init];
    c.year = [s substringToIndex:4].integerValue;
    c.month = [s substringWithRange:NSMakeRange(5, 2)].integerValue;
    c.day = [s substringFromIndex:8].integerValue;
    c.hour = 12;
    if (c.year < 1 || c.month < 1 || c.month > 12 || c.day < 1 || c.day > 31) return nil;
    NSDate *d = [cal dateFromComponents:c];
    return [ISO(cal, d) isEqual:s] ? d : nil;
}
static NSDate *AddDays(NSCalendar *cal, NSDate *date, NSInteger days) {
    if (!date || days < -3660000 || days > 3660000) return nil;
    NSDateComponents *delta = [[NSDateComponents alloc] init];
    delta.day = days;
    return [cal dateByAddingComponents:delta toDate:date options:0];
}
static NSInteger Days(NSCalendar *cal, NSDate *a, NSDate *b) {
    return [cal components:NSDayCalendarUnit fromDate:a toDate:b options:0].day;
}
static NSDate *Instant(NSNumber *stamp) {
    return stamp ? [NSDate dateWithTimeIntervalSince1970:stamp.doubleValue / 1000.0] : nil;
}
static NSNumber *Stamp(NSDate *date) {
    return date ? @(llround(date.timeIntervalSince1970 * 1000.0)) : nil;
}
static NSDate *AtTime(NSCalendar *cal, NSDate *day, NSString *time) {
    if (!day || time.length != 5 || [time characterAtIndex:2] != ':') return nil;
    NSDateComponents *c = [cal components:YMD fromDate:day];
    c.hour = [time substringToIndex:2].integerValue;
    c.minute = [time substringFromIndex:3].integerValue;
    if (c.hour > 23 || c.minute > 59 || c.hour < 0 || c.minute < 0 ||
        ![time isEqual:[NSString stringWithFormat:@"%02ld:%02ld", (long)c.hour, (long)c.minute]]) return nil;
    return [cal dateFromComponents:c];
}

static BOOL ActiveOn(NSDictionary *task, NSString *day) {
    NSString *start = Text(task[@"startDate"]), *end = Text(task[@"dueDate"]);
    if (!start.length) return [end isEqual:day];
    if (!end.length) return [start isEqual:day];
    return [start compare:day] != NSOrderedDescending && [end compare:day] != NSOrderedAscending;
}
static BOOL InDay(NSDictionary *task, NSDictionary *settings, NSString *day, BOOL myDay) {
    if (Event(task)) return ![settings[@"eventsEnabled"] isEqual:@NO] && ActiveOn(task, day);
    NSString *due = Text(task[@"dueDate"]);
    return [task[@"myDay"] isEqual:day] ||
        (![settings[@"showDueTodayInMyDay"] isEqual:@NO] && ActiveOn(task, day)) ||
        (myDay && Number(settings[@"showOverdueInMyDay"]).boolValue && !Done(task) &&
         due.length && [due compare:day] == NSOrderedAscending);
}
static BOOL Visible(NSDictionary *t, NSDictionary *settings, NSString *view, NSString *day) {
    if (Done(t) != [view isEqual:@"completed"]) return NO;
    if ([view isEqual:@"myday"] || [view isEqual:@"tomorrow"])
        return InDay(t, settings, day, [view isEqual:@"myday"]);
    if ([view isEqual:@"calendar"]) {
        if (Event(t)) return ![settings[@"eventsEnabled"] isEqual:@NO];
        if (Text(t[@"startDate"]).length) return YES;
        view = @"planned";
    }
    if (Event(t)) return NO;
    if ([view isEqual:@"important"]) return Star(t);
    if ([view isEqual:@"planned"]) return Text(t[@"dueDate"]).length || Number(t[@"reminderAt"]).doubleValue || Array(t[@"reminders"]).count;
    if ([view isEqual:@"all"] || [view isEqual:@"completed"]) return YES;
    return [t[@"listId"] isEqual:([view hasPrefix:@"list:"] ? [view substringFromIndex:5] : view)];
}
// Keep next-five-days ahead of later dates even though the phone combines both sections.
static NSInteger Bucket(NSCalendar *cal, NSDictionary *task, NSString *today, NSDate *day) {
    if (!day) return 4;
    NSDate *due = Date(cal, task[@"dueDate"]);
    if (!Event(task) && [due compare:day] == NSOrderedAscending) return 0;
    if (ActiveOn(task, today)) return 1;
    NSDate *effective = Date(cal, task[@"startDate"]) ?: due;
    if (!effective) effective = Date(cal, ISO(cal, Instant(Number(task[@"reminderAt"]))));
    if (!effective) return 4;
    NSInteger delta = Days(cal, day, effective);
    if (delta < 0 && !Event(task)) return 0;
    return delta <= 0 ? 1 : delta == 1 ? 2 : delta <= 6 ? 3 : 4;
}
static NSString *SortDate(NSDictionary *t) { return Text(t[@"startDate"]) ?: Text(t[@"dueDate"]) ?: @"9999-99-99"; }
static NSString *SortTime(NSDictionary *t) {
    if (Number(t[@"isAllDay"]).boolValue) return @"99:99";
    return Text(t[@"startTime"]) ?: Text(t[@"dueTime"]) ?: @"99:99";
}

// Mandarin-Latin is available through Core Foundation on iOS 6. Match only at
// syllable boundaries; never join initials across punctuation or Latin text.
static BOOL Pinyin(NSString *s, NSString *token) {
    if ([s canBeConvertedToEncoding:NSASCIIStringEncoding]) return NO;
    if ([token rangeOfCharacterFromSet:[[NSCharacterSet characterSetWithCharactersInString:@"abcdefghijklmnopqrstuvwxyz"] invertedSet]].location != NSNotFound) return NO;
    for (NSUInteger i = 0; i < s.length;) {
        NSUInteger start = i;
        while (i < s.length && [s characterAtIndex:i] >= 0x3400 && [s characterAtIndex:i] <= 0x9fff) i++;
        if (start == i) { i++; continue; }
        NSMutableString *run = [[s substringWithRange:NSMakeRange(start, i - start)] mutableCopy];
        CFStringTransform((__bridge CFMutableStringRef)run, NULL, kCFStringTransformMandarinLatin, false);
        CFStringTransform((__bridge CFMutableStringRef)run, NULL, kCFStringTransformStripCombiningMarks, false);
        NSMutableString *full = [NSMutableString string], *initials = [NSMutableString string];
        NSMutableIndexSet *starts = [NSMutableIndexSet indexSet];
        for (NSString *word in Words(run.lowercaseString)) {
            if (!word.length) continue;
            [starts addIndex:full.length];
            [full appendString:word];
            [initials appendString:[word substringToIndex:1]];
        }
        if ([initials rangeOfString:token].location != NSNotFound) return YES;
        for (NSUInteger j = starts.firstIndex; j != NSNotFound; j = [starts indexGreaterThanIndex:j]) {
            if ([full rangeOfString:token options:NSAnchoredSearch range:NSMakeRange(j, full.length - j)].location != NSNotFound) return YES;
        }
    }
    return NO;
}
static BOOL Matches(NSDictionary *t, NSArray *tokens, NSString *list) {
    if (!tokens.count) return YES;
    NSMutableArray *fields = [NSMutableArray arrayWithArray:@[Text(t[@"title"]) ?: @"", Text(t[@"notes"]) ?: @"", list ?: @""]];
    for (id tag in Array(t[@"tags"])) if (Text(tag)) [fields addObject:tag];
    for (NSDictionary *s in Array(t[@"steps"])) if (Live(s) && Text(s[@"title"])) [fields addObject:s[@"title"]];
    for (NSDictionary *a in Array(t[@"attachments"])) if (Live(a) && Text(a[@"name"])) [fields addObject:a[@"name"]];
    for (NSString *token in tokens) {
        BOOL found = NO;
        for (NSString *field in fields) {
            if ([field rangeOfString:token options:NSCaseInsensitiveSearch].location != NSNotFound || Pinyin(field, token)) {
                found = YES;
                break;
            }
        }
        if (!found) return NO;
    }
    return YES;
}

static BOOL CanRoll(NSDictionary *settings, NSString *today) {
    NSString *mode = Text(settings[@"myDayRollover"]);
    NSString *mark = Text(settings[@"myDayRolloverWatermark"]) ?: @"";
    return ([mode isEqual:@"prompt"] || [mode isEqual:@"auto"]) && Date(Calendar(), today) && [mark compare:today] == NSOrderedAscending;
}

static NSDate *NextDate(NSCalendar *cal, NSDate *start, NSDictionary *rule) {
    if (!start || !rule) return nil;
    double raw = floor(Number(rule[@"interval"]).doubleValue);
    if (raw > 3660000) return nil;
    NSInteger interval = (NSInteger)MAX(1.0, raw);
    NSString *freq = Text(rule[@"freq"]);
    NSDate *next = nil;
    if ([freq isEqual:@"daily"]) {
        next = AddDays(cal, start, interval);
    } else if ([freq isEqual:@"weekly"]) {
        // Week zero starts on Sunday, regardless of the display preference.
        NSInteger weekday = [cal components:NSWeekdayCalendarUnit fromDate:start].weekday - 1;
        NSArray *days = Array(rule[@"byWeekday"]);
        if (!days.count) days = @[@(weekday)];
        for (NSInteger i = 1; i <= MIN(interval * 371, 3660); i++) {
            NSInteger offset = weekday + i;
            if ((offset / 7) % interval == 0 && [days containsObject:@(offset % 7)]) {
                next = AddDays(cal, start, i);
                break;
            }
        }
    } else if ([freq isEqual:@"monthly"] || [freq isEqual:@"yearly"]) {
        NSDateComponents *c = [cal components:YMD fromDate:start];
        NSInteger day = (Number(rule[@"anchorDay"]) ?: @(c.day)).integerValue;
        NSInteger month = c.month - 1;
        if ([freq isEqual:@"yearly"]) {
            c.year += interval;
            month = (Number(rule[@"anchorMonth"]) ?: @(month)).integerValue;
            if (month < 0 || month > 11) return nil;
        } else {
            month += interval;
            c.year += month / 12;
        }
        if (c.year > 9999) return nil;
        c.month = month % 12 + 1;
        c.day = 1;
        c.hour = 12;
        NSInteger last = [cal rangeOfUnit:NSDayCalendarUnit inUnit:NSMonthCalendarUnit forDate:[cal dateFromComponents:c]].length;
        c.day = MAX(1, MIN(day, last));
        next = [cal dateFromComponents:c];
    } else if ([freq isEqual:@"cn_workday"]) {
        if (interval > 3660) return nil;
        NSInteger left = interval;
        for (NSInteger i = 1; i <= MIN(interval * 14 + 366, 3660); i++) {
            NSDate *candidate = AddDays(cal, start, i);
            NSDateComponents *c = [cal components:YMD fromDate:candidate];
            if (mht_is_cn_statutory_workday((int)c.year, (int)c.month, (int)c.day) && --left == 0) {
                next = candidate;
                break;
            }
        }
    }
    NSString *end = Text(rule[@"endDate"]);
    if (end.length && [ISO(cal, next) compare:end] == NSOrderedDescending) return nil;
    return next;
}

@implementation MHTDomain
+ (NSString *)today { return ISO(Calendar(), [NSDate date]); }

+ (NSString *)plannedGroup:(NSDictionary *)task today:(NSString *)today {
    NSCalendar *cal = Calendar();
    return @[@"overdue", @"today", @"tomorrow", @"later", @"later"][Bucket(cal, task, today, Date(cal, today))];
}

+ (NSArray *)tasksForView:(NSString *)view database:(NSDictionary *)db query:(NSString *)query today:(NSString *)today {
    view = ViewName(view);
    NSCalendar *cal = Calendar();
    NSDate *day = Date(cal, today);
    NSString *target = [view isEqual:@"tomorrow"] ? ISO(cal, AddDays(cal, day, 1)) : today;
    if (!target || !view.length) return @[];
    NSDictionary *settings = Dict(db[@"settings"]);
    BOOL planned = [view isEqual:@"planned"];
    BOOL dateOrdered = planned || [view isEqual:@"calendar"];
    NSMutableArray *tokens = [NSMutableArray array];
    for (NSString *word in Words(query.lowercaseString)) if (word.length) [tokens addObject:word];
    NSMutableDictionary *names = [NSMutableDictionary dictionary], *buckets = [NSMutableDictionary dictionary];
    if (tokens.count) {
        for (NSDictionary *list in Array(db[@"lists"])) {
            if (!Live(list) || !Text(list[@"id"])) continue;
            NSString *name = Text(list[@"name"]) ?: @"";
            NSString *display = MHTListName(list, Text(settings[@"language"]));
            names[list[@"id"]] = [name isEqual:display] ? name : [NSString stringWithFormat:@"%@ %@", name, display];
        }
    }
    NSMutableArray *rows = [NSMutableArray array];
    for (NSDictionary *task in Array(db[@"tasks"])) {
        if (!Live(task) || !Visible(task, settings, view, target)) continue;
        if (!Matches(task, tokens, names[Text(task[@"listId"]) ?: @""])) continue;
        if (planned) buckets[task[@"id"] ?: @""] = @(Bucket(cal, task, today, day));
        [rows addObject:task];
    }
    NSString *key = [view hasPrefix:@"list:"] ? view : [@"smart:" stringByAppendingString:view];
    NSString *sort = Dict(settings[@"sortBy"])[key];
    NSString *language = Text(settings[@"language"]);
    NSLocale *locale = [language isEqual:@"zh-CN"] || [language isEqual:@"en"] ? [[NSLocale alloc] initWithLocaleIdentifier:language] : [NSLocale currentLocale];
    [rows sortWithOptions:NSSortStable usingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        if ([view isEqual:@"completed"]) return Compare(b[@"completedAt"], a[@"completedAt"]);
        NSComparisonResult cmp = NSOrderedSame;
        if (planned) cmp = Compare(buckets[a[@"id"] ?: @""], buckets[b[@"id"] ?: @""]);
        if (cmp) return cmp;
        if ([sort isEqual:@"due"]) {
            cmp = [SortDate(a) compare:SortDate(b)];
            if (!cmp) cmp = [SortTime(a) compare:SortTime(b)];
        } else if ([sort isEqual:@"added"]) cmp = Compare(a[@"createdAt"], b[@"createdAt"]);
        else if ([sort isEqual:@"importance"]) cmp = Compare(@(Star(b)), @(Star(a)));
        else if ([sort isEqual:@"alpha"]) {
            NSString *title = Text(a[@"title"]) ?: @"";
            cmp = [title compare:Text(b[@"title"]) ?: @"" options:NSCaseInsensitiveSearch | NSDiacriticInsensitiveSearch | NSNumericSearch range:NSMakeRange(0, title.length) locale:locale];
        }
        if (!cmp && dateOrdered) cmp = [SortDate(a) compare:SortDate(b)];
        return cmp ?: Order(a, b);
    }];
    return rows;
}

+ (NSArray *)sidebar:(NSDictionary *)db {
    NSMutableDictionary *children = [NSMutableDictionary dictionary];
    NSMutableArray *groups = [NSMutableArray array], *lists = [NSMutableArray array], *top = [NSMutableArray array];
    for (NSDictionary *g in Array(db[@"groups"])) {
        if (!Live(g) || !Text(g[@"id"])) continue;
        children[g[@"id"]] = [NSMutableArray array];
        [groups addObject:g];
    }
    for (NSDictionary *l in Array(db[@"lists"])) {
        if (Live(l) && Text(l[@"id"]) && ![l[@"id"] isEqual:@"list_default"]) [lists addObject:l];
    }
    [lists sortWithOptions:NSSortStable usingComparator:^NSComparisonResult(id a, id b) { return Order(a, b); }];
    for (NSDictionary *l in lists) {
        NSMutableArray *bucket = children[Text(l[@"groupId"]) ?: @""];
        if (bucket) [bucket addObject:l[@"id"]];
        else [top addObject:l];
    }
    [groups sortUsingComparator:^NSComparisonResult(id a, id b) { return Order(a, b) ?: [a[@"id"] compare:b[@"id"]]; }];
    [top addObjectsFromArray:groups];
    BOOL mixed = NO;
    for (NSDictionary *row in top) {
        if (Number(row[@"sidebarOrder"])) { mixed = YES; break; }
    }
    if (mixed) {
        [top sortUsingComparator:^NSComparisonResult(id a, id b) {
            NSNumber *x = Number(a[@"sidebarOrder"]), *y = Number(b[@"sidebarOrder"]);
            if (!!x != !!y) return x ? NSOrderedAscending : NSOrderedDescending;
            NSComparisonResult pos = [x compare:y];
            NSComparisonResult kind = Compare(@(children[a[@"id"]] != nil), @(children[b[@"id"]] != nil));
            return pos ?: kind ?: Order(a, b) ?: [a[@"id"] compare:b[@"id"]];
        }];
    }
    NSMutableArray *result = [NSMutableArray array];
    for (NSDictionary *row in top) {
        NSString *key = row[@"id"];
        [result addObject:children[key] ? @{@"kind":@"group", @"id":key, @"listIds":children[key]} : @{@"kind":@"list", @"id":key}];
    }
    return result;
}

+ (NSArray *)pendingRollover:(NSDictionary *)db today:(NSString *)today {
    NSDictionary *settings = Dict(db[@"settings"]);
    if (!CanRoll(settings, today)) return @[];
    NSString *mark = Text(settings[@"myDayRolloverWatermark"]) ?: @"";
    NSMutableArray *rows = [NSMutableArray array];
    for (NSDictionary *t in Array(db[@"tasks"])) {
        if (!Live(t) || Event(t) || Done(t) || !Text(t[@"id"])) continue;
        NSString *day = Text(t[@"myDay"]);
        if (day.length && [day compare:mark] != NSOrderedAscending && [day compare:today] == NSOrderedAscending && !InDay(t, settings, today, YES)) [rows addObject:t];
    }
    [rows sortWithOptions:NSSortStable usingComparator:^NSComparisonResult(id a, id b) { return Order(a, b); }];
    return [rows valueForKey:@"id"];
}

+ (void)applyRollover:(NSMutableDictionary *)db today:(NSString *)today accept:(BOOL)accept {
    if (!CanRoll(Dict(db[@"settings"]), today)) return;
    if (accept) {
        NSSet *ids = [NSSet setWithArray:[self pendingRollover:db today:today]];
        for (NSMutableDictionary *t in Array(db[@"tasks"])) {
            if (!Live(t) || ![ids containsObject:t[@"id"]]) continue;
            t[@"myDay"] = today;
            MHTTouch(t, db[@"deviceId"]);
        }
    }
    db[@"settings"][@"myDayRolloverWatermark"] = today;
}

+ (NSMutableDictionary *)createTask:(NSString *)text view:(NSString *)view database:(NSDictionary *)db today:(NSString *)today {
    view = ViewName(view);
    NSString *list = [view hasPrefix:@"list:"] ? [view substringFromIndex:5] : @"list_default";
    if (!MHTFind(db[@"lists"], list)) return nil;
    NSCalendar *cal = Calendar();
    NSString *tomorrow = ISO(cal, AddDays(cal, Date(cal, today), 1));
    NSString *due = [view isEqual:@"planned"] ? today : nil;
    BOOL high = [view isEqual:@"important"];
    NSMutableArray *words = [NSMutableArray array], *tags = [NSMutableArray array];
    for (NSString *word in Words(text)) {
        if (!word.length) continue;
        NSString *lower = word.lowercaseString;
        if ([lower isEqual:@"!重要"] || [lower isEqual:@"!important"]) high = YES;
        else if ([lower isEqual:@"今天"] || [lower isEqual:@"today"]) due = today;
        else if ([lower isEqual:@"明天"] || [lower isEqual:@"tomorrow"]) due = tomorrow;
        else if ([word hasPrefix:@"#"] && word.length > 1) {
            NSString *tag = [word substringFromIndex:1];
            if (![tags containsObject:tag]) [tags addObject:tag];
        } else [words addObject:word];
    }
    if (!words.count || !tomorrow) return nil;
    BOOL top = ![Dict(db[@"settings"])[@"addTasksOnTop"] isEqual:@NO];
    NSNumber *edge = nil;
    for (NSDictionary *t in Array(db[@"tasks"])) {
        if (!Live(t) || ![t[@"listId"] isEqual:list]) continue;
        NSNumber *order = Number(t[@"order"]) ?: @0;
        if (!edge || [order compare:edge] == (top ? NSOrderedAscending : NSOrderedDescending)) edge = order;
    }
    NSNumber *now = @(MHTNow());
    NSMutableDictionary *task = [@{@"id":[@"task_" stringByAppendingString:MHTUUID()], @"listId":list,
        @"kind":@"todo", @"title":[words componentsJoinedByString:@" "], @"importance":high ? @"high" : @"normal",
        @"tags":tags, @"steps":[NSMutableArray array], @"completed":@NO, @"isAllDay":@YES,
        @"myDay":[NSNull null], @"order":edge ? @(edge.doubleValue + (top ? -1 : 1)) : @0,
        @"createdAt":now, @"updatedAt":now, @"updatedBy":db[@"deviceId"] ?: @""} mutableCopy];
    if ([view isEqual:@"myday"]) task[@"myDay"] = today;
    if ([view isEqual:@"tomorrow"]) task[@"myDay"] = tomorrow;
    if (due) task[@"dueDate"] = due;
    return task;
}

+ (NSArray *)reminderTimes:(NSDictionary *)task {
    NSArray *rules = Array(task[@"reminders"]);
    if (!rules.count) return Number(task[@"reminderAt"]) ? @[task[@"reminderAt"]] : @[];
    NSMutableSet *times = [NSMutableSet set];
    NSCalendar *cal = Calendar();
    NSDate *start = Date(cal, task[@"startDate"]), *anchor = start ?: Date(cal, task[@"dueDate"]);
    NSString *time = Number(task[@"isAllDay"]).boolValue ? nil : Text(task[start ? @"startTime" : @"dueTime"]);
    for (NSDictionary *r in rules) {
        if (!Dict(r)) continue;
        NSNumber *stamp = nil;
        if ([r[@"kind"] isEqual:@"absolute"]) stamp = Number(r[@"at"]);
        else if (anchor && [r[@"kind"] isEqual:@"dayOffset"] && Number(r[@"days"])) {
            NSDate *day = AddDays(cal, anchor, [r[@"days"] integerValue]);
            stamp = Stamp(AtTime(cal, day, Text(r[@"time"])));
        } else if (anchor && [r[@"kind"] isEqual:@"offset"] && Number(r[@"minutes"])) {
            NSDate *base = AtTime(cal, anchor, time) ?: AtTime(cal, anchor, @"09:00");
            if (base) stamp = Number(@(Stamp(base).doubleValue + [r[@"minutes"] doubleValue] * 60000.0));
        }
        if (stamp) [times addObject:stamp];
    }
    return [times.allObjects sortedArrayUsingSelector:@selector(compare:)];
}

+ (void)setTask:(NSMutableDictionary *)task starred:(BOOL)starred database:(NSDictionary *)db {
    if (!Dict(task)) return;
    BOOL was = Star(task);
    task[@"importance"] = starred ? @"high" : @"normal";
    if (!starred || was || [Dict(db[@"settings"])[@"moveStarredToTop"] isEqual:@NO]) return;
    NSNumber *first = nil;
    for (NSDictionary *t in Array(db[@"tasks"])) {
        if (!Live(t) || t == task || [t[@"id"] isEqual:task[@"id"]] || ![t[@"listId"] isEqual:task[@"listId"]]) continue;
        NSNumber *order = Number(t[@"order"]) ?: @0;
        if (!first || [order compare:first] == NSOrderedAscending) first = order;
    }
    if (first && [(Number(task[@"order"]) ?: @0) compare:first] != NSOrderedAscending) {
        double top = first.doubleValue - 1;
        task[@"order"] = top == floor(top) && fabs(top) < 9e15 ? @((long long)top) : @(top);
    }
}

+ (NSMutableDictionary *)buildNextTask:(NSDictionary *)task database:(NSDictionary *)db today:(NSString *)today {
    if (!Live(task) || Event(task)) return nil;
    NSDictionary *rule = Dict(task[@"recurrence"]);
    long long index = (Number(rule[@"occurrenceIndex"]) ?: @1).longLongValue;
    long long total = Number(rule[@"totalOccurrences"]).longLongValue;
    if (!rule || index < 0 || index == LLONG_MAX || (total > 0 && index >= total)) return nil;
    NSCalendar *cal = Calendar();
    NSDate *start = Date(cal, task[@"startDate"]), *due = Date(cal, task[@"dueDate"]);
    NSString *base = [rule[@"basis"] isEqual:@"completion"] ? today : (Text(task[@"startDate"]) ?: Text(task[@"dueDate"]) ?: today);
    NSDate *anchor = NextDate(cal, Date(cal, base), rule);
    NSString *iso = ISO(cal, anchor), *series = Text(task[@"seriesId"]) ?: Text(task[@"id"]);
    if (!iso || !series.length) return nil;
    NSString *key = [NSString stringWithFormat:@"%@:%@", series, iso];
    for (NSDictionary *t in Array(db[@"tasks"])) if (Live(t) && [t[@"occurrenceKey"] isEqual:key]) return nil;
    NSInteger span = start && due ? Days(cal, start, due) : 0;
    NSString *end = ISO(cal, AddDays(cal, anchor, MAX(0, span)));
    if (!end) return nil;
    NSInteger delta = Days(cal, start ?: due ?: anchor, anchor);
    NSNumber *now = @(MHTNow());
    NSString *device = Text(db[@"deviceId"]) ?: @"";
    NSMutableDictionary *next = MHTMutableCopy(task);
    [next removeObjectsForKeys:@[@"completedAt", @"timeblock", @"sourceId", @"reminderAt", @"startDate"]];
    [next addEntriesFromDictionary:@{@"id":[@"task_" stringByAppendingString:MHTUUID()], @"completed":@NO,
        @"myDay":[NSNull null], @"createdAt":now, @"updatedAt":now, @"updatedBy":device,
        @"dueDate":end, @"seriesId":series, @"occurrenceKey":key}];
    if (start) next[@"startDate"] = iso;
    next[@"recurrence"][@"occurrenceIndex"] = @(index + 1);
    NSMutableArray *steps = [NSMutableArray array];
    for (NSMutableDictionary *step in Array(next[@"steps"])) {
        if (!Live(step)) continue;
        [step removeObjectForKey:@"deletedAt"];
        step[@"id"] = [@"step_" stringByAppendingString:MHTUUID()];
        step[@"completed"] = @NO;
        step[@"updatedAt"] = now;
        step[@"updatedBy"] = device;
        if (!Number(step[@"order"])) step[@"order"] = @(steps.count);
        [steps addObject:step];
    }
    next[@"steps"] = steps;
    // Reuse the file, not tombstones belonging to an older occurrence.
    if (Array(next[@"attachments"])) {
        NSMutableArray *files = [NSMutableArray array];
        for (NSDictionary *file in next[@"attachments"]) if (Live(file)) [files addObject:file];
        next[@"attachments"] = files;
    }
    NSArray *reminders = Array(next[@"reminders"]);
    if (reminders.count) {
        for (NSMutableDictionary *r in reminders) {
            if (!Dict(r) || ![r[@"kind"] isEqual:@"absolute"] || !Number(r[@"at"])) continue;
            NSNumber *shifted = Stamp(AddDays(cal, Instant(r[@"at"]), delta));
            if (shifted) r[@"at"] = shifted;
        }
        NSArray *times = [self reminderTimes:next];
        if (times.count) next[@"reminderAt"] = times[0];
        for (NSNumber *time in times) {
            if ([time compare:now] == NSOrderedDescending) { next[@"reminderAt"] = time; break; }
        }
    } else {
        [next removeObjectForKey:@"reminders"];
        NSNumber *legacy = Number(task[@"reminderAt"]);
        if (legacy.longLongValue) {
            NSDate *shifted = AddDays(cal, Instant(legacy), delta);
            NSDateComponents *parts = [cal components:YMD | NSHourCalendarUnit | NSMinuteCalendarUnit fromDate:shifted];
            next[@"reminderAt"] = Stamp([cal dateFromComponents:parts]);
        }
    }
    return next;
}
@end
