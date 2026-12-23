#import "../MacroHardTodo/MHTModels.h"
#import "../MacroHardTodo/MHTMerge.h"
#include <stdio.h>
#include <stdlib.h>

#define CHECK(...) do { if (!(__VA_ARGS__)) { fprintf(stderr, "test_models.m:%d failed: %s\n", __LINE__, #__VA_ARGS__); abort(); } } while (0)

static void TestRoundTrip(NSDictionary *fixture) {
    MHTDB *model = [[MHTDB alloc] initWithRaw:fixture];
    NSMutableDictionary *db = model.raw;
    CHECK(MHTNormalizeDatabase(db, NULL) && [fixture isEqual:db]);
    MHTTask *task = [[MHTTask alloc] initWithRaw:MHTFind(db[@"tasks"], @"edit-me")];
    task.raw[@"title"] = @"edited";
    MHTTouch(task.raw, db[@"deviceId"]);
    CHECK([db[@"tasks"][0][@"title"] isEqual:@"Before"]);
    db[@"tasks"][0] = task.raw;
    NSMutableDictionary *out = [MHTMerge mergeDatabaseLocal:db remote:fixture];
    CHECK([out isEqual:db]);
    NSData *wire = [NSJSONSerialization dataWithJSONObject:out options:0 error:NULL];
    CHECK(wire && [[NSJSONSerialization JSONObjectWithData:wire options:0 error:NULL] isEqual:out]);
    [out[@"futureRoot"][@"opaque"] addObject:@1];
    out[@"settings"][@"desktopWidgets"][0][@"bounds"][@"x"] = @0;
    out[@"shared"][@"profile"][@"value"][@"avatar"][@"futureAvatar"] = @NO;
    [out[@"tasks"][2][@"steps"][0][@"futureStep"] addObject:@2];
    CHECK([db[@"futureRoot"] isEqual:fixture[@"futureRoot"]] && [db[@"settings"] isEqual:fixture[@"settings"]]);
    CHECK([db[@"shared"] isEqual:fixture[@"shared"]] && [db[@"tasks"][2] isEqual:fixture[@"tasks"][2]]);
    CHECK([MHTProfile(db)[@"name"] isEqual:@"Ada"] && MHTProfile(db)[@"avatar"]);
    db[@"settings"][@"webdavUser"] = @" user ";
    db[@"settings"][@"profileName"] = @"Legacy";
    db[@"shared"][@"profile"][@"value"] = @{@"name":[NSNull null], @"subtitle":@" ", @"avatar":[NSNull null]};
    CHECK([MHTProfile(db) isEqual:@{@"name":@"MacroHard Todo", @"subtitle":@"user"}]);
    [db[@"shared"] removeObjectForKey:@"profile"];
    CHECK([MHTProfile(db)[@"name"] isEqual:@"Legacy"]);
}

static void TestNormalization(void) {
    NSString *uuid = MHTUUID();
    CHECK(uuid.length == 36 && [uuid characterAtIndex:14] == '4' && ![uuid isEqual:MHTUUID()]);
    NSMutableDictionary *db = [@{@"schemaVersion":@1, @"lists":@[], @"tasks":@[]} mutableCopy];
    CHECK(MHTNormalizeDatabase(db, NULL));
    CHECK(db[@"deviceId"] && db[@"shared"] && db[@"settings"] && db[@"groups"]);
    NSMutableDictionary *list = MHTFind(db[@"lists"], @"list_default");
    CHECK([list[@"updatedAt"] isEqual:@0] && [MHTListName(list, @"zh_CN") isEqual:@"\u4efb\u52a1"]);
    list[@"name"] = @"\u4efb\u52a1";
    CHECK([MHTListName(list, @"en") isEqual:@"Tasks"]);
    CHECK([MHTListName(@{@"name":@"Tasks", @"id":@"custom"}, @"zh-CN") isEqual:@"Tasks"]);
    list[@"name"] = @"Personal";
    list[@"deletedAt"] = @1;
    list[@"updatedAt"] = @9007199254740992LL;
    CHECK(!MHTFind(db[@"lists"], @"list_default"));
    CHECK(MHTNormalizeDatabase(db, NULL));
    list = MHTFind(db[@"lists"], @"list_default");
    CHECK([MHTListName(list, @"zh-CN") isEqual:@"Personal"] && [list[@"updatedBy"] isEqual:db[@"deviceId"]]);
    CHECK([list[@"updatedAt"] longLongValue] == 9007199254740993LL);
    for (NSDictionary *bad in @[@{@"schemaVersion":@2}, @{@"shared":@[]}, @{@"settings":[NSNull null]},
        @{@"tasks":@[@{@"id":@" "}]}, @{@"tasks":@[@{@"id":@"a", @"steps":@[@{@"id":@"s"}, @{@"id":@"s"}]}]},
        @{@"tasks":@[@{@"id":@"a", @"attachments":@{}}]}, @{@"lists":@[@1]}, @{@"groups":@[@{@"id":@"g", @"updatedAt":@"oops"}]}]) {
        NSMutableDictionary *invalid = [@{@"schemaVersion":@1, @"lists":@[], @"tasks":@[]} mutableCopy];
        [invalid addEntriesFromDictionary:bad];
        NSDictionary *before = [invalid copy];
        NSError *error = nil;
        CHECK(!MHTNormalizeDatabase(invalid, &error) && error && [invalid isEqual:before]);
    }
    id null = [NSNull null];
    db[@"tasks"] = @[@{@"id":@"nullable", @"notes":null, @"deletedAt":null, @"updatedBy":null, @"updatedAt":null,
        @"tags":null, @"steps":null, @"attachments":null, @"reminders":null, @"future":null}];
    db[@"shared"][@"x"] = @{@"value":null};
    NSDictionary *before = MHTMutableCopy(db);
    CHECK(MHTNormalizeDatabase(db, NULL) && [db isEqual:before]);
    CHECK([[MHTMerge mergeDatabaseLocal:db remote:before] isEqual:before]);
}

static void TestEntityMerge(void) {
    NSMutableDictionary *a = MHTNewDatabase(), *b = MHTNewDatabase();
    a[@"settings"][@"desktopWidgets"] = @[@1];
    b[@"settings"][@"language"] = @"en";
    a[@"future"] = @1;
    b[@"future"] = [NSNull null];
    b[@"lists"] = @[@{@"id":@"list_default", @"name":@"Mine", @"updatedAt":@42, @"deletedAt":@1},
                     @{@"id":@"expired", @"deletedAt":@1}];
    a[@"tasks"] = @[@{@"id":@"t", @"title":@"local", @"updatedAt":@9007199254740993LL,
        @"steps":@[@{@"id":@"s", @"updatedAt":@1, @"order":@3, @"future":@1}, @{@"id":@"a", @"order":@0}],
        @"attachments":@[@{@"id":@"z", @"updatedAt":@3, @"deletedAt":@2}]}];
    b[@"tasks"] = @[@{@"id":@"t", @"title":@"remote", @"updatedAt":@9007199254740992LL, @"updatedBy":@"z",
        @"notes":@"removed", @"completedAt":@1, @"dueDate":@"removed", @"deletedAt":@2, @"recurrence":@{},
        @"steps":@[@{@"id":@"s", @"title":@"new", @"updatedAt":@2, @"order":@2}, @{@"id":@"b", @"order":@(-1)}],
        @"attachments":@[@{@"id":@"a"}, @{@"id":@"z", @"updatedAt":@2, @"extra":@YES}]}];
    NSMutableDictionary *out = [MHTMerge mergeDatabaseLocal:a remote:b];
    CHECK([out[@"deviceId"] isEqual:a[@"deviceId"]] && [out[@"settings"] isEqual:a[@"settings"]]);
    CHECK(out[@"future"] == [NSNull null] && [out[@"lists"] count] == 1);
    CHECK([MHTFind(out[@"lists"], @"list_default")[@"name"] isEqual:@"Mine"]);
    NSDictionary *t = out[@"tasks"][0];
    CHECK([t[@"title"] isEqual:@"local"] && !t[@"notes"] && !t[@"completedAt"] && !t[@"dueDate"] && !t[@"deletedAt"] && !t[@"recurrence"]);
    CHECK([t[@"steps"][0][@"id"] isEqual:@"b"] && [t[@"steps"][2][@"title"] isEqual:@"new"] && t[@"steps"][2][@"future"]);
    CHECK([t[@"attachments"][0][@"id"] isEqual:@"a"] && t[@"attachments"][1][@"extra"] && t[@"attachments"][1][@"deletedAt"]);
    CHECK([[MHTMerge mergeDatabaseLocal:b remote:a][@"tasks"] isEqual:out[@"tasks"]]);
    CHECK([[MHTMerge mergeDatabaseLocal:out remote:out] isEqual:out]);
}

static void TestExtensions(void) {
    NSMutableDictionary *a = MHTNewDatabase(), *b = MHTMutableCopy(a);
    id null = [NSNull null];
    a[@"tasks"] = @[@{@"id":@"t", @"updatedAt":@2, @"future":@[@[@{@"id":@"b", @"clear":null}]],
        @"timeblock":@{@"date":@"new"}, @"recurrence":@{@"freq":@"daily"},
        @"reminders":@[@{@"kind":@"offset", @"minutes":@2}]}];
    b[@"tasks"] = @[@{@"id":@"t", @"updatedAt":@1, @"future":@[@[@{@"id":@"a"}, @{@"id":@"b", @"clear":@1, @"extra":null}]],
        @"timeblock":@{@"endTime":@"removed", @"zone":null}, @"recurrence":@{@"anchorDay":@2, @"foo":@1},
        @"reminders":@[@{@"kind":@"offset", @"minutes":@1, @"meta":@1}, @{@"kind":@"offset", @"minutes":@2, @"meta":@2}]}];
    a[@"futureRoot"] = @{@"nested":@{@"local":@1, @"clear":@1}};
    b[@"futureRoot"] = @{@"nested":@{@"peer":@2, @"clear":null}};
    a[@"lists"][0][@"theme"] = @{@"image":@{@"relPath":@"new"}};
    b[@"lists"][0][@"theme"] = @{@"image":@{@"name":@"gone", @"ext":null}, @"emoji":@"gone", @"ext":@YES};
    a[@"shared"] = @{@"profile":@{@"updatedBy":@"a", @"extra":null, @"value":@{@"avatar":@{@"future":@1}, @"x":null, @"subtitle":@"old"}}};
    b[@"shared"] = @{@"profile":@{@"updatedBy":@"b", @"value":@{@"name":@"new", @"avatar":@{@"relPath":@"new"}}}, @"new":@{@"value":null}};
    NSDictionary *out = [MHTMerge mergeDatabaseLocal:a remote:b];
    NSDictionary *t = out[@"tasks"][0];
    CHECK([out[@"futureRoot"][@"nested"] isEqual:@{@"local":@1, @"peer":@2, @"clear":null}]);
    CHECK([t[@"future"] isEqual:@[@[@{@"id":@"b", @"clear":null, @"extra":null}]]]);
    CHECK([t[@"timeblock"] isEqual:@{@"date":@"new", @"zone":null}] && [t[@"recurrence"] isEqual:@{@"freq":@"daily", @"foo":@1}]);
    CHECK([t[@"reminders"] count] == 1 && [t[@"reminders"][0][@"meta"] isEqual:@2]);
    CHECK([out[@"lists"][0][@"theme"] isEqual:@{@"ext":@YES, @"image":@{@"relPath":@"new", @"ext":null}}]);
    CHECK(out[@"shared"][@"new"][@"value"] == null && out[@"shared"][@"profile"][@"extra"] == null);
    CHECK([out[@"shared"][@"profile"][@"value"] isEqual:@{@"name":@"new", @"x":null, @"avatar":@{@"relPath":@"new", @"future":@1}}]);
    b[@"shared"] = @{@"profile":@{@"updatedBy":@"b", @"value":@{}}};
    CHECK(![MHTMerge mergeDatabaseLocal:a remote:b][@"shared"][@"profile"][@"value"][@"avatar"]);
}

static void TestOrdering(void) {
    NSMutableDictionary *a = MHTNewDatabase(), *b = MHTMutableCopy(a);
    NSNumber *recent = @(MHTNow() - 59LL * 86400000LL);
    NSNumber *expired = @(MHTNow() - 60LL * 86400000LL);
    a[@"tasks"] = @[@{@"id":@"x", @"occurrenceKey":@"1"}, @{@"id":@"y", @"occurrenceKey":@"2", @"updatedBy":@"a"},
        @{@"id":@"z", @"occurrenceKey":@"", @"deletedAt":@0}, @{@"id":@"r", @"deletedAt":recent, @"order":@(-0.5)}];
    b[@"tasks"] = @[@{@"id":@"expired", @"occurrenceKey":@"1", @"deletedAt":expired, @"updatedAt":@1},
        @{@"id":@"a", @"occurrenceKey":@"2", @"updatedBy":@"b"}, @{@"id":@"b", @"occurrenceKey":@""}];
    a[@"groups"] = @[@{@"id":@"g", @"name":@"local"}, @{@"id":@"old", @"deletedAt":expired}];
    b[@"groups"] = @[@{@"id":@"g", @"name":@"remote"}, @{@"id":@"recent", @"deletedAt":recent}];
    NSDictionary *out = [MHTMerge mergeDatabaseLocal:a remote:b];
    CHECK([[out[@"tasks"] valueForKey:@"id"] isEqual:@[@"r", @"a", @"b", @"z"]]);
    CHECK([out[@"groups"] count] == 2 && [out[@"groups"][0][@"name"] isEqual:@"local"]);
    CHECK(!MHTFind(out[@"tasks"], @"r"));
}

static void TestFingerprint(void) {
    NSMutableDictionary *a = MHTNewDatabase();
    a[@"tasks"] = @[@{@"id":@"b", @"steps":@[@{@"id":@"y"}, @{@"id":@"x"}], @"attachments":@[@{@"id":@"z"}, @{@"id":@"a"}]},
                    @{@"id":@"a", @"tags":@[@1, @2]}];
    a[@"groups"] = @[@{@"id":@"y"}, @{@"id":@"x"}];
    NSMutableDictionary *b = MHTMutableCopy(a);
    b[@"settings"][@"lastSyncAt"] = @42;
    b[@"deviceId"] = @"other";
    b[@"tasks"][1][@"attachments"] = @[];
    for (NSMutableArray *rows in @[b[@"tasks"][0][@"steps"], b[@"tasks"][0][@"attachments"], b[@"groups"], b[@"tasks"]])
        [rows exchangeObjectAtIndex:0 withObjectAtIndex:1];
    NSString *baseline = [MHTMerge fingerprintForDatabase:a];
    CHECK([baseline isEqual:[MHTMerge fingerprintForDatabase:b]]);
    b[@"tasks"][0][@"tags"] = @[@2, @1];
    CHECK(![baseline isEqual:[MHTMerge fingerprintForDatabase:b]]);
    b[@"tasks"][0][@"tags"] = @[@YES, @2];
    CHECK(![baseline isEqual:[MHTMerge fingerprintForDatabase:b]]);
    b[@"tasks"][0][@"tags"] = @[@1, @2];
    b[@"tasks"][1][@"steps"][0][@"future"] = [NSNull null];
    CHECK(![baseline isEqual:[MHTMerge fingerprintForDatabase:b]]);
    a[@"shared"][@"profile"] = @{@"value":@{}};
    CHECK(![baseline isEqual:[MHTMerge fingerprintForDatabase:a]]);
}

void MHTTestModels(NSDictionary *fixture) {
    TestRoundTrip(fixture);
    TestNormalization();
    TestEntityMerge();
    TestExtensions();
    TestOrdering();
    TestFingerprint();
}
