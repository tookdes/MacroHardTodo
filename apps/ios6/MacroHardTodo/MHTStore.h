#import <Foundation/Foundation.h>

// Reject unsafe documents intact; never delete unknown keys to make them safe.
BOOL MHTPublicJSON(id value);

@interface MHTStore : NSObject
@property (nonatomic, copy, readonly) NSString *root;
// Mutable state belongs to the main thread. File-only APIs may run on workers.
@property (nonatomic, strong, readonly) NSMutableDictionary *db;
@property (nonatomic, strong, readonly) NSMutableDictionary *secrets;
@property (nonatomic, copy, readonly) NSString *recoveryWarning;

- (instancetype)initWithRoot:(NSString *)root error:(NSError **)error;
- (BOOL)save:(NSError **)error;
- (BOOL)saveSecrets:(NSError **)error;
- (BOOL)replaceDatabase:(NSDictionary *)db error:(NSError **)error;
- (NSString *)attachmentPath:(NSString *)relPath;
- (BOOL)writeAttachment:(NSData *)data relativePath:(NSString *)relPath error:(NSError **)error;
- (NSDictionary *)importData:(NSData *)data name:(NSString *)name mime:(NSString *)mime error:(NSError **)error;
@end
