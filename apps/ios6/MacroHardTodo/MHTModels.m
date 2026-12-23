#import "MHTModels.h"
#include <limits.h>

@implementation MHTModel
- (instancetype)init { return [self initWithRaw:@{}]; }
- (instancetype)initWithRaw:(NSDictionary *)raw {
    if ((self = [super init])) _raw = MHTMutableCopy(raw ?: @{});
    return self;
}
@end
@implementation MHTDB @end
@implementation MHTSettings @end
@implementation MHTTaskList @end
@implementation MHTTaskGroup @end
@implementation MHTTask @end
@implementation MHTStep @end
@implementation MHTAttachment @end
@implementation MHTSharedValue @end
@implementation MHTSharedProfile @end
@implementation MHTListTheme @end
@implementation MHTThemeImage @end
@implementation MHTTaskReminder @end
@implementation MHTRecurrenceRule @end
@implementation MHTTaskTimeblock @end

long long MHTNow(void) {
    return (long long)([[NSDate date] timeIntervalSince1970] * 1000.0);
}

NSString *MHTUUID(void) {
    return [[[[NSUUID alloc] init] UUIDString] lowercaseString];
}

id MHTMutableCopy(id value) {
    if ([value isKindOfClass:[NSDictionary class]]) {
        NSMutableDictionary *out = [NSMutableDictionary dictionaryWithCapacity:[value count]];
        for (NSString *key in value) out[key] = MHTMutableCopy(value[key]);
        return out;
    }
    if ([value isKindOfClass:[NSArray class]]) {
        NSMutableArray *out = [NSMutableArray arrayWithCapacity:[value count]];
        for (id item in value) [out addObject:MHTMutableCopy(item)];
        return out;
    }
    return [value copy];
}

static NSString *Trim(id value) {
    return [value isKindOfClass:[NSString class]] ?
        [value stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] : @"";
}

static long long Timestamp(id value) {
    return [value isKindOfClass:[NSNumber class]] ? [value longLongValue] : 0;
}

NSMutableDictionary *MHTFind(NSArray *rows, NSString *identifier) {
    if ([rows isKindOfClass:[NSArray class]]) {
        for (NSMutableDictionary *row in rows)
            if ([row[@"id"] isEqual:identifier] && Timestamp(row[@"deletedAt"]) <= 0) return row;
    }
    return nil;
}

void MHTTouch(NSMutableDictionary *entity, NSString *deviceId) {
    long long previous = Timestamp(entity[@"updatedAt"]);
    long long now = MHTNow();
    entity[@"updatedAt"] = @(previous < now ? now : previous == LLONG_MAX ? previous : previous + 1);
    entity[@"updatedBy"] = deviceId;
}

// Also used after LWW, before sorting. Avoid copying the entire snapshot again.
void MHTEnsureDefaultList(NSMutableDictionary *db);
void MHTEnsureDefaultList(NSMutableDictionary *db) {
    for (NSMutableDictionary *list in db[@"lists"]) {
        if (![list[@"id"] isEqual:@"list_default"]) continue;
        if (Timestamp(list[@"deletedAt"]) > 0) {
            [list removeObjectForKey:@"deletedAt"];
            MHTTouch(list, db[@"deviceId"]);
        }
        return;
    }
    // An untouched installation must not defeat a renamed remote default.
    [db[@"lists"] addObject:[@{@"id":@"list_default", @"name":@"Tasks", @"order":@0,
        @"createdAt":@(MHTNow()), @"updatedAt":@0, @"updatedBy":db[@"deviceId"]} mutableCopy]];
}

NSMutableDictionary *MHTNewDatabase(void) {
    NSMutableDictionary *db = MHTMutableCopy(@{
        @"schemaVersion":@1, @"deviceId":[@"dev_" stringByAppendingString:MHTUUID()],
        @"lists":@[], @"tasks":@[], @"groups":@[], @"shared":@{},
        @"settings":@{@"language":@"system", @"theme":@"system", @"collapsedGroups":@[], @"sortBy":@{},
            @"webdavEncrypt":@NO, @"webdavAutoSyncOnChange":@NO, @"reminderEnabled":@YES,
            @"addTasksOnTop":@YES, @"moveStarredToTop":@YES, @"playCompletionSound":@YES,
            @"confirmBeforeDelete":@YES, @"showListAccentDots":@YES, @"showDueTodayInMyDay":@YES,
            @"showOverdueInMyDay":@NO, @"myDayRollover":@"off", @"appBadgeMode":@"myday", @"weekStartsOn":@1}
    });
    MHTEnsureDefaultList(db);
    return db;
}

static BOOL Optional(id value, Class type) {
    return !value || value == [NSNull null] || [value isKindOfClass:type];
}

static BOOL ValidClock(NSDictionary *row) {
    return Optional(row[@"updatedAt"], [NSNumber class]) && Optional(row[@"updatedBy"], [NSString class]);
}

static BOOL ValidRows(id rows, BOOL tasks) {
    if (![rows isKindOfClass:[NSArray class]]) return NO;
    NSMutableSet *ids = [NSMutableSet set];
    for (NSDictionary *row in rows) {
        if (![row isKindOfClass:[NSDictionary class]] || !Trim(row[@"id"]).length ||
            [ids containsObject:row[@"id"]] || !ValidClock(row) ||
            !Optional(row[@"deletedAt"], [NSNumber class]) || !Optional(row[@"order"], [NSNumber class])) return NO;
        [ids addObject:row[@"id"]];
        if (!tasks) continue;
        for (NSString *key in @[@"steps", @"attachments"]) {
            id children = row[key];
            if (children && children != [NSNull null] && !ValidRows(children, NO)) return NO;
        }
        if (!Optional(row[@"reminders"], [NSArray class]) || !Optional(row[@"tags"], [NSArray class])) return NO;
    }
    return YES;
}

static BOOL ValidDatabase(NSDictionary *db) {
    NSNumber *booleanTrue = @YES;
    if (![db isKindOfClass:[NSMutableDictionary class]] || ![db[@"schemaVersion"] isEqual:@1] ||
        db[@"schemaVersion"] == booleanTrue || !Optional(db[@"deviceId"], [NSString class]) ||
        !ValidRows(db[@"lists"], NO) || !ValidRows(db[@"tasks"], YES) ||
        (db[@"groups"] && !ValidRows(db[@"groups"], NO)) ||
        (db[@"settings"] && ![db[@"settings"] isKindOfClass:[NSDictionary class]]) ||
        (db[@"shared"] && ![db[@"shared"] isKindOfClass:[NSDictionary class]])) return NO;
    for (NSString *key in db[@"shared"]) {
        NSDictionary *entry = db[@"shared"][key];
        if (![entry isKindOfClass:[NSDictionary class]] || !entry[@"value"] || !ValidClock(entry)) return NO;
    }
    return [NSJSONSerialization isValidJSONObject:db];
}

BOOL MHTNormalizeDatabase(NSMutableDictionary *db, NSError **error) {
    if (!ValidDatabase(db)) {
        if (error) *error = [NSError errorWithDomain:@"MHTModels" code:1 userInfo:
            @{NSLocalizedDescriptionKey:@"Invalid database structure or unsupported schema"}];
        return NO;
    }
    [db setDictionary:MHTMutableCopy(db)];
    if (!Trim(db[@"deviceId"]).length) db[@"deviceId"] = [@"dev_" stringByAppendingString:MHTUUID()];
    if (!db[@"groups"]) db[@"groups"] = [NSMutableArray array];
    if (!db[@"shared"]) db[@"shared"] = [NSMutableDictionary dictionary];
    if (!db[@"settings"]) db[@"settings"] = [NSMutableDictionary dictionary];
    MHTEnsureDefaultList(db);
    return YES;
}

NSDictionary *MHTProfile(NSDictionary *db) {
    NSDictionary *settings = db[@"settings"];
    NSDictionary *profile = db[@"shared"][@"profile"][@"value"];
    BOOL shared = [profile isKindOfClass:[NSDictionary class]];
    NSString *name = Trim(shared ? profile[@"name"] : settings[@"profileName"]);
    NSString *subtitle = Trim(shared ? profile[@"subtitle"] : settings[@"profileSubtitle"]);
    NSDictionary *avatar = shared ? profile[@"avatar"] : settings[@"avatar"];
    NSMutableDictionary *out = [@{@"name":name.length ? name : @"MacroHard Todo",
        @"subtitle":subtitle.length ? subtitle : Trim(settings[@"webdavUser"])} mutableCopy];
    if ([avatar isKindOfClass:[NSDictionary class]] && Trim(avatar[@"relPath"]).length)
        out[@"avatar"] = MHTMutableCopy(avatar);
    return out;
}

NSString *MHTListName(NSDictionary *list, NSString *language) {
    NSString *name = [list[@"name"] isKindOfClass:[NSString class]] ? list[@"name"] : @"";
    NSString *zh = @"\u4efb\u52a1";
    if (![list[@"id"] isEqual:@"list_default"] ||
        (Trim(name).length && ![name isEqual:@"Tasks"] && ![name isEqual:zh])) return name;
    if (!Trim(language).length || [language isEqual:@"system"]) {
        NSArray *languages = [NSLocale preferredLanguages];
        language = languages.count ? languages[0] : @"en";
    }
    NSString *prefix = [language componentsSeparatedByCharactersInSet:
        [NSCharacterSet characterSetWithCharactersInString:@"-_."]][0];
    return [[prefix lowercaseString] isEqual:@"zh"] ? zh : @"Tasks";
}
