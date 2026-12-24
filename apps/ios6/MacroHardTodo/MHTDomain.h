#import <Foundation/Foundation.h>

@interface MHTDomain : NSObject
+ (NSString *)today;
+ (NSArray *)tasksForView:(NSString *)view database:(NSDictionary *)db query:(NSString *)query today:(NSString *)today;
+ (NSArray *)sidebar:(NSDictionary *)db;
+ (NSString *)plannedGroup:(NSDictionary *)task today:(NSString *)today;
// Detached and mutable. The caller owns the append and persistence transaction.
+ (NSMutableDictionary *)createTask:(NSString *)text view:(NSString *)view database:(NSDictionary *)db today:(NSString *)today;
+ (NSMutableDictionary *)buildNextTask:(NSDictionary *)task database:(NSDictionary *)db today:(NSString *)today;
+ (NSArray *)pendingRollover:(NSDictionary *)db today:(NSString *)today;
+ (void)applyRollover:(NSMutableDictionary *)db today:(NSString *)today accept:(BOOL)accept;
// Distinct local schedule instants, in ascending Unix milliseconds (including past times).
+ (NSArray *)reminderTimes:(NSDictionary *)task;
// Sets importance in place. Like core toggleImportance, a newly starred task moves
// ahead of its live list siblings unless settings.moveStarredToTop is false.
+ (void)setTask:(NSMutableDictionary *)task starred:(BOOL)starred database:(NSDictionary *)db;
@end
