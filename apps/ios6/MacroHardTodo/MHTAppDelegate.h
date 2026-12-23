#import <UIKit/UIKit.h>
@class MHTStore, MHTSyncEngine;

@interface MHTAppDelegate : UIResponder <UIApplicationDelegate, UISplitViewControllerDelegate, UIAlertViewDelegate>
@property (nonatomic, strong) UIWindow *window;
@property (nonatomic, strong, readonly) MHTStore *store;
@property (nonatomic, strong, readonly) MHTSyncEngine *engine;
- (void)openTasks:(NSString *)view query:(NSString *)query animated:(BOOL)animated;
- (void)didSave;
- (void)runSync:(void (^)(NSError *error))completion;
@end
