#import <Foundation/Foundation.h>
#import "MHTModels.h"
#import "MHTStore.h"
#import "MHTSyncEngine.h"
#import "mht_crypto.h"
#include <stdio.h>
#include <stdlib.h>

void MHTTestModels(NSDictionary *fixture);
void MHTTestDomain(NSDictionary *fixture);
void MHTTestStorage(NSDictionary *fixture);

#define CHECK(...) do { if (!(__VA_ARGS__)) { \
    fprintf(stderr, "FAIL %s:%d\n", __func__, __LINE__); exit(1); \
} } while (0)

static NSString *root;
static NSString *const password = @"dummy-password";
static NSString *const phrase = @"dummy-passphrase";
static NSString *Path(NSString *name) { return [root stringByAppendingPathComponent:name]; }
static BOOL Exists(NSString *name) { return [[NSFileManager defaultManager] fileExistsAtPath:Path(name)]; }
static void Signal(NSString *name) { CHECK([[NSData data] writeToFile:Path(name) atomically:YES]); }
static NSData *Read(NSString *path) {
    NSData *data = [NSData dataWithContentsOfFile:path];
    CHECK(data);
    return data;
}
static NSDictionary *JSON(NSData *data) {
    id object = [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL];
    CHECK([object isKindOfClass:[NSDictionary class]]);
    return object;
}

// NSDictionary equality alone treats JSON false/true as the numbers 0/1.
static BOOL SameJSON(id a, id b) {
    if ([a isKindOfClass:[NSDictionary class]]) {
        if (![b isKindOfClass:[NSDictionary class]] || [a count] != [b count]) return NO;
        for (NSString *key in a) if (!SameJSON(a[key], b[key])) return NO;
        return YES;
    }
    if ([a isKindOfClass:[NSArray class]]) {
        if (![b isKindOfClass:[NSArray class]] || [a count] != [b count]) return NO;
        for (NSUInteger i = 0; i < [a count]; i++) if (!SameJSON(a[i], b[i])) return NO;
        return YES;
    }
    NSNumber *yes = @YES, *no = @NO;
    return [a isEqual:b] && ((a == yes || a == no) == (b == yes || b == no));
}

// Run main-queue deliveries, including while the peer is holding a GET open.
static void Pump(BOOL (^finished)(void)) {
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:20];
    while (!finished()) {
        CHECK(deadline.timeIntervalSinceNow > 0);
        [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
    }
}

typedef void (^Completion)(NSError *);
static NSError *Await(void (^start)(Completion)) {
    __block BOOL done = NO, returned = NO;
    __block NSError *failure = nil;
    start(^(NSError *error) {
        CHECK([NSThread isMainThread] && returned && !done);
        failure = error;
        done = YES;
    });
    returned = YES;
    Pump(^BOOL{ return done; });
    return failure;
}

static NSError *Sync(MHTSyncEngine *engine) {
    return Await(^(Completion finish) { [engine sync:finish]; });
}
static MHTStore *Open(NSString *name) {
    MHTStore *store = [[MHTStore alloc] initWithRoot:Path(name) error:NULL];
    CHECK(store && !store.recoveryWarning);
    return store;
}
static NSDictionary *Config(NSString *url) {
    return @{@"webdavUrl":url, @"webdavUser":@"host", @"webdavPassword":password,
             @"webdavPassphrase":phrase, @"webdavAllowInsecure":@YES,
             @"webdavAutoSyncOnChange":@NO, @"webdavEncrypt":@NO};
}
static NSNumber *Edit(MHTStore *store, NSString *title) {
    NSMutableDictionary *task = MHTFind(store.db[@"tasks"], @"edit-me");
    CHECK(task);
    task[@"title"] = title;
    MHTTouch(task, store.db[@"deviceId"]);
    CHECK([store save:NULL]);
    return task[@"updatedAt"];
}

static void CheckEncryption(MHTStore *store, MHTSyncEngine *engine, NSString *wire, NSDictionary *expected) {
    // Format changes alone must trigger a PUT, even with an unchanged fingerprint.
    CHECK([engine configure:@{@"webdavEncrypt":@YES} error:NULL]);
    CHECK(!Sync(engine));
    NSData *encrypted = Read(wire), *key = [phrase dataUsingEncoding:NSUTF8StringEncoding];
    uint8_t *plain = NULL;
    size_t size = 0;
    CHECK(mht1_decrypt(key.bytes, key.length, encrypted.bytes, encrypted.length, &plain, &size));
    NSData *bytes = [NSData dataWithBytes:plain length:size];
    mht_crypto_free(plain, size);
    CHECK(SameJSON(JSON(bytes), expected));
    MHTStore *fresh = Open(@"encrypted-reader");
    MHTSyncEngine *reader = [[MHTSyncEngine alloc] initWithStore:fresh];
    CHECK([reader configure:Config(store.db[@"settings"][@"webdavUrl"]) error:NULL]);
    CHECK([reader configure:@{@"webdavEncrypt":@YES} error:NULL]);
    CHECK(!Sync(reader) && SameJSON(fresh.db[@"tasks"], expected[@"tasks"]));
    CHECK([Read(wire) isEqual:encrypted]);

    CHECK([engine configure:@{@"webdavPassphrase":@"wrong"} error:NULL]);
    NSDictionary *before = MHTMutableCopy(store.db);
    CHECK([Sync(engine).localizedDescription isEqual:@"ENCRYPTED_OR_INVALID_REMOTE"]);
    CHECK([store.db isEqual:before] && [Read(wire) isEqual:encrypted]);
    CHECK([engine configure:@{@"webdavPassphrase":phrase, @"webdavEncrypt":@NO} error:NULL]);
    CHECK(!Sync(engine));
    CHECK(SameJSON(JSON(Read(wire)), expected));
}

static void CheckFiles(MHTStore *store, MHTSyncEngine *engine, NSString *url, NSDictionary *fixture) {
    NSString *file = MHTFind(fixture[@"tasks"], @"rich-1")[@"attachments"][0][@"relPath"];
    NSString *avatar = fixture[@"shared"][@"profile"][@"value"][@"avatar"][@"relPath"];
    NSDictionary *files = @{file:[NSData dataWithBytes:"a\0b" length:3],
                            avatar:[NSData dataWithBytes:"\x89PNG" length:4]};
    for (NSString *rel in files) CHECK([store writeAttachment:files[rel] relativePath:rel error:NULL]);
    // New account cannot reuse any credentials, insecure opt-in or validators.
    CHECK(![engine configure:@{@"webdavUrl":url} error:NULL]);
    CHECK([engine configure:Config(url) error:NULL]);
    CHECK(![store.secrets[@"lastEtag"] length]);
    CHECK(!Sync(engine)); // 404 -> MKCOL chain -> conditional create -> binary PUTs
    CHECK(Exists(@"empty/MacroHardTodo/data.json"));
    MHTStore *reader = Open(@"reader");
    MHTSyncEngine *download = [[MHTSyncEngine alloc] initWithStore:reader];
    CHECK([download configure:Config(url) error:NULL]);
    CHECK(!Sync(download));
    for (NSString *rel in files) {
        NSString *marker = [@"get-" stringByAppendingString:rel.lastPathComponent];
        NSString *local = [reader attachmentPath:rel];
        CHECK([Read([Path(@"empty/MacroHardTodo") stringByAppendingPathComponent:rel]) isEqual:files[rel]]);
        CHECK([store.secrets[@"uploadedAttachments"] containsObject:rel]);
        CHECK(!Exists(marker) && ![[NSFileManager defaultManager] fileExistsAtPath:local]);
        CHECK(!Await(^(Completion done) { [download ensureAttachment:rel completion:done]; }));
        CHECK(Exists(marker) && [Read(local) isEqual:files[rel]]);
    }
    // Purging a peer tombstone must also remove the stale live row from the
    // reader, even after a second sync with the already-purged wire snapshot.
    NSString *wire = Path(@"empty/MacroHardTodo/data.json");
    NSMutableDictionary *peer = MHTMutableCopy(JSON(Read(wire)));
    [MHTFind(peer[@"tasks"], @"event-1") addEntriesFromDictionary:@{@"updatedAt":@100, @"deletedAt":@1}];
    CHECK([[NSJSONSerialization dataWithJSONObject:peer options:0 error:NULL] writeToFile:wire atomically:YES]);
    for (int i = 0; i < 2; ++i) {
        CHECK(!Sync(download));
        CHECK([reader.db[@"tasks"] count] == 2 && !MHTFind(reader.db[@"tasks"], @"event-1"));
        CHECK(SameJSON(reader.db[@"tasks"], JSON(Read(wire))[@"tasks"]));
    }
}

static void CheckRejectedSync(MHTStore *store, MHTSyncEngine *engine, NSString *wire) {
    NSDictionary *before = MHTMutableCopy(store.db), *cache = MHTMutableCopy(store.secrets);
    NSData *original = Read(wire);
    NSMutableDictionary *peer = MHTMutableCopy(JSON(original));
    peer[@"settings"][@"futureSettings"][@"access_token"] = @"dummy-private";
    NSData *unsafe = [NSJSONSerialization dataWithJSONObject:peer options:0 error:NULL];
    CHECK([unsafe writeToFile:wire atomically:YES]);
    CHECK([Sync(engine).localizedDescription isEqual:@"ENCRYPTED_OR_INVALID_REMOTE"]);
    CHECK([Read(wire) isEqual:unsafe] && SameJSON(store.db, before) && SameJSON(store.secrets, cache));
    CHECK([original writeToFile:wire atomically:YES]);
    Signal(@"defer-put");
    CHECK([Sync(engine).localizedDescription isEqual:@"WEBDAV_HTTP_202"] && Exists(@"202"));
    CHECK([Read(wire) isEqual:original] && SameJSON(store.db, before) && SameJSON(store.secrets, cache));
    Signal(@"weak-conflict");
    CHECK([Sync(engine).localizedDescription isEqual:@"WEBDAV_CONFLICT"] && Exists(@"weak-served"));
    CHECK(!Exists(@"unexpected-put") && [Read(wire) isEqual:original]);
    CHECK(SameJSON(store.db, before) && SameJSON(store.secrets, cache));
    CHECK([[NSFileManager defaultManager] removeItemAtPath:Path(@"weak-served") error:NULL]);
    Signal(@"reject-put");
    CHECK([Sync(engine).localizedDescription isEqual:@"WEBDAV_HTTP_207"] && Exists(@"207"));
    CHECK([Read(wire) isEqual:original] && SameJSON(store.db, before) && SameJSON(store.secrets, cache));
}

static void TestDAV(NSDictionary *fixture, NSString *base) {
    NSString *wire = Path(@"dav/MacroHardTodo/data.json");
    NSString *url = [base stringByAppendingString:@"/dav"];
    MHTStore *store = Open(@"client");
    MHTSyncEngine *engine = [[MHTSyncEngine alloc] initWithStore:store];
    CHECK(![engine configure:@{@"webdavUrl":url, @"webdavUser":@"host"} error:NULL]);
    CHECK([engine configure:Config(url) error:NULL]);
    CHECK(!Await(^(Completion done) { [engine testConnection:done]; }) && Exists(@"probed"));
    NSString *device = store.db[@"deviceId"];
    CHECK(!Sync(engine));
    CHECK([store.db[@"deviceId"] isEqual:device] && ![device isEqual:fixture[@"deviceId"]]);
    CHECK([store.db[@"settings"][@"webdavUrl"] isEqual:url] && !store.db[@"settings"][@"desktopWidgets"]);
    for (NSString *key in @[@"tasks", @"lists", @"groups", @"shared", @"futureRoot"])
        CHECK([store.db[key] isEqual:fixture[key]]);
    CHECK([JSON(Read(wire)) isEqual:fixture]);
    NSNumber *stamp = Edit(store, @"After");
    CHECK(stamp.longLongValue > 20);
    engine = nil;
    store = Open(@"client");
    engine = [[MHTSyncEngine alloc] initWithStore:store];
    CHECK([store.secrets[@"webdavPassword"] isEqual:password] && [store.secrets[@"webdavPassphrase"] isEqual:phrase]);
    NSString *local = [[NSString alloc] initWithData:Read(Path(@"client/todo-data.json")) encoding:NSUTF8StringEncoding];
    CHECK(local && [local rangeOfString:password].location == NSNotFound && [local rangeOfString:phrase].location == NSNotFound);
    CheckRejectedSync(store, engine, wire);
    CHECK(!Sync(engine));
    NSMutableDictionary *expected = MHTMutableCopy(fixture);
    expected[@"deviceId"] = device;
    NSMutableDictionary *edited = MHTFind(expected[@"tasks"], @"edit-me");
    [edited addEntriesFromDictionary:@{@"title":@"After", @"updatedBy":device, @"updatedAt":stamp}];
    CHECK(SameJSON(JSON(Read(wire)), expected));
    Signal(@"throttle");
    CHECK(!Sync(engine) && Exists(@"429") && Exists(@"304"));
    CHECK([[NSString stringWithContentsOfFile:Path(@"backoff") encoding:NSASCIIStringEncoding error:NULL] doubleValue] >= 1.95);
    CheckEncryption(store, engine, wire, expected);

    Signal(@"conflict");
    edited[@"updatedAt"] = Edit(store, @"Local edit");
    edited[@"title"] = @"Local edit";
    CHECK(!Sync(engine) && Exists(@"412"));
    [MHTFind(expected[@"tasks"], @"event-1") addEntriesFromDictionary:
        @{@"title":@"Peer edit", @"updatedAt":@42, @"updatedBy":@"peer"}];
    expected[@"settings"][@"peerOnly"] = @[[NSNull null], @NO];
    CHECK(SameJSON(JSON(Read(wire)), expected) && [store.db[@"tasks"] isEqual:expected[@"tasks"]]);
    CHECK(!store.db[@"settings"][@"peerOnly"]);

    Signal(@"pause");
    CHECK(!Await(^(Completion done) {
        [engine sync:done];
        Pump(^BOOL{ return Exists(@"waiting"); });
        CHECK([Sync(engine).localizedDescription isEqual:@"SYNC_BUSY"]);
        edited[@"updatedAt"] = Edit(store, @"In flight");
        edited[@"title"] = @"In flight";
        CHECK([[NSFileManager defaultManager] removeItemAtPath:Path(@"pause") error:NULL]);
    }));
    CHECK([store.db[@"tasks"] isEqual:expected[@"tasks"]]);
    CHECK(!Sync(engine) && SameJSON(JSON(Read(wire)), expected));
    CheckFiles(store, engine, [base stringByAppendingString:@"/empty"], fixture);
}

int main(int argc, char **argv) {
    @autoreleasepool {
        CHECK(argc == 4);
        NSDictionary *fixture = JSON(Read([NSString stringWithUTF8String:argv[1]]));
        root = [NSString stringWithUTF8String:argv[2]];
        MHTTestModels(fixture);
        MHTTestDomain(fixture);
        MHTTestStorage(fixture);
        TestDAV(fixture, [NSString stringWithFormat:@"http://127.0.0.1:%d", atoi(argv[3])]);
        puts("PASS: Foundation and loopback WebDAV");
    }
    return 0;
}
