# iOS 6 Foundation boundary

All code lives in `apps/ios6/MacroHardTodo`, ARC, SDK 10.3 deployment iOS 6.0, no UIKit in the core. Use `NSJSONReadingMutableContainers` or deep mutable copies; preserve explicit `NSNull`. Models, mutations, sync and tests must share the same APIs. Do not apply a remote settings object locally. Preserve the raw settings of the downloaded document on upload (including `desktopWidgets`). See the shared `tests/fixtures/legacy-native-roundtrip.json`. No live WebDAV access in tests.

## Model + merge

`MHTModels.h` exports a base raw dictionary object, the complete named model family and C functions:

```objc
long long MHTNow(void); // epoch ms
NSString *MHTUUID(void); // UUID v4 string, no braces
id MHTMutableCopy(id value); // recursively mutable containers
NSMutableDictionary *MHTNewDatabase(void);
BOOL MHTNormalizeDatabase(NSMutableDictionary *db, NSError **error);
NSMutableDictionary *MHTFind(NSArray *rows, NSString *identifier); // active only
void MHTTouch(NSMutableDictionary *entity, NSString *deviceId); // monotonic
NSDictionary *MHTProfile(NSDictionary *db); // resolved display values, avatar optional
NSString *MHTListName(NSDictionary *list, NSString *language);
```

`MHTMerge.h` `+ (NSMutableDictionary *)mergeDatabaseLocal:(NSDictionary *)local remote:(NSDictionary *)remote;` and `+ (NSString *)fingerprintForDatabase:(NSDictionary *)db;`. Return independent mutable snapshots. Merge must retain unknown JSON, including future nested keys, without undoing deliberate clears of known fields. Do not use iOS 11 sortedKeys APIs.

## Storage

`MHTStore.h` class `MHTStore` owns `readonly NSString *root`, `readonly NSMutableDictionary *db`, `readonly NSMutableDictionary *secrets`, `readonly NSString *recoveryWarning`. `-initWithRoot:(NSString *)root error:(NSError **)error`, `- (BOOL)save:(NSError **)error`, `- (BOOL)saveSecrets:(NSError **)error`, `- (BOOL)replaceDatabase:(NSDictionary *)db error:(NSError **)error` (durable atomic install), `- (NSString *)attachmentPath:(NSString *)relPath`, `- (BOOL)writeAttachment:(NSData *)data relativePath:(NSString *)relPath error:(NSError **)error`, `- (NSDictionary *)importData:(NSData *)data name:(NSString *)name mime:(NSString *)mime error:(NSError **)error` returns attachment id/relPath/size/name/mime. `MHTLogger.h`: `+ (void)logAtRoot:(NSString *)root level:(NSString *)level scope:(NSString *)scope message:(NSString *)message`. Main thread owns mutable DB + secrets; worker only uses immutable snapshots, logger and file APIs. On failure never silently persist defaults over damaged data.

## Domain

`MHTDomain.h` exposes class methods: `+ (NSString *)today;`, `+ (NSArray *)tasksForView:(NSString *)view database:(NSDictionary *)db query:(NSString *)query today:(NSString *)today;`, `+ (NSArray *)sidebar:(NSDictionary *)db;` (`{kind:"list"|"group",id,listIds?:[]}` except pinned default), `+ (NSString *)plannedGroup:(NSDictionary *)task today:(NSString *)today;` (overdue/today/tomorrow/later), `+ (NSMutableDictionary *)createTask:(NSString *)text view:(NSString *)view database:(NSDictionary *)db today:(NSString *)today;`, `+ (NSMutableDictionary *)buildNextTask:(NSDictionary *)task database:(NSDictionary *)db today:(NSString *)today;` (both return detached task or nil), `+ (NSArray *)pendingRollover:(NSDictionary *)db today:(NSString *)today;` returns ids, `+ (void)applyRollover:(NSMutableDictionary *)db today:(NSString *)today accept:(BOOL)accept;`, `+ (NSArray *)reminderTimes:(NSDictionary *)task;` returns sorted epoch-ms numbers. Views are bare smart names or `list:<id>`. Use Foundation Gregorian calendar in local time and `mht_is_cn_statutory_workday`.

## Tests

Each owner provides its own assertion suite in `apps/ios6/tests/` as functions without main: `void MHTTestModels(NSDictionary *fixture)`, `void MHTTestStorage(NSDictionary *fixture)`, `void MHTTestDomain(NSDictionary *fixture)` in `test_models.m`, `test_storage.m`, `test_domain.m` respectively. Use `NSCAssert` or equivalent always-on checks, temp directories, no real user data. A subsequent integration runner calls them on macOS.
