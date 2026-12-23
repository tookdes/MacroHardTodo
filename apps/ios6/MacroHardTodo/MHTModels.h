#import <Foundation/Foundation.h>

// Each model owns an independent JSON snapshot. Serialize raw directly.
@interface MHTModel : NSObject
@property (nonatomic, strong, readonly) NSMutableDictionary *raw;
- (instancetype)initWithRaw:(NSDictionary *)raw;
@end

@interface MHTDB : MHTModel @end
@interface MHTSettings : MHTModel @end
@interface MHTTaskList : MHTModel @end
@interface MHTTaskGroup : MHTModel @end
@interface MHTTask : MHTModel @end
@interface MHTStep : MHTModel @end
@interface MHTAttachment : MHTModel @end
@interface MHTSharedValue : MHTModel @end
@interface MHTSharedProfile : MHTModel @end
@interface MHTListTheme : MHTModel @end
@interface MHTThemeImage : MHTModel @end
@interface MHTTaskReminder : MHTModel @end
@interface MHTRecurrenceRule : MHTModel @end
@interface MHTTaskTimeblock : MHTModel @end

long long MHTNow(void);
NSString *MHTUUID(void);
id MHTMutableCopy(id value);
NSMutableDictionary *MHTNewDatabase(void);
BOOL MHTNormalizeDatabase(NSMutableDictionary *db, NSError **error);
NSMutableDictionary *MHTFind(NSArray *rows, NSString *identifier);
void MHTTouch(NSMutableDictionary *entity, NSString *deviceId);
NSDictionary *MHTProfile(NSDictionary *db);
NSString *MHTListName(NSDictionary *list, NSString *language);
