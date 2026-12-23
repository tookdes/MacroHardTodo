#import "MHTStore.h"
#import "MHTLogger.h"
#import "MHTModels.h"
#import <stdio.h>
#import <stdlib.h>
#import <sys/stat.h>
#import <unistd.h>

// Keep the host checks active even when NS_BLOCK_ASSERTIONS is set.
#define CHECK(...) do { if (!(__VA_ARGS__)) { fprintf(stderr, "storage check failed: %s:%d\n", __FILE__, __LINE__); abort(); } } while (0)

static NSString *ReadText(NSString *path) {
    NSString *text = [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:NULL];
    CHECK(text);
    return text;
}

static void CheckLogger(NSString *root) {
    NSString *path = [root stringByAppendingPathComponent:@"logs/app.log"];
    [MHTLogger logAtRoot:root level:@"warn" scope:@"ios.test\nline"
                message:@"GET https://user:hide1@example.org/path\r\nBasic hide2== bearer hide3 {\"webdavPassphrase\":\"hide4 with spaces\"}"];
    NSString *text = ReadText(path);
    CHECK([text rangeOfString:@"[WARN] [ios.test line] GET https://example.org/path"].location != NSNotFound);
    CHECK([text rangeOfString:@"hide"].location == NSNotFound);
    CHECK([text componentsSeparatedByString:@"\n"].count == 2);
    for (NSString *field in @[@"privateKey", @"password", @"api_key", @"accessToken", @"Cookie", @"webdavPassword", @"Authorization"]) {
        [MHTLogger logAtRoot:root level:@"ERROR" scope:@"ios.test" message:[field stringByAppendingString:@" = hide5 long value"]];
    }
    CHECK([ReadText(path) rangeOfString:@"hide"].location == NSNotFound);
    NSData *full = [NSMutableData dataWithLength:512 * 1024];
    for (int i = 0; i < 2; i++) {
        CHECK([full writeToFile:path atomically:YES]);
        [MHTLogger logAtRoot:root level:@"INFO" scope:@"ios.test" message:@"after rotation"];
        CHECK([ReadText(path) hasSuffix:@"after rotation\n"]);
        CHECK([[NSData dataWithContentsOfFile:[path stringByAppendingString:@".1"]] isEqualToData:full]);
    }
    CHECK(![[NSFileManager defaultManager] fileExistsAtPath:[path stringByAppendingString:@".2"]]);
}

static void CheckBinaries(MHTStore *store, NSString *secretPath) {
    NSData *bytes = [NSData dataWithBytes:"\0\xff\x01" length:3];
    NSDictionary *file = [store importData:bytes name:@"../Photo.JPG" mime:@"image/jpeg" error:NULL];
    CHECK([file[@"name"] isEqual:@"Photo.JPG"] && [file[@"size"] isEqual:@3]);
    CHECK([file[@"relPath"] isEqual:[NSString stringWithFormat:@"attachments/%@.jpg", file[@"id"]]]);
    CHECK([[NSData dataWithContentsOfFile:[store attachmentPath:file[@"relPath"]]] isEqualToData:bytes]);
    for (NSString *bad in @[@"../secrets.json", @"attachments/../secrets.json", @"attachments/", @"attachments//a",
                             @"attachments/a\\b", @"attachments/%2e%2e", @"attachments/x?y", @"attachments/a\n", @"/attachments/file"]) {
        CHECK(![store attachmentPath:bad]);
        CHECK(![store writeAttachment:bytes relativePath:bad error:NULL]);
    }
    NSString *link = [store attachmentPath:@"attachments/evil.png"];
    CHECK(link && !symlink(secretPath.fileSystemRepresentation, link.fileSystemRepresentation));
    CHECK(![store attachmentPath:@"attachments/evil.png"]);
    CHECK(![store writeAttachment:bytes relativePath:@"attachments/evil.png" error:NULL]);
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *dir = link.stringByDeletingLastPathComponent;
    CHECK([fm removeItemAtPath:dir error:NULL]);
    CHECK(!symlink(store.root.fileSystemRepresentation, dir.fileSystemRepresentation));
    CHECK(![store attachmentPath:@"attachments/secrets.json"]);
    CHECK(!unlink(dir.fileSystemRepresentation));
}

void MHTTestStorage(NSDictionary *fixture) {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *root = [NSTemporaryDirectory() stringByAppendingPathComponent:MHTUUID()];
    MHTStore *store = [[MHTStore alloc] initWithRoot:root error:NULL];
    CHECK(store && MHTFind(store.db[@"lists"], @"list_default"));
    struct stat st;
    CHECK(!stat(root.fileSystemRepresentation, &st) && (st.st_mode & 0777) == 0700);
    CheckLogger(root);
    NSString *path = [root stringByAppendingPathComponent:@"todo-data.json"];
    NSString *secretPath = [root stringByAppendingPathComponent:@"secrets.json"];
    CHECK([store.secrets[@"webdavAllowInsecure"] isEqual:@NO]);
    [store.secrets addEntriesFromDictionary:@{@"webdavPassword":@"hide-password", @"webdavPassphrase":@"hide-phrase",
        @"lastEtag":@"hide-etag", @"uploadedAttachments":@[@"hide-upload"], @"webdavAllowInsecure":@YES}];
    CHECK([store saveSecrets:NULL] && [store saveSecrets:NULL]);
    CHECK(!stat(secretPath.fileSystemRepresentation, &st) && (st.st_mode & 0777) == 0600);
    CheckBinaries(store, secretPath);
    CHECK([[[[MHTStore alloc] initWithRoot:root error:NULL] secrets] isEqual:store.secrets]);

    NSData *original = [NSData dataWithContentsOfFile:path];
    NSString *dir = [root stringByAppendingPathComponent:@"backups"];
    CHECK([fm createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:NULL]);
    for (int day = 1; day <= 23; day++) {
        NSString *name = [NSString stringWithFormat:@"todo-2000-01-%02d.json", day];
        CHECK([original writeToFile:[dir stringByAppendingPathComponent:name] atomically:YES]);
    }
    NSString *keep = [dir stringByAppendingPathComponent:@"notes.json"];
    CHECK([original writeToFile:keep atomically:YES]);
    CHECK([store replaceDatabase:fixture error:NULL]);
    CHECK([fm fileExistsAtPath:keep]);
    NSArray *names = [[fm contentsOfDirectoryAtPath:dir error:NULL] sortedArrayUsingSelector:@selector(compare:)];
    CHECK(names.count == 22 && [names[1] isEqual:@"todo-2000-01-04.json"]);
    NSString *daily = [dir stringByAppendingPathComponent:[names lastObject]];
    CHECK([[NSData dataWithContentsOfFile:daily] isEqualToData:original]);
    store.db[@"localEdit"] = @YES;
    store.db[@"settings"][@"token"] = @{@"label":@"design-only"};
    NSMutableDictionary *edited = MHTFind(store.db[@"tasks"], @"edit-me");
    edited[@"notes"] = @"See https://example.invalid/docs?token=placeholder";
    edited[@"futureOnEdited"][@"secret"] = @"game mechanic";
    CHECK([store save:NULL]);
    CHECK([[NSData dataWithContentsOfFile:daily] isEqualToData:original]);
    store = [[MHTStore alloc] initWithRoot:root error:NULL];
    CHECK([store.db[@"futureRoot"] isEqual:fixture[@"futureRoot"]] && [store.db[@"localEdit"] boolValue]);
    CHECK([ReadText(path) rangeOfString:@"hide-"].location == NSNotFound);
    CHECK([store.db[@"settings"][@"token"][@"label"] isEqual:@"design-only"]);
    CHECK([MHTFind(store.db[@"tasks"], @"edit-me") isEqual:edited]);
    NSData *good = [NSData dataWithContentsOfFile:path];
    for (id unsafe in @[@"dummy-private", @{@"access_token":@"dummy-private"}]) {
        store.db[@"settings"][@"token"] = unsafe;
        CHECK(![store save:NULL] && [[NSData dataWithContentsOfFile:path] isEqualToData:good]);
    }
    store.db[@"settings"][@"token"] = @{@"label":@"design-only"};
    for (NSString *key in store.secrets) {
        store.db[@"settings"][key] = store.secrets[key];
        CHECK(![store save:NULL]);
        [store.db[@"settings"] removeObjectForKey:key];
    }
    for (NSString *url in @[@"https://user:hide-pass@example.org/dav", @"https://example.org/dav?signature=hide-pass"]) {
        store.db[@"settings"][@"webdavUrl"] = url;
        CHECK(![store save:NULL]);
        CHECK([[NSData dataWithContentsOfFile:path] isEqualToData:good]);
    }
    [store.db[@"settings"] removeObjectForKey:@"webdavUrl"];
    CHECK([ReadText([root stringByAppendingPathComponent:@"logs/app.log"]) rangeOfString:@"hide-"].location == NSNotFound);
    NSString *temp = [path stringByAppendingString:@".tmp"];
    CHECK([fm createDirectoryAtPath:temp withIntermediateDirectories:NO attributes:nil error:NULL]);
    NSError *error = nil;
    CHECK(![store replaceDatabase:MHTNewDatabase() error:&error] && error && store.db[@"localEdit"]);
    CHECK([[NSData dataWithContentsOfFile:path] isEqualToData:good]);
    CHECK([fm removeItemAtPath:temp error:NULL]);

    NSData *broken = [@"{broken" dataUsingEncoding:NSUTF8StringEncoding];
    CHECK([broken writeToFile:path atomically:YES]);
    store = [[MHTStore alloc] initWithRoot:root error:NULL];
    CHECK([store.recoveryWarning hasPrefix:@"todo-data.corrupt-"]);
    CHECK([[NSData dataWithContentsOfFile:[root stringByAppendingPathComponent:store.recoveryWarning]] isEqualToData:broken]);
    CHECK([[NSData dataWithContentsOfFile:path] isEqualToData:broken]);
    CHECK([store.db[@"deviceId"] isEqual:[NSJSONSerialization JSONObjectWithData:original options:0 error:NULL][@"deviceId"]]);
    CHECK([store save:NULL] && [[NSData dataWithContentsOfFile:daily] isEqualToData:original]);
    CHECK([broken writeToFile:secretPath atomically:YES]);
    CHECK(![[MHTStore alloc] initWithRoot:root error:NULL]);
    CHECK([[NSData dataWithContentsOfFile:secretPath] isEqualToData:broken]);
    CHECK([fm removeItemAtPath:root error:NULL]);
}
