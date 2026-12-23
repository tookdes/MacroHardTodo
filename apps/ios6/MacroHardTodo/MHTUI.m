#import "MHTUI.h"
#import "MHTAppDelegate.h"

NSString * const MHTDidChangeNotification = @"MHTDidChangeNotification";

static MHTAppDelegate *App(void) { return (MHTAppDelegate *)[UIApplication sharedApplication].delegate; }
MHTStore *MHTCurrentStore(void) { return App().store; }
MHTSyncEngine *MHTSync(void) { return App().engine; }
void MHTOpenTasks(NSString *view, NSString *query) { [App() openTasks:view query:query animated:YES]; }
void MHTRunSync(void (^completion)(NSError *)) { [App() runSync:completion]; }

void MHTShowError(NSError *error) {
    if (!error) return;
    NSString *message = MHTText(@"操作失败，请重试。", @"The operation failed. Please try again.");
    if ([error.domain isEqual:@"MHTStore"] || [error.domain isEqual:@"MHTModels"]) {
        message = MHTText(@"无法读写本地数据。请检查可用空间及备份。", @"Cannot read or write local data. Check free space and backups.");
    } else if ([error.domain isEqual:@"MHTWebDAV"]) {
        // Transport errors are fixed codes, never interpolate request URLs or credentials.
        NSString *code = error.localizedDescription;
        NSDictionary *messages = @{
            @"CONFIG_MISSING":MHTText(@"请先在设置中配置 WebDAV。", @"Configure WebDAV in Settings first."),
            @"CONFIG_CHANGED":MHTText(@"同步设置已更改，请重试。", @"Sync settings changed. Please try again."),
            @"SYNC_BUSY":MHTText(@"正在同步。", @"Sync is already running."),
            @"WEBDAV_URL":MHTText(@"请检查 WebDAV 地址。", @"Check the WebDAV address."),
            @"WEBDAV_AUTH":MHTText(@"请检查 WebDAV 账号和密码。", @"Check your WebDAV username and password."),
            @"WEBDAV_HTTPS_REQUIRED":MHTText(@"请使用安全的 HTTPS 地址。", @"Use a secure HTTPS address."),
            @"WEBDAV_CONFLICT":MHTText(@"远端数据已更改，请重新同步。", @"Remote data changed. Please sync again."),
            @"MHT1_PASSPHRASE_REQUIRED":MHTText(@"请输入加密口令。", @"Enter an encryption passphrase."),
            @"ENCRYPTED_OR_INVALID_REMOTE":MHTText(@"无法读取远端数据，请检查口令及文件。", @"Cannot read remote data. Check the passphrase and file.")
        };
        message = messages[code] ?: [MHTText(@"WebDAV 操作失败：", @"WebDAV operation failed: ") stringByAppendingString:code];
    }
    [[[UIAlertView alloc] initWithTitle:MHTText(@"错误", @"Error") message:message delegate:nil
                      cancelButtonTitle:MHTText(@"好", @"OK") otherButtonTitles:nil] show];
}

BOOL MHTSave(void) {
    NSError *error = nil;
    if (![MHTCurrentStore() save:&error]) {
        MHTShowError(error);
        return NO;
    }
    [App() didSave];
    return YES;
}

BOOL MHTSetCompleted(NSString *taskID, BOOL completed) {
    NSMutableDictionary *db = MHTCurrentStore().db;
    NSMutableDictionary *task = MHTFind(db[@"tasks"], taskID);
    if (!task || [task[@"kind"] isEqual:@"event"]) return NO;
    if ([task[@"completed"] isEqual:@YES] == completed) return YES;
    NSDictionary *original = [task copy];
    NSMutableDictionary *next = completed ? [MHTDomain buildNextTask:task database:db today:[MHTDomain today]] : nil;
    task[@"completed"] = @(completed);
    if (completed) task[@"completedAt"] = @(MHTNow());
    else [task removeObjectForKey:@"completedAt"];
    MHTTouch(task, db[@"deviceId"]);
    if (next) [db[@"tasks"] addObject:next];
    if (!MHTSave()) {
        [task setDictionary:original];
        if (next) [db[@"tasks"] removeObjectIdenticalTo:next];
        return NO;
    }
    if (completed) [MHTSound playStep:NO];
    return YES;
}

// UIKit retains the accessory through the editor. The return edge must be weak.
@interface MHTInputToolbar : UIToolbar
@property (nonatomic, weak) UIView *editingView;
@end
@implementation MHTInputToolbar
- (void)finish:(id)sender { [self.editingView endEditing:YES]; }
@end

UIToolbar *MHTKeyboardToolbar(UIView *view) {
    MHTInputToolbar *toolbar = [[MHTInputToolbar alloc] init];
    toolbar.editingView = view;
    toolbar.barStyle = UIBarStyleBlackOpaque;
    toolbar.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    toolbar.items = @[
        [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemFlexibleSpace target:nil action:NULL],
        [[UIBarButtonItem alloc] initWithTitle:MHTText(@"完成", @"Done") style:UIBarButtonItemStyleDone target:toolbar action:@selector(finish:)]
    ];
    [toolbar sizeToFit];
    return toolbar;
}
