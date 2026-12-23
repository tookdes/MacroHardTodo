#import <Foundation/Foundation.h>

@interface MHTLogger : NSObject
+ (void)logAtRoot:(NSString *)root level:(NSString *)level scope:(NSString *)scope message:(NSString *)message;
@end
