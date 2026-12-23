#import <Foundation/Foundation.h>
@class MHTStore;

// Use one engine per store. All entry points and completions are main-thread;
// completions are asynchronous, once per call, nil on success. Errors expose
// fixed identifiers (or WEBDAV_HTTP_<status>) for UI localization, not URLs.
@interface MHTSyncEngine : NSObject
- (instancetype)initWithStore:(MHTStore *)store;
// Partial update: webdavUrl/User/Password/Passphrase are strings;
// webdavEncrypt/AllowInsecure/AutoSyncOnChange are booleans. Omit credentials
// to retain them on the same account; empty string or NSNull clears them.
// Changing URL or user resets omitted credentials, flags, sync time and cache.
// Use this method, not direct store edits, for ALL account changes. Successful
// configuration invalidates work in progress (completion: CONFIG_CHANGED).
- (BOOL)configure:(NSDictionary *)config error:(NSError **)error;
- (void)testConnection:(void (^)(NSError *error))completion;
// A second concurrent sync returns SYNC_BUSY. On success reload store.db;
// edits made in flight are preserved and will upload on the next sync.
- (void)sync:(void (^)(NSError *error))completion;
// Includes profile avatars. Pass the full attachments/<id>.<ext> relative path.
// Cached files work offline. Read via store.attachmentPath: after success.
- (void)ensureAttachment:(NSString *)relPath completion:(void (^)(NSError *error))completion;
// Includes queued probes and downloads, not just database synchronization.
@property (nonatomic, readonly) BOOL running;
@end
