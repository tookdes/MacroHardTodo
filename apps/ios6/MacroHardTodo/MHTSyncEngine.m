#import "MHTSyncEngine.h"
#import "MHTWebDAVClient.h"
#import "MHTLogger.h"
#import "MHTMerge.h"
#import "MHTModels.h"
#import "MHTStore.h"
#import "../CoreC/mht_crypto.h"
#import <CommonCrypto/CommonDigest.h>
#import <dispatch/dispatch.h>

static BOOL Fail(NSError **error, NSString *code) {
    if (error) *error = MHTDAVError(code);
    return NO;
}

static NSDictionary *Object(id value) {
    return [value isKindOfClass:[NSDictionary class]] ? value : nil;
}

static NSString *Text(id value) {
    return [value isKindOfClass:[NSString class]] ? value : @"";
}

static NSArray *Account(NSDictionary *settings) {
    return @[Text(settings[@"webdavUrl"]), Text(settings[@"webdavUser"])];
}

static NSMutableDictionary *EmptySecrets(void) {
    return [@{@"webdavAllowInsecure":@NO, @"uploadedAttachments":@[]} mutableCopy];
}

// Persist a digest, not the canonicalized task text or a passphrase verifier.
static NSString *CacheKey(NSDictionary *db) {
    NSData *bytes = [[MHTMerge fingerprintForDatabase:db] dataUsingEncoding:NSUTF8StringEncoding];
    unsigned char digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(bytes.bytes, (CC_LONG)bytes.length, digest);
    NSMutableString *hex = [NSMutableString string];
    for (NSUInteger i = 0; i < sizeof digest; i++) [hex appendFormat:@"%02x", digest[i]];
    return hex;
}

static NSMutableDictionary *Decode(NSData *body, NSData *password, BOOL *encrypted,
                                   NSDictionary **rawSettings, NSError **error) {
    id json = [NSJSONSerialization JSONObjectWithData:body options:NSJSONReadingMutableContainers error:NULL];
    *encrypted = !json;
    if (!json && password.length) {
        NSString *text = [[NSString alloc] initWithData:body encoding:NSUTF8StringEncoding];
        NSData *payload = [[text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]]
            dataUsingEncoding:NSUTF8StringEncoding];
        uint8_t *plain = NULL;
        size_t length = 0;
        if (payload.length && mht1_decrypt(password.bytes, password.length, payload.bytes, payload.length, &plain, &length)) {
            NSData *data = [NSData dataWithBytes:plain length:length];
            mht_crypto_free(plain, length);
            json = [NSJSONSerialization JSONObjectWithData:data options:NSJSONReadingMutableContainers error:NULL];
        }
    }
    if (Object(json) && MHTPublicJSON(json)) {
        // Keep an independent wire snapshot before any local defaults/migrations.
        *rawSettings = MHTMutableCopy(json[@"settings"] ?: @{});
        if (MHTNormalizeDatabase(json, NULL)) return json;
    }
    Fail(error, @"ENCRYPTED_OR_INVALID_REMOTE");
    return nil;
}

static NSData *Encode(NSDictionary *merged, NSDictionary *settings, NSData *password, NSError **error) {
    NSMutableDictionary *wire = MHTMutableCopy(merged);
    wire[@"settings"] = MHTMutableCopy(settings ?: @{});
    NSData *bytes = MHTPublicJSON(wire) ? [NSJSONSerialization dataWithJSONObject:wire options:0 error:NULL] : nil;
    if (!bytes || bytes.length > MHTDAVLimit) {
        Fail(error, bytes ? @"WEBDAV_TOO_LARGE" : @"WEBDAV_INVALID_DB");
        return nil;
    }
    if (!password) return bytes;
    char *payload = NULL;
    size_t length = 0;
    if (!mht1_encrypt(password.bytes, password.length, bytes.bytes, bytes.length, &payload, &length)) {
        Fail(error, @"MHT1_ENCRYPT_FAILED");
        return nil;
    }
    NSData *result = [NSData dataWithBytes:payload length:length];
    mht_crypto_free(payload, length);
    return result;
}

static void AddFile(NSMutableSet *files, id item, MHTStore *store) {
    NSDictionary *row = Object(item);
    if ([row[@"deletedAt"] isKindOfClass:[NSNumber class]] && [row[@"deletedAt"] longLongValue] > 0) return;
    if ([store attachmentPath:row[@"relPath"]]) [files addObject:row[@"relPath"]];
}

static NSSet *FileReferences(NSDictionary *db, MHTStore *store) {
    NSMutableSet *files = [NSMutableSet set];
    for (NSDictionary *task in db[@"tasks"]) {
        NSArray *items = task[@"attachments"];
        if ([items isKindOfClass:[NSArray class]]) for (id item in items) AddFile(files, item, store);
    }
    for (NSDictionary *list in db[@"lists"]) AddFile(files, Object(list[@"theme"])[@"image"], store);
    for (NSDictionary *entry in [db[@"shared"] allValues]) {
        NSDictionary *value = Object(entry[@"value"]);
        AddFile(files, value[@"avatar"], store);
        AddFile(files, value[@"image"], store);
    }
    return files;
}

static BOOL UploadFiles(MHTWebDAVClient *client, MHTStore *store, NSDictionary *db, NSMutableSet *known, BOOL ready) {
    NSSet *files = FileReferences(db, store);
    [known intersectSet:files];
    for (NSString *rel in files) {
        @autoreleasepool {
            if ([known containsObject:rel]) continue;
            NSString *path = [store attachmentPath:rel];
            if (!path) return NO;
            if (![[NSFileManager defaultManager] fileExistsAtPath:path]) continue; // lazy remote asset
            NSDictionary *attributes = [[NSFileManager defaultManager] attributesOfItemAtPath:path error:NULL];
            if (!attributes || [attributes fileSize] > MHTDAVLimit) return NO;
            NSData *data = [NSData dataWithContentsOfFile:path options:NSDataReadingMappedIfSafe error:NULL];
            if (!data || (!ready && ![client createAttachments:NULL])) return NO;
            ready = YES;
            if (![client upload:data path:rel error:NULL]) return NO;
            [known addObject:rel];
        }
    }
    return YES;
}

// Cache the merged wire state, but return the peer snapshot for the live
// merge. Re-merging the purged result would resurrect local copies of rows
// whose winning remote tombstone just expired. A 412 replaces the peer.
static NSDictionary *Synchronize(MHTWebDAVClient *client, MHTStore *store, NSDictionary *local,
                                 NSMutableDictionary *secrets, NSError **error) {
    BOOL encrypt = [local[@"settings"][@"webdavEncrypt"] isEqual:@YES];
    NSData *password = [Text(secrets[@"webdavPassphrase"]) dataUsingEncoding:NSUTF8StringEncoding];
    NSArray *scope = Account(local[@"settings"]);
    BOOL same = [secrets[@"syncScope"] isEqual:scope];
    NSMutableSet *known = [NSMutableSet setWithArray:same ? secrets[@"uploadedAttachments"] ?: @[] : @[]];
    // Encrypted snapshots must be authenticated again, even with an unchanged
    // ETag. Format transitions and outstanding local edits also force full GET.
    BOOL clean = same && !encrypt && [secrets[@"syncEncrypted"] isEqual:@NO] &&
        [secrets[@"syncFingerprint"] isEqual:CacheKey(local)];
    NSString *tag = clean ? secrets[@"lastEtag"] : nil;
    NSDictionary *merged = local, *remote = local;
    BOOL created = NO;
    for (NSUInteger attempt = 0; attempt < 2; attempt++) {
        MHTDAVResponse *get = [client getDatabaseIfNoneMatch:attempt ? nil : tag error:error];
        if (!get) return nil;
        if (get.status == 304) break; // transport verified the actual condition
        tag = get.etag;
        created = get.status == 404;
        NSDictionary *settings = nil;
        if (created && !attempt) {
            if (![client createCollections:error]) return nil;
            [known removeAllObjects];
        } else if (get.status == 200 && (!attempt || [tag hasPrefix:@"\""])) {
            BOOL wasEncrypted;
            remote = Decode(get.body, password, &wasEncrypted, &settings, error);
            if (!remote) return nil;
            merged = [MHTMerge mergeDatabaseLocal:local remote:remote];
            if (wasEncrypted == encrypt && [[MHTMerge fingerprintForDatabase:merged]
                isEqual:[MHTMerge fingerprintForDatabase:remote]]) break;
        } else {
            Fail(error, @"WEBDAV_CONFLICT");
            return nil;
        }
        NSData *bytes = Encode(merged, settings, encrypt ? password : nil, error);
        if (!bytes) return nil;
        MHTDAVResponse *put = [client putDatabase:bytes creating:created etag:tag error:error];
        if (!put) return nil;
        if (put.status != 412) { tag = put.etag; break; }
        if (attempt) { Fail(error, @"WEBDAV_CONFLICT"); return nil; }
    }
    // Do not discard a successful DB merge on a binary failure. Retry missing
    // files even on the next 304; only successful PUTs enter the known set.
    if (!UploadFiles(client, store, merged, known, created))
        [MHTLogger logAtRoot:store.root level:@"WARN" scope:@"ios.sync" message:@"Attachment upload deferred"];
    secrets[@"syncScope"] = scope;
    secrets[@"syncEncrypted"] = @(encrypt);
    secrets[@"syncFingerprint"] = CacheKey(merged);
    secrets[@"lastEtag"] = tag ?: @"";
    secrets[@"uploadedAttachments"] = [known allObjects];
    return remote;
}

typedef NS_ENUM(NSUInteger, MHTOperation) { MHTProbe, MHTSync, MHTDownload };

@interface MHTSyncEngine ()
@property (atomic) NSUInteger generation;
@end

@implementation MHTSyncEngine {
    MHTStore *_store;
    dispatch_queue_t _queue;
    NSUInteger _pending;
    BOOL _syncing;
}

- (instancetype)initWithStore:(MHTStore *)store {
    if ((self = [super init])) {
        _store = store;
        _queue = dispatch_queue_create("com.macrohardtodo.webdav", DISPATCH_QUEUE_SERIAL);
        // A crash between atomic file installs or a restored backup must not
        // bind credentials (including TLS opt-in) to a different account.
        if (![store.secrets[@"account"] isEqual:Account(store.db[@"settings"])])
            [store.secrets setDictionary:EmptySecrets()];
    }
    return self;
}

- (BOOL)running { return _pending != 0; }

- (BOOL)configure:(NSDictionary *)config error:(NSError **)error {
    if (!Object(config)) return Fail(error, @"INVALID_CONFIG");
    NSMutableDictionary *settings = [_store.db[@"settings"] mutableCopy];
    NSArray *credentials = @[@"webdavPassword", @"webdavPassphrase"];
    NSArray *flags = @[@"webdavEncrypt", @"webdavAutoSyncOnChange"];
    for (NSString *key in config) {
        id value = config[key];
        if ([key isEqual:@"webdavUrl"] || [key isEqual:@"webdavUser"]) {
            if (![value isKindOfClass:[NSString class]]) return Fail(error, @"INVALID_CONFIG");
            settings[key] = [value stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        } else if ([credentials containsObject:key]) {
            if (value != [NSNull null] && ![value isKindOfClass:[NSString class]]) return Fail(error, @"INVALID_CONFIG");
        } else if ([flags containsObject:key] || [key isEqual:@"webdavAllowInsecure"]) {
            if (![value isKindOfClass:[NSNumber class]] || (![value isEqual:@YES] && ![value isEqual:@NO]))
                return Fail(error, @"INVALID_CONFIG");
        } else return Fail(error, @"INVALID_CONFIG");
    }
    NSArray *account = Account(settings);
    BOOL changed = ![account isEqual:Account(_store.db[@"settings"])] || ![account isEqual:_store.secrets[@"account"]];
    NSMutableDictionary *next = changed ? EmptySecrets() : [_store.secrets mutableCopy];
    next[@"account"] = account;
    if (changed) [settings removeObjectForKey:@"lastSyncAt"];
    for (NSString *key in flags) if (changed || config[key]) settings[key] = @([config[key] boolValue]);
    if (config[@"webdavAllowInsecure"]) next[@"webdavAllowInsecure"] = @([config[@"webdavAllowInsecure"] boolValue]);
    for (NSString *key in credentials) {
        if (!config[key]) continue;
        NSString *value = Text(config[key]);
        if (value.length) next[key] = [value copy];
        else [next removeObjectForKey:key];
    }
    if (![MHTWebDAVClient validateSettings:settings secrets:next error:error]) return NO;
    NSDictionary *previous = [_store.secrets copy];
    [_store.secrets setDictionary:next];
    if (![_store saveSecrets:error]) { [_store.secrets setDictionary:previous]; return NO; }
    NSMutableDictionary *db = [_store.db mutableCopy];
    db[@"settings"] = settings;
    if (![_store replaceDatabase:db error:error]) {
        [_store.secrets setDictionary:previous];
        if (![_store saveSecrets:NULL]) return Fail(error, @"CONFIG_ROLLBACK_FAILED");
        return NO;
    }
    self.generation++;
    _syncing = NO;
    return YES;
}

- (BOOL)install:(NSDictionary *)result secrets:(NSDictionary *)secrets error:(NSError **)error {
    NSMutableDictionary *db = [MHTMerge mergeDatabaseLocal:_store.db remote:result];
    db[@"settings"][@"lastSyncAt"] = @(MHTNow());
    if (![_store replaceDatabase:db error:error]) return NO;
    NSDictionary *previous = [_store.secrets copy];
    [_store.secrets setDictionary:secrets];
    if ([_store saveSecrets:error]) return YES;
    [_store.secrets setDictionary:previous];
    return NO;
}

- (void)start:(MHTOperation)operation path:(NSString *)relative completion:(void (^)(NSError *))completion {
    if (operation == MHTSync && _syncing) {
        dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(MHTDAVError(@"SYNC_BUSY")); });
        return;
    }
    if (operation == MHTSync) _syncing = YES;
    _pending++;
    NSUInteger generation = self.generation;
    BOOL (^current)(void) = ^BOOL{ return generation == self.generation; };
    NSDictionary *local = operation == MHTSync ? MHTMutableCopy(_store.db) : nil;
    NSDictionary *settings = local ? local[@"settings"] : MHTMutableCopy(_store.db[@"settings"]);
    NSMutableDictionary *secrets = MHTMutableCopy(_store.secrets);
    MHTStore *store = _store;
    NSString *rel = [relative copy];
    dispatch_async(_queue, ^{
        @autoreleasepool {
            NSError *error = nil;
            NSDictionary *result = nil;
            NSData *file = nil;
            NSString *path = operation == MHTDownload ? [store attachmentPath:rel] : nil;
            if (!current()) error = MHTDAVError(@"CONFIG_CHANGED");
            else if (operation == MHTDownload && !path) error = MHTDAVError(@"ATTACHMENT_PATH");
            else if (!path || ![[NSFileManager defaultManager] fileExistsAtPath:path]) {
                MHTWebDAVClient *client = [[MHTWebDAVClient alloc] initWithSettings:settings secrets:secrets current:current error:&error];
                if (client) {
                    if (operation == MHTSync) result = Synchronize(client, store, local, secrets, &error);
                    else if (operation == MHTProbe) [client testConnection:&error];
                    else file = [client download:rel error:&error];
                }
            }
            dispatch_async(dispatch_get_main_queue(), ^{
                NSError *failure = error;
                if (!current() || ![Account(settings) isEqual:Account(store.db[@"settings"])]) failure = MHTDAVError(@"CONFIG_CHANGED");
                else if (!failure && result) [self install:result secrets:secrets error:&failure];
                else if (!failure && file && ![[NSFileManager defaultManager] fileExistsAtPath:path])
                    [store writeAttachment:file relativePath:rel error:&failure];
                if (operation == MHTSync && current()) self->_syncing = NO;
                self->_pending--;
                if (failure || operation == MHTSync) [MHTLogger logAtRoot:store.root level:failure ? @"WARN" : @"INFO"
                    scope:@"ios.sync" message:failure ? @"WebDAV operation failed" : @"Sync finished"];
                if (completion) completion(failure);
            });
        }
    });
}

- (void)testConnection:(void (^)(NSError *))completion { [self start:MHTProbe path:nil completion:completion]; }
- (void)sync:(void (^)(NSError *))completion { [self start:MHTSync path:nil completion:completion]; }
- (void)ensureAttachment:(NSString *)relPath completion:(void (^)(NSError *))completion {
    [self start:MHTDownload path:relPath completion:completion];
}
@end
