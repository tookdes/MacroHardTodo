#import <UIKit/UIKit.h>
#import "MHTModels.h"
#import "MHTDomain.h"
#import "MHTStore.h"
#import "MHTSyncEngine.h"
#import "MHTTheme.h"
#import "MHTI18n.h"
#import "MHTSound.h"

// Main thread only. Re-fetch by ID after sync; never retain a mutable row across it.
MHTStore *MHTCurrentStore(void);
MHTSyncEngine *MHTSync(void);
BOOL MHTSave(void);
void MHTRunSync(void (^completion)(NSError *error));
void MHTShowError(NSError *error);
extern NSString * const MHTDidChangeNotification;
BOOL MHTSetCompleted(NSString *taskID, BOOL completed);
UIToolbar *MHTKeyboardToolbar(UIView *view);
void MHTOpenTasks(NSString *view, NSString *query);
