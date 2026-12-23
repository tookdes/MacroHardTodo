#import "MHTMerge.h"
#import "MHTModels.h"

extern void MHTEnsureDefaultList(NSMutableDictionary *db);

static NSDictionary *Object(id value) {
    return [value isKindOfClass:[NSDictionary class]] ? value : nil;
}

static NSArray *Rows(id value) {
    return [value isKindOfClass:[NSArray class]] ? value : @[];
}

static NSString *Text(id value) {
    return [value isKindOfClass:[NSString class]] ? value : @"";
}

static NSNumber *Number(id value) {
    return [value isKindOfClass:[NSNumber class]] ? value : @0;
}

// JS compares UTF-16 code units, not localized or canonically equivalent text.
static NSComparisonResult CompareText(NSString *a, NSString *b) {
    NSUInteger n = MIN(a.length, b.length);
    for (NSUInteger i = 0; i < n; ++i) {
        unichar x = [a characterAtIndex:i], y = [b characterAtIndex:i];
        if (x != y) return x < y ? NSOrderedAscending : NSOrderedDescending;
    }
    return a.length == b.length ? NSOrderedSame : a.length < b.length ? NSOrderedAscending : NSOrderedDescending;
}

static NSComparisonResult ByID(id a, id b) {
    return CompareText(Text(a[@"id"]), Text(b[@"id"]));
}

static BOOL Newer(NSDictionary *a, NSDictionary *b) {
    NSComparisonResult clock = [Number(a[@"updatedAt"]) compare:Number(b[@"updatedAt"])];
    if (clock != NSOrderedSame) return clock == NSOrderedDescending;
    return CompareText(Text(a[@"updatedBy"]), Text(b[@"updatedBy"])) == NSOrderedDescending;
}

// Missing known keys are deliberate removals. Only fill absent extension keys;
// never replace null or change the winning array's membership or ordering.
static void Extensions(id winner, id other, NSArray *known) {
    if (Object(winner) && Object(other)) {
        for (NSString *key in other) {
            if ([known containsObject:key]) continue;
            if (!winner[key]) winner[key] = MHTMutableCopy(other[key]);
            else Extensions(winner[key], other[key], nil);
        }
    } else if ([winner isKindOfClass:[NSArray class]] && [other isKindOfClass:[NSArray class]]) {
        NSMutableDictionary *byID = [NSMutableDictionary dictionary];
        for (id item in other) {
            id key = Object(item)[@"id"];
            if ([key isKindOfClass:[NSString class]]) byID[key] = item;
        }
        for (NSUInteger i = 0; i < [winner count]; ++i) {
            id key = Object(winner[i])[@"id"];
            id source = key ? byID[key] : nil;
            if (!key && [winner count] == [other count] && !Object(other[i])[@"id"]) source = other[i];
            if (source) Extensions(winner[i], source, nil);
        }
    }
}

static NSArray *ReminderKey(NSDictionary *rule) {
    NSString *kind = rule[@"kind"];
    if ([kind isEqual:@"absolute"]) return @[kind, rule[@"at"] ?: [NSNull null]];
    if ([kind isEqual:@"offset"]) return @[kind, rule[@"minutes"] ?: [NSNull null]];
    if ([kind isEqual:@"dayOffset"]) return @[kind, rule[@"days"] ?: [NSNull null], rule[@"time"] ?: [NSNull null]];
    return nil;
}

static void ReminderExtensions(NSArray *rules, NSArray *old) {
    // Reserve exact matches before considering in-place edits. Removing one
    // offset must not transplant its metadata onto the next offset.
    NSMutableDictionary *indices = [NSMutableDictionary dictionary];
    for (NSUInteger i = old.count; i > 0; --i) {
        NSArray *key = ReminderKey(Object(old[i - 1]));
        if (!key) continue;
        if (!indices[key]) indices[key] = [NSMutableArray array];
        [indices[key] addObject:@(i - 1)];
    }
    NSMutableDictionary *matches = [NSMutableDictionary dictionary];
    NSMutableSet *used = [NSMutableSet set];
    for (NSUInteger i = 0; i < rules.count; ++i) {
        NSArray *key = ReminderKey(Object(rules[i]));
        NSMutableArray *queue = key ? indices[key] : nil;
        if (!queue.count) continue;
        matches[@(i)] = [queue lastObject];
        [used addObject:[queue lastObject]];
        [queue removeLastObject];
    }
    for (NSUInteger i = 0; i < rules.count; ++i) {
        NSNumber *index = matches[@(i)];
        if (!index && rules.count == old.count && ![used containsObject:@(i)] &&
            [Text(Object(rules[i])[@"kind"]) isEqual:Text(Object(old[i])[@"kind"])]) index = @(i);
        if (index) Extensions(rules[i], old[index.unsignedIntegerValue], @[@"kind", @"minutes", @"at", @"days", @"time"]);
    }
}

static NSArray *KnownKeys(NSString *type) {
    if ([type isEqual:@"shared"]) return @[@"updatedAt", @"updatedBy", @"value"];
    NSArray *base = @[@"id", @"updatedAt", @"updatedBy", @"deletedAt"];
    if ([type isEqual:@"attachments"]) return [base arrayByAddingObjectsFromArray:@[@"name", @"mime", @"size", @"relPath"]];
    if ([type isEqual:@"steps"]) return [base arrayByAddingObjectsFromArray:@[@"title", @"completed", @"order"]];
    base = [base arrayByAddingObjectsFromArray:@[@"createdAt", @"order", @"sourceId"]];
    if ([type isEqual:@"tasks"]) return [base arrayByAddingObjectsFromArray:@[
        @"listId", @"title", @"notes", @"completed", @"completedAt", @"importance", @"myDay", @"steps", @"attachments",
        @"tags", @"kind", @"startDate", @"startTime", @"dueDate", @"dueTime", @"isAllDay", @"timeblock", @"reminders",
        @"reminderAt", @"recurrence", @"seriesId", @"occurrenceKey"]];
    base = [base arrayByAddingObjectsFromArray:@[@"name", @"sidebarOrder"]];
    return [type isEqual:@"lists"] ? [base arrayByAddingObjectsFromArray:@[@"groupId", @"theme"]] : base;
}

static NSMutableDictionary *Pick(NSMutableDictionary *local, NSDictionary *remote,
                                 NSArray *known, NSString *type) {
    BOOL takeRemote = Newer(remote, local);
    NSMutableDictionary *winner = takeRemote ? MHTMutableCopy(remote) : local;
    NSDictionary *other = takeRemote ? local : remote;
    Extensions(winner, other, known);
    if ([type isEqual:@"tasks"]) {
        Extensions(winner[@"recurrence"], other[@"recurrence"], @[@"freq", @"interval", @"byWeekday", @"anchorDay",
            @"anchorMonth", @"endDate", @"totalOccurrences", @"occurrenceIndex", @"basis"]);
        Extensions(winner[@"timeblock"], other[@"timeblock"], @[@"date", @"startTime", @"endTime"]);
        ReminderExtensions(Rows(winner[@"reminders"]), Rows(other[@"reminders"]));
    } else if ([type isEqual:@"lists"] || [type isEqual:@"profile"]) {
        BOOL profile = [type isEqual:@"profile"];
        NSString *key = profile ? @"value" : @"theme";
        NSDictionary *out = Object(winner[key]), *old = Object(other[key]);
        Extensions(out, old, profile ? @[@"name", @"subtitle", @"avatar"] : @[@"preset", @"image", @"emoji", @"color", @"accent"]);
        NSString *image = profile ? @"avatar" : @"image";
        Extensions(out[image], old[image], @[@"relPath", @"mime", @"name", @"size"]);
    }
    return winner;
}

static NSMutableArray *Entities(NSArray *local, NSArray *remote, NSString *type) {
    NSMutableArray *out = [NSMutableArray array];
    NSMutableDictionary *indices = [NSMutableDictionary dictionary];
    NSArray *known = KnownKeys(type);
    for (NSArray *rows in @[Rows(local), Rows(remote)]) {
        for (NSDictionary *row in rows) {
            NSString *key = row[@"id"];
            NSNumber *index = indices[key];
            if (!index) {
                indices[key] = @(out.count);
                [out addObject:MHTMutableCopy(row)];
                continue;
            }
            NSMutableDictionary *existing = out[index.unsignedIntegerValue];
            NSMutableDictionary *merged = Pick(existing, row, known, type);
            if ([type isEqual:@"tasks"]) {
                for (NSString *child in @[@"steps", @"attachments"]) {
                    NSMutableArray *items = Entities(existing[child], row[child], child);
                    if (items.count) merged[child] = items;
                }
            }
            out[index.unsignedIntegerValue] = merged;
        }
    }
    if ([type isEqual:@"steps"] || [type isEqual:@"attachments"]) {
        BOOL steps = [type isEqual:@"steps"];
        [out sortWithOptions:NSSortStable usingComparator:^NSComparisonResult(id a, id b) {
            return steps ? [Number(a[@"order"]) compare:Number(b[@"order"])] : ByID(a, b);
        }];
    }
    return out;
}

static NSMutableArray *Dedupe(NSArray *tasks) {
    NSMutableDictionary *indices = [NSMutableDictionary dictionary];
    NSMutableArray *out = [NSMutableArray array];
    NSArray *known = KnownKeys(@"tasks");
    for (NSDictionary *task in tasks) {
        NSString *key = Text(task[@"occurrenceKey"]);
        NSNumber *index = indices[key];
        if (index) {
            NSUInteger i = index.unsignedIntegerValue;
            out[i] = Pick(out[i], task, known, @"tasks");
        } else {
            if (key.length) indices[key] = @(out.count);
            [out addObject:task];
        }
    }
    return out;
}

// Length-framed strings and distinct scalar types avoid ambiguities without
// a sorted-key JSON encoder. Only entity arrays ignore physical ordering.
static void AppendValue(NSMutableString *out, id value) {
    if (Object(value)) {
        [out appendString:@"{"];
        NSArray *keys = [[value allKeys] sortedArrayUsingComparator:^NSComparisonResult(id a, id b) {
            return CompareText(a, b);
        }];
        for (NSString *key in keys) {
            AppendValue(out, key);
            AppendValue(out, value[key]);
        }
        [out appendString:@"}"];
    } else if ([value isKindOfClass:[NSArray class]]) {
        [out appendString:@"["];
        for (id item in value) AppendValue(out, item);
        [out appendString:@"]"];
    } else if ([value isKindOfClass:[NSString class]]) {
        [out appendFormat:@"%lu:%@", (unsigned long)[value length], value];
    } else if ([value isKindOfClass:[NSNumber class]]) {
        NSNumber *yes = @YES, *no = @NO;
        if (value == yes || value == no) [out appendString:value == yes ? @"T" : @"F"];
        else [out appendFormat:@"N%@;", [value stringValue]];
    } else [out appendString:@"-"];
}

@implementation MHTMerge
+ (NSMutableDictionary *)mergeDatabaseLocal:(NSDictionary *)local remote:(NSDictionary *)remote {
    NSMutableDictionary *root = [local mutableCopy];
    NSArray *collections = @[@"lists", @"groups", @"tasks"];
    // Root extensions have no clock. A fresh download supersedes cached data.
    [root removeObjectsForKeys:collections];
    [root removeObjectForKey:@"shared"];
    NSArray *reserved = [collections arrayByAddingObjectsFromArray:@[@"schemaVersion", @"deviceId", @"settings", @"shared"]];
    NSMutableDictionary *out = MHTMutableCopy(root);
    for (NSString *key in remote) {
        if ([reserved containsObject:key]) continue;
        out[key] = MHTMutableCopy(remote[key]);
        Extensions(out[key], local[key], nil);
    }
    long long cutoff = MHTNow() - 60LL * 86400000LL;
    for (NSString *key in collections) {
        NSMutableArray *items = Entities(local[key], remote[key], key);
        if ([key isEqual:@"tasks"]) items = Dedupe(items);
        out[key] = items;
        if ([key isEqual:@"lists"]) MHTEnsureDefaultList(out);
        for (NSUInteger i = items.count; i > 0; --i) {
            NSNumber *deleted = Number(items[i - 1][@"deletedAt"]);
            if ([deleted compare:@0] == NSOrderedDescending && [deleted compare:@(cutoff)] != NSOrderedDescending)
                [items removeObjectAtIndex:i - 1];
        }
        [items sortUsingComparator:^NSComparisonResult(id a, id b) {
            NSComparisonResult order = [Number(a[@"order"]) compare:Number(b[@"order"])];
            return order == NSOrderedSame ? ByID(a, b) : order;
        }];
    }
    NSMutableDictionary *shared = MHTMutableCopy(Object(local[@"shared"]) ?: @{});
    NSArray *known = KnownKeys(@"shared");
    for (NSString *key in Object(remote[@"shared"])) {
        NSDictionary *entry = remote[@"shared"][key];
        shared[key] = shared[key] ? Pick(shared[key], entry, known, [key isEqual:@"profile"] ? @"profile" : @"shared")
                                  : MHTMutableCopy(entry);
    }
    out[@"shared"] = shared;
    return out;
}

+ (NSString *)fingerprintForDatabase:(NSDictionary *)db {
    NSMutableString *out = [NSMutableString string];
    NSComparator byID = ^NSComparisonResult(id a, id b) { return ByID(a, b); };
    for (NSString *key in @[@"lists", @"groups", @"tasks"]) {
        [out appendString:@"["];
        for (NSDictionary *row in [Rows(db[key]) sortedArrayUsingComparator:byID]) {
            if ([key isEqual:@"tasks"]) {
                NSMutableDictionary *task = [row mutableCopy];
                for (NSString *child in @[@"steps", @"attachments"])
                    task[child] = [Rows(row[child]) sortedArrayUsingComparator:byID];
                AppendValue(out, task);
            } else AppendValue(out, row);
        }
        [out appendString:@"]"];
    }
    AppendValue(out, Object(db[@"shared"]) ?: @{});
    return out;
}
@end
