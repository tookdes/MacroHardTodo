# UIKit coordination / iOS 6.0 ARC

Read `research/foundation.md` and actual headers. Use the real store. On save, do not replace whole objects from rows, and re-find by ID after every async callback (sync replaces the DB). Skip NSNull before sending selectors. Keep user data as data. No iOS 7+ APIs; `UIImage` stretch via `resizableImageWithCapInsets:`, no modern layout, colors, alerts or NSURLSession. No synthetic user uploads.

## Shared UIKit interfaces

`MHTUI.h` (app delegate owner) imports UIKit, MHTModels/Domain/Store/SyncEngine/Theme/I18n/Sound. It declares the following functions, supplied by MHTUI.m. No other controllers implement duplicate globals.

```objc
MHTStore *MHTCurrentStore(void);
MHTSyncEngine *MHTSync(void);
BOOL MHTSave(void); // save current edits, show errors, notify, reschedule notifications and auto sync
void MHTRunSync(void (^completion)(NSError *error)); // optional callback, refresh notification, alert on error
void MHTShowError(NSError *error);
extern NSString * const MHTDidChangeNotification; // local save or successful sync, avoid recursive saves
BOOL MHTSetCompleted(NSString *taskID, BOOL completed); // handles repeat, touch, save, audio
UIToolbar *MHTKeyboardToolbar(UIView *view); // Done ends editing on view
```

MHTI18n.h declares `NSString *MHTLanguage(void)` (zh-CN/en, resolving system preference) and `NSString *MHTText(NSString *zh, NSString *en)` for paired static strings. MHTTheme.h class methods `+ (void)styleNavigation:(UINavigationController *)nav;`, `+ (UIView *)linenBackground;`, `+ (UIView *)leatherBackground;`, `+ (UIImage *)paperRow;` (48 pt, preserve x44/46 double red lines), `+ (UIColor *)accent:(NSString *)hex;`, `+ (void)styleAvatar:(UIImageView *)image;`, `+ (void)styleEmbossed:(UILabel *)label;`. `MHTSound.h` `+ (void)playStep:(BOOL)isStep;` respects settings. MHTNotificationService schedules from MHTDomain's reminderTimes on changes, sets badge.

- MHTListsViewController subclass UITableViewController, `-init`, opens tasks via `void MHTOpenTasks(NSString *view, NSString *query)` declared by MHTUI.h; implementation in app owner, pushes on phone, replaces detail on tablet. Use `MHTSettingsViewController`, `MHTProfileViewController` via `-init`. App owner handles tablet popover button. No reverse push.
- MHTTasksViewController subclass UITableViewController `-initWithView:(NSString *)view query:(NSString *)query;` updates `settings.lastView` for non-search pages. Opens `MHTDetailViewController` via `-initWithTaskID:(NSString *)taskID;`.
- `MHTSettingsViewController`, `MHTWebDAVViewController`, `MHTProfileViewController` are UITableViewController subclasses `-init` returning Grouped. Access `MHTSync()` methods `-configure:error:` (takes dictionary keys webdavUrl, webdavUser, webdavPassword, webdavPassphrase, webdavEncrypt, webdavAllowInsecure, webdavAutoSyncOnChange; omit unchanged secrets), `-testConnection:(void (^)(NSError *error))completion`, `-ensureAttachment:(NSString *)relPath completion:(void (^)(NSError *error))completion`; main-thread callbacks. `MHTRunSync` for user sync. Save individual profile changes to BOTH settings and shared.profile, preserve untouched unknown fields, clear avatar on request, refresh `updatedAt` and `updatedBy`.
- All files under apps/ios6/MacroHardTodo, one class per .h/.m pair. Avoid table reloads while the keyboard is active. Use native iPad popover anchors for photos/actions.
