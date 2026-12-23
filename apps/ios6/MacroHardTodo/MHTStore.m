#import "MHTStore.h"
#import "MHTLogger.h"
#import "MHTModels.h"
#import <dispatch/dispatch.h>
#import <errno.h>
#import <fcntl.h>
#import <stdio.h>
#import <sys/stat.h>
#import <unistd.h>

static BOOL Fail(NSString *root, NSString *reason, NSError **error) {
    [MHTLogger logAtRoot:root level:@"ERROR" scope:@"ios.storage" message:reason];
    if (error) *error = [NSError errorWithDomain:@"MHTStore" code:1 userInfo:@{NSLocalizedDescriptionKey:reason}];
    return NO;
}

static BOOL Directory(NSString *path) {
    struct stat st;
    if (lstat(path.fileSystemRepresentation, &st)) {
        if (errno != ENOENT || ![[NSFileManager defaultManager] createDirectoryAtPath:path withIntermediateDirectories:YES
                                  attributes:@{NSFilePosixPermissions:@0700} error:NULL] || lstat(path.fileSystemRepresentation, &st)) return NO;
    }
    return S_ISDIR(st.st_mode) && chmod(path.fileSystemRepresentation, 0700) == 0;
}

// A dangling symlink, directory or unreadable entry is not a missing file.
static BOOL RegularOrMissing(NSString *path, BOOL *exists) {
    struct stat st;
    BOOL found = lstat(path.fileSystemRepresentation, &st) == 0;
    if (exists) *exists = found;
    return found ? S_ISREG(st.st_mode) && st.st_nlink == 1 : errno == ENOENT;
}

// Same-directory rename, with private permissions from the first byte. The
// named DB staging file may remain after a crash; never follow it on reopen.
static BOOL Install(NSData *data, NSString *path) {
    if (!data || !RegularOrMissing(path, NULL)) return NO;
    NSString *temp = [path stringByAppendingString:@".tmp"];
    if ([path.stringByDeletingLastPathComponent.lastPathComponent isEqual:@"attachments"]) {
        // A valid extensionless file and its .tmp sibling can both be attachments.
        temp = [path.stringByDeletingLastPathComponent stringByAppendingPathComponent:[@"." stringByAppendingString:MHTUUID()]];
    }
    BOOL stale;
    if (!RegularOrMissing(temp, &stale) || (stale && unlink(temp.fileSystemRepresentation))) return NO;
    int fd = open(temp.fileSystemRepresentation, O_WRONLY | O_CREAT | O_EXCL, 0600);
    if (fd < 0) return NO;
    NSUInteger offset = 0;
    while (offset < data.length) {
        ssize_t count = write(fd, (const char *)data.bytes + offset, MIN(data.length - offset, 1024u * 1024u));
        if (count < 0 && errno == EINTR) continue;
        if (count <= 0) break;
        offset += count;
    }
    BOOL ok = offset == data.length && !fsync(fd);
    if (close(fd)) ok = NO;
    if (ok && !rename(temp.fileSystemRepresentation, path.fileSystemRepresentation)) return YES;
    unlink(temp.fileSystemRepresentation);
    return NO;
}

static NSString *Stamp(NSString *pattern) {
    NSDateFormatter *formatter = [[NSDateFormatter alloc] init];
    formatter.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    formatter.dateFormat = pattern;
    return [formatter stringFromDate:[NSDate date]];
}

static NSArray *BackupNames(NSString *dir) {
    NSArray *files = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:dir error:NULL];
    NSPredicate *filter = [NSPredicate predicateWithFormat:@"SELF MATCHES %@", @"todo-[0-9]{4}-[0-9]{2}-[0-9]{2}\\.json"];
    return [[files filteredArrayUsingPredicate:filter] sortedArrayUsingSelector:@selector(compare:)];
}

// Match the Ubuntu bridge: validate configuration fields, not free-form task
// text or arbitrary entity extensions. Reject an unsafe DB without rewriting it.
static BOOL PublicConfig(id value, BOOL nested) {
    if ([value isKindOfClass:[NSArray class]]) {
        for (id item in value) if (!PublicConfig(item, YES)) return NO;
        return YES;
    }
    if (![value isKindOfClass:[NSDictionary class]]) return YES;
    static NSSet *localOnly, *credentials;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        localOnly = [NSSet setWithArray:@[@"webdavpassword", @"webdavpassphrase", @"webdavallowinsecure",
            @"lastetag", @"uploadedattachments", @"syncscope", @"syncfingerprint", @"syncencrypted"]];
        credentials = [NSSet setWithArray:@[@"password", @"passphrase", @"secret", @"secrets", @"token",
            @"accesstoken", @"refreshtoken", @"authorization", @"cookie", @"apikey", @"privatekey", @"credential"]];
    });
    for (NSString *key in value) {
        NSString *field = [[key.lowercaseString stringByReplacingOccurrencesOfString:@"_" withString:@""] stringByReplacingOccurrencesOfString:@"-" withString:@""];
        id child = value[key];
        if ([localOnly containsObject:field]) return NO;
        if ([field isEqual:@"webdavurl"] && [child isKindOfClass:[NSString class]]) {
            NSString *raw = [child stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
            NSURL *url = [NSURL URLWithString:raw];
            if (raw.length && (!url.host.length || url.user || url.password || url.query || url.fragment ||
                [raw rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:@"?#\\"]].location != NSNotFound)) return NO;
        }
        BOOL sensitive = [credentials containsObject:field];
        if (sensitive && child != [NSNull null] && ![child isKindOfClass:[NSDictionary class]]) return NO;
        if ((nested || sensitive) && !PublicConfig(child, YES)) return NO;
    }
    return YES;
}

BOOL MHTPublicJSON(id value) {
    return [value isKindOfClass:[NSDictionary class]] && PublicConfig(value, NO) && PublicConfig(value[@"settings"], YES);
}

static NSMutableDictionary *ReadObject(NSData *data) {
    id json = data ? [NSJSONSerialization JSONObjectWithData:data options:NSJSONReadingMutableContainers error:NULL] : nil;
    return [json isKindOfClass:[NSMutableDictionary class]] ? json : nil;
}

static BOOL ValidSecrets(NSDictionary *values) {
    for (NSString *key in @[@"webdavPassword", @"webdavPassphrase", @"lastEtag"]) {
        if (values[key] && ![values[key] isKindOfClass:[NSString class]]) return NO;
    }
    id allow = values[@"webdavAllowInsecure"];
    NSNumber *yes = @YES, *no = @NO;
    if (allow && allow != yes && allow != no) return NO;
    id uploaded = values[@"uploadedAttachments"];
    if (uploaded && ![uploaded isKindOfClass:[NSArray class]]) return NO;
    for (id item in uploaded) if (![item isKindOfClass:[NSString class]]) return NO;
    return values != nil;
}

@implementation MHTStore
- (instancetype)initWithRoot:(NSString *)root error:(NSError **)error {
    if (!(self = [super init])) return nil;
    _root = [root stringByStandardizingPath];
    if (!_root.isAbsolutePath || [_root isEqual:@"/"] || !Directory(_root) || !Directory([_root stringByAppendingPathComponent:@"attachments"])) {
        Fail(_root, @"Cannot prepare private storage", error);
        return nil;
    }
    NSString *secretPath = [_root stringByAppendingPathComponent:@"secrets.json"];
    BOOL exists;
    if (!RegularOrMissing(secretPath, &exists) || (exists && chmod(secretPath.fileSystemRepresentation, 0600))) {
        Fail(_root, @"Cannot protect secrets", error);
        return nil;
    }
    _secrets = exists ? ReadObject([NSData dataWithContentsOfFile:secretPath]) : [NSMutableDictionary dictionary];
    if (!ValidSecrets(_secrets)) {
        Fail(_root, @"Unreadable secrets; original retained", error);
        return nil;
    }
    if (!_secrets[@"webdavAllowInsecure"]) _secrets[@"webdavAllowInsecure"] = @NO;
    if (!_secrets[@"uploadedAttachments"]) _secrets[@"uploadedAttachments"] = [NSMutableArray array];

    NSString *path = [_root stringByAppendingPathComponent:@"todo-data.json"];
    NSData *data = nil;
    if (!RegularOrMissing(path, &exists) || (exists && !(data = [NSData dataWithContentsOfFile:path]))) {
        Fail(_root, @"Cannot read database", error);
        return nil;
    }
    if (!exists) {
        _db = MHTNewDatabase();
        if (![self save:error]) return nil;
    } else {
        _db = ReadObject(data);
        if (_db && !MHTPublicJSON(_db)) {
            Fail(_root, @"Private database fields; original retained", error);
            return nil;
        }
        if (!_db || !MHTNormalizeDatabase(_db, NULL)) {
            NSString *name = [NSString stringWithFormat:@"todo-data.corrupt-%@.json", Stamp(@"yyyyMMdd-HHmmss")];
            NSString *target = [_root stringByAppendingPathComponent:name];
            if (!RegularOrMissing(target, &exists) ||
                (exists ? ![data isEqualToData:[NSData dataWithContentsOfFile:target]] : !Install(data, target))) {
                Fail(_root, @"Cannot quarantine database; original retained", error);
                return nil;
            }
            _recoveryWarning = name;
            [MHTLogger logAtRoot:_root level:@"ERROR" scope:@"ios.storage" message:@"Corrupt database quarantined"];
            _db = nil;
            NSString *dir = [_root stringByAppendingPathComponent:@"backups"];
            if (Directory(dir)) {
                for (NSString *file in [BackupNames(dir) reverseObjectEnumerator]) {
                    NSString *backup = [dir stringByAppendingPathComponent:file];
                    if (!RegularOrMissing(backup, NULL)) continue;
                    NSMutableDictionary *candidate = ReadObject([NSData dataWithContentsOfFile:backup]);
                    if (candidate && MHTPublicJSON(candidate) && MHTNormalizeDatabase(candidate, NULL)) {
                        _db = candidate;
                        break;
                    }
                }
            }
            if (!_db) _db = MHTNewDatabase();
            // Keep the original in place until the first explicit save. Never
            // copy the corrupt bytes into the daily backup chain.
        }
    }
    return self;
}

- (BOOL)backupBeforeWriting:(NSString *)path {
    NSString *dir = [_root stringByAppendingPathComponent:@"backups"];
    if (!Directory(dir)) return NO;
    NSString *name = [NSString stringWithFormat:@"todo-%@.json", Stamp(@"yyyy-MM-dd")];
    NSString *target = [dir stringByAppendingPathComponent:name];
    BOOL exists;
    if (!RegularOrMissing(target, &exists)) return NO;
    if (!exists && !Install([NSData dataWithContentsOfFile:path], target)) return NO;
    NSArray *names = BackupNames(dir);
    if (!names) return NO;
    for (NSUInteger i = 0; i + 21 < names.count; i++) {
        NSString *old = [dir stringByAppendingPathComponent:names[i]];
        if (!RegularOrMissing(old, NULL) || unlink(old.fileSystemRepresentation)) return NO;
    }
    return YES;
}

- (BOOL)persist:(NSDictionary *)database error:(NSError **)error {
    if (![NSJSONSerialization isValidJSONObject:database] || !MHTPublicJSON(database)) return Fail(_root, @"Invalid or private database fields", error);
    NSData *bytes = [NSJSONSerialization dataWithJSONObject:database options:0 error:NULL];
    NSString *path = [_root stringByAppendingPathComponent:@"todo-data.json"];
    BOOL exists;
    if (!bytes || !RegularOrMissing(path, &exists)) return Fail(_root, @"Invalid database destination or JSON", error);
    if (exists && !_recoveryWarning && ![self backupBeforeWriting:path]) {
        [MHTLogger logAtRoot:_root level:@"WARN" scope:@"ios.storage" message:@"Daily backup or pruning failed"];
    }
    if (!Install(bytes, path)) return Fail(_root, @"Database install failed", error);
    _recoveryWarning = nil;
    return YES;
}

- (BOOL)save:(NSError **)error {
    if (!MHTNormalizeDatabase([_db mutableCopy], error)) {
        [MHTLogger logAtRoot:_root level:@"ERROR" scope:@"ios.storage" message:@"Invalid database structure"];
        return NO;
    }
    return [self persist:_db error:error];
}

- (BOOL)replaceDatabase:(NSDictionary *)db error:(NSError **)error {
    if (![db isKindOfClass:[NSDictionary class]] || ![NSJSONSerialization isValidJSONObject:db]) return Fail(_root, @"Invalid database", error);
    NSMutableDictionary *snapshot = [db mutableCopy];
    if (!MHTNormalizeDatabase(snapshot, error)) {
        [MHTLogger logAtRoot:_root level:@"ERROR" scope:@"ios.storage" message:@"Invalid replacement database"];
        return NO;
    }
    if (![self persist:snapshot error:error]) return NO;
    _db = snapshot;
    return YES;
}

- (BOOL)saveSecrets:(NSError **)error {
    if (![NSJSONSerialization isValidJSONObject:_secrets] || !ValidSecrets(_secrets)) return Fail(_root, @"Invalid secrets", error);
    NSData *bytes = [NSJSONSerialization dataWithJSONObject:_secrets options:0 error:NULL];
    return Install(bytes, [_root stringByAppendingPathComponent:@"secrets.json"]) || Fail(_root, @"Secrets install failed", error);
}

- (NSString *)attachmentPath:(NSString *)relPath {
    if (![relPath isKindOfClass:[NSString class]] || relPath.length > 250 ||
        [relPath rangeOfString:@"\\Aattachments/[a-zA-Z0-9_-]+(?:\\.[a-zA-Z0-9]+)?\\z" options:NSRegularExpressionSearch].location == NSNotFound) return nil;
    struct stat st;
    NSString *dir = [_root stringByAppendingPathComponent:@"attachments"];
    if (lstat(dir.fileSystemRepresentation, &st) || !S_ISDIR(st.st_mode)) return nil;
    NSString *path = [_root stringByAppendingPathComponent:relPath];
    return RegularOrMissing(path, NULL) ? path : nil;
}

- (BOOL)writeAttachment:(NSData *)data relativePath:(NSString *)relPath error:(NSError **)error {
    @synchronized (self) {
        NSString *path = [self attachmentPath:relPath];
        if (!path || !Install(data, path)) return Fail(_root, @"Invalid attachment path or write failure", error);
        return YES;
    }
}

- (NSDictionary *)importData:(NSData *)data name:(NSString *)name mime:(NSString *)mime error:(NSError **)error {
    NSString *identifier = MHTUUID();
    NSString *ext = name.pathExtension.lowercaseString;
    if (!ext.length || [ext rangeOfString:@"\\A[a-z0-9]{1,16}\\z" options:NSRegularExpressionSearch].location == NSNotFound) ext = @"bin";
    NSString *rel = [NSString stringWithFormat:@"attachments/%@.%@", identifier, ext];
    if (![self writeAttachment:data relativePath:rel error:error]) return nil;
    return @{@"id":identifier, @"relPath":rel, @"size":@(data.length), @"name":name.lastPathComponent ?: identifier,
             @"mime":mime ?: @"application/octet-stream"};
}
@end
