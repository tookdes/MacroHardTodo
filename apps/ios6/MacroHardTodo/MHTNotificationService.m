#import "MHTNotificationService.h"
#import "MHTUI.h"

static NSString *Text(id value) { return [value isKindOfClass:[NSString class]] ? value : @""; }

static BOOL Active(NSDictionary *task) {
    if ([task[@"deletedAt"] isKindOfClass:[NSNumber class]] && [task[@"deletedAt"] doubleValue] > 0) return NO;
    return [task[@"kind"] isEqual:@"event"] || ![task[@"completed"] isEqual:@YES];
}

static NSInteger Badge(NSDictionary *db, NSString *today) {
    NSString *mode = Text(db[@"settings"][@"appBadgeMode"]);
    if ([mode isEqual:@"off"]) return 0;
    if (![mode isEqual:@"overdue_and_today"]) {
        return [MHTDomain tasksForView:@"myday" database:db query:nil today:today].count;
    }
    NSInteger count = 0;
    for (NSDictionary *task in db[@"tasks"]) {
        if (!Active(task)) continue;
        BOOL event = [task[@"kind"] isEqual:@"event"];
        NSString *start = Text(task[@"startDate"]), *due = Text(task[@"dueDate"]);
        BOOL active = start.length ? [start compare:today] != NSOrderedDescending &&
            [(due.length ? due : start) compare:today] != NSOrderedAscending : [due isEqual:today];
        if (active || (!event && due.length && [due compare:today] == NSOrderedAscending)) count++;
    }
    return count;
}

static NSArray *Pending(NSDictionary *db) {
    if ([db[@"settings"][@"reminderEnabled"] isEqual:@NO]) return @[];
    long long now = MHTNow();
    NSMutableArray *rows = [NSMutableArray array];
    for (NSDictionary *task in db[@"tasks"]) {
        if (!Active(task)) continue;
        NSInteger index = 0;
        for (NSNumber *stamp in [MHTDomain reminderTimes:task]) {
            if (stamp.longLongValue <= now) continue;
            NSString *key = [@"task:" stringByAppendingString:task[@"id"]];
            if (index) key = [key stringByAppendingFormat:@":%ld", (long)index];
            [rows addObject:@{@"id":key, @"task":task, @"at":stamp,
                @"created":[task[@"createdAt"] isKindOfClass:[NSNumber class]] ? task[@"createdAt"] : @0}];
            index++;
        }
    }
    [rows sortUsingDescriptors:@[[NSSortDescriptor sortDescriptorWithKey:@"at" ascending:YES],
                                 [NSSortDescriptor sortDescriptorWithKey:@"created" ascending:YES],
                                 [NSSortDescriptor sortDescriptorWithKey:@"task.id" ascending:YES]]];
    // Leave four slots free below the iOS limit of 64 notifications.
    return [rows subarrayWithRange:NSMakeRange(0, MIN(rows.count, 60))];
}

@implementation MHTNotificationService
+ (void)refresh:(NSDictionary *)db {
    UIApplication *app = [UIApplication sharedApplication];
    app.applicationIconBadgeNumber = Badge(db, [MHTDomain today]);
    NSMutableDictionary *wanted = [NSMutableDictionary dictionary];
    for (NSDictionary *row in Pending(db)) {
        NSDictionary *task = row[@"task"];
        NSDictionary *list = MHTFind(db[@"lists"], Text(task[@"listId"]));
        NSString *name = list ? MHTListName(list, MHTLanguage()) : MHTText(@"任务", @"Tasks");
        NSString *date = Text(task[@"dueDate"]), *time = Text(task[@"dueTime"]);
        NSMutableString *body = [NSMutableString stringWithString:Text(task[@"title"])];
        if (name.length) [body appendFormat:@"\n%@", name];
        if (date.length) [body appendFormat:@" · %@", date];
        if (time.length && ![task[@"isAllDay"] isEqual:@YES]) [body appendFormat:@" %@", time];
        UILocalNotification *alert = [[UILocalNotification alloc] init];
        alert.fireDate = [NSDate dateWithTimeIntervalSince1970:[row[@"at"] doubleValue] / 1000.0];
        alert.soundName = UILocalNotificationDefaultSoundName;
        alert.alertBody = body;
        alert.userInfo = @{@"id":row[@"id"], @"taskId":task[@"id"], @"reminderAt":row[@"at"]};
        wanted[row[@"id"]] = alert;
    }
    for (UILocalNotification *old in app.scheduledLocalNotifications) {
        NSString *key = Text(old.userInfo[@"id"]);
        if (![key hasPrefix:@"task:"]) continue;
        UILocalNotification *next = wanted[key];
        if ([old.userInfo isEqual:next.userInfo] && [old.alertBody isEqual:next.alertBody] &&
            [old.fireDate isEqual:next.fireDate] && [old.soundName isEqual:next.soundName]) {
            [wanted removeObjectForKey:key];
        } else {
            [app cancelLocalNotification:old];
        }
    }
    for (UILocalNotification *alert in wanted.allValues) [app scheduleLocalNotification:alert];
}
@end
