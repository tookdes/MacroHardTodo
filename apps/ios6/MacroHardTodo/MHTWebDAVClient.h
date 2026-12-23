#import <Foundation/Foundation.h>

// Internal transport for MHTSyncEngine. One immutable account per operation.
// Requests block only the serial worker; current is a thread-safe generation check.
@interface MHTDAVResponse : NSObject
@property (nonatomic, readonly) NSInteger status;
@property (nonatomic, readonly, copy) NSString *etag;
@property (nonatomic, readonly, strong) NSData *body;
@end

@interface MHTWebDAVClient : NSObject
+ (BOOL)validateSettings:(NSDictionary *)settings secrets:(NSDictionary *)secrets error:(NSError **)error;
- (instancetype)initWithSettings:(NSDictionary *)settings secrets:(NSDictionary *)secrets
                         current:(BOOL (^)(void))current error:(NSError **)error;
- (BOOL)testConnection:(NSError **)error;
- (BOOL)createCollections:(NSError **)error;
- (BOOL)createAttachments:(NSError **)error;
- (MHTDAVResponse *)getDatabaseIfNoneMatch:(NSString *)etag error:(NSError **)error;
- (MHTDAVResponse *)putDatabase:(NSData *)body creating:(BOOL)creating etag:(NSString *)etag error:(NSError **)error;
- (NSData *)download:(NSString *)relativePath error:(NSError **)error;
- (BOOL)upload:(NSData *)data path:(NSString *)relativePath error:(NSError **)error;
@end

extern const NSUInteger MHTDAVLimit;
// Only fixed codes and numeric HTTP statuses cross the transport boundary.
NSError *MHTDAVError(NSString *reason);
