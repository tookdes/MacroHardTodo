#import <Foundation/Foundation.h>

@interface MHTMerge : NSObject
+ (NSMutableDictionary *)mergeDatabaseLocal:(NSDictionary *)local remote:(NSDictionary *)remote;
+ (NSString *)fingerprintForDatabase:(NSDictionary *)db;
@end
