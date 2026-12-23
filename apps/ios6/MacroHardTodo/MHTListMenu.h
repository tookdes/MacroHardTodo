#import "MHTUI.h"

// A controller owns one menu. Callbacks capture IDs, never index paths or mutable rows.
@interface MHTListMenu : NSObject
@property (nonatomic, readonly) BOOL visible;
- (void)choose:(NSString *)title options:(NSArray *)options destructive:(NSInteger)index
          from:(UIView *)anchor selected:(void (^)(NSInteger index))selected;
- (void)ask:(NSString *)title message:(NSString *)message initial:(NSString *)initial
     accept:(NSString *)accept reply:(void (^)(BOOL accepted, NSString *text))reply;
@end

static inline NSString *ListString(id value) {
    return [value isKindOfClass:[NSString class]] ? value : nil;
}
static inline NSNumber *ListNumber(id value) {
    return [value isKindOfClass:[NSNumber class]] ? value : nil;
}
static inline NSArray *ListArray(id value) {
    return [value isKindOfClass:[NSArray class]] ? value : @[];
}
static inline NSDictionary *ListDict(id value) {
    return [value isKindOfClass:[NSDictionary class]] ? value : nil;
}
static inline BOOL ListLive(NSDictionary *row) {
    return ListDict(row) && ListNumber(row[@"deletedAt"]).longLongValue <= 0;
}
static inline NSString *ListViewTitle(NSString *view) {
    if ([view hasPrefix:@"list:"]) {
        return MHTListName(MHTFind(MHTCurrentStore().db[@"lists"], [view substringFromIndex:5]), MHTLanguage());
    }
    return @{@"myday":MHTText(@"我的一天", @"My Day"), @"tomorrow":MHTText(@"明天", @"Tomorrow"),
             @"important":MHTText(@"重要", @"Important"), @"planned":MHTText(@"计划内", @"Planned"),
             @"calendar":MHTText(@"日历", @"Calendar"), @"all":MHTText(@"全部", @"All"),
             @"completed":MHTText(@"已完成", @"Completed")}[view];
}
static inline double ListNextOrder(NSArray *rows, NSString *listID) {
    double order = 0;
    for (NSDictionary *row in rows) {
        if (ListLive(row) && (!listID || [row[@"listId"] isEqual:listID]))
            order = MAX(order, ListNumber(row[@"order"]).doubleValue + 1);
    }
    return order;
}
