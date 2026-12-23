#import "MHTAppDelegate.h"
#import "MHTUI.h"
#import "MHTNotificationService.h"
#import "MHTListsViewController.h"
#import "MHTTasksViewController.h"
#import "MHTDetailViewController.h"

static NSString *RestoredView(NSDictionary *db) {
    NSString *view = db[@"settings"][@"lastView"];
    if ([view isKindOfClass:[NSString class]]) {
        if ([@[@"myday", @"tomorrow", @"important", @"planned", @"calendar", @"all", @"completed"] containsObject:view]) return view;
        if ([view hasPrefix:@"list:"] && MHTFind(db[@"lists"], [view substringFromIndex:5])) return view;
    }
    return @"myday";
}

@implementation MHTAppDelegate {
    UINavigationController *_master;
    UINavigationController *_detail;
    UIBarButtonItem *_listsButton;
    UIPopoverController *_popover;
    NSString *_promptDay;
    NSArray *_promptIDs;
    NSUInteger _syncCount;
    BOOL _syncAgain, _refreshQueued;
}

- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)options {
    self.window = [[UIWindow alloc] initWithFrame:[UIScreen mainScreen].bounds];
    NSString *root = [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Application Support/MacroHardTodo"];
    NSError *error = nil;
    _store = [[MHTStore alloc] initWithRoot:root error:&error];
    if (!_store) {
        // Never expose editable defaults after a failed database or secrets load.
        UIViewController *failure = [[UIViewController alloc] init];
        UILabel *label = [[UILabel alloc] initWithFrame:failure.view.bounds];
        label.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        label.textAlignment = NSTextAlignmentCenter;
        label.numberOfLines = 0;
        label.text = MHTText(@"无法打开本地数据。\n请检查存储空间后重新启动。", @"Cannot open local data.\nCheck free space and restart the app.");
        [failure.view addSubview:label];
        self.window.rootViewController = failure;
        [self.window makeKeyAndVisible];
        MHTShowError(error);
        return YES;
    }
    NSString *warning = _store.recoveryWarning;
    _engine = [[MHTSyncEngine alloc] initWithStore:_store];
    MHTListsViewController *lists = [[MHTListsViewController alloc] init];
    lists.title = MHTText(@"列表", @"Lists");
    _master = [[UINavigationController alloc] initWithRootViewController:lists];
    [MHTTheme styleNavigation:_master];
    if (UI_USER_INTERFACE_IDIOM() == UIUserInterfaceIdiomPad) {
        _detail = [[UINavigationController alloc] init];
        [MHTTheme styleNavigation:_detail];
        [self openTasks:RestoredView(_store.db) query:nil animated:NO];
        UISplitViewController *split = [[UISplitViewController alloc] init];
        split.delegate = self;
        split.viewControllers = @[_master, _detail];
        self.window.rootViewController = split;
    } else {
        self.window.rootViewController = _master;
        [self openTasks:RestoredView(_store.db) query:nil animated:NO];
    }
    [self.window makeKeyAndVisible];
    [self openReminder:options[UIApplicationLaunchOptionsLocalNotificationKey]];
    if (warning.length) {
        NSString *message = [MHTText(@"本地数据损坏，原文件已备份为：\n", @"Local data was damaged. The original was preserved as:\n") stringByAppendingString:warning];
        [[[UIAlertView alloc] initWithTitle:MHTText(@"数据恢复", @"Data Recovery") message:message delegate:nil
                          cancelButtonTitle:MHTText(@"好", @"OK") otherButtonTitles:nil] show];
    } else {
        [self resume];
    }
    [MHTNotificationService refresh:_store.db];
    return YES;
}

- (void)openTasks:(NSString *)view query:(NSString *)query animated:(BOOL)animated {
    MHTTasksViewController *tasks = [[MHTTasksViewController alloc] initWithView:view query:query];
    if (_detail) {
        if (_detail.isViewLoaded) [_detail.view endEditing:YES];
        tasks.navigationItem.leftBarButtonItem = _listsButton;
        [_detail setViewControllers:@[tasks] animated:NO];
        [_popover dismissPopoverAnimated:animated];
    } else {
        [_master pushViewController:tasks animated:animated];
    }
}

- (void)splitViewController:(UISplitViewController *)split willHideViewController:(UIViewController *)master
          withBarButtonItem:(UIBarButtonItem *)button forPopoverController:(UIPopoverController *)popover {
    _popover = popover;
    _listsButton = button;
    button.title = MHTText(@"列表", @"Lists");
    UIViewController *tasks = _detail.viewControllers[0];
    tasks.navigationItem.leftBarButtonItem = button;
}

- (void)splitViewController:(UISplitViewController *)split willShowViewController:(UIViewController *)master
  invalidatingBarButtonItem:(UIBarButtonItem *)button {
    UIViewController *tasks = _detail.viewControllers[0];
    tasks.navigationItem.leftBarButtonItem = nil;
    _listsButton = nil;
    _popover = nil;
}

- (void)openReminder:(UILocalNotification *)note {
    NSString *taskID = note.userInfo[@"taskId"];
    if (![taskID isKindOfClass:[NSString class]] || !MHTFind(_store.db[@"tasks"], taskID)) return;
    [_popover dismissPopoverAnimated:NO];
    UINavigationController *nav = _detail ?: _master;
    [nav.view endEditing:YES];
    MHTDetailViewController *controller = [[MHTDetailViewController alloc] initWithTaskID:taskID];
    [nav pushViewController:controller animated:NO];
}

- (void)application:(UIApplication *)application didReceiveLocalNotification:(UILocalNotification *)note {
    if (!_store) return;
    if (application.applicationState != UIApplicationStateActive) [self openReminder:note];
    else if (MHTFind(_store.db[@"tasks"], note.userInfo[@"taskId"])) {
        [[[UIAlertView alloc] initWithTitle:MHTText(@"提醒", @"Reminder") message:note.alertBody delegate:nil
                          cancelButtonTitle:MHTText(@"好", @"OK") otherButtonTitles:nil] show];
    }
    [MHTNotificationService refresh:_store.db];
}

// Delay observer reloads until the current table edit or responder callback has returned.
- (void)queueRefresh {
    if (_refreshQueued) return;
    _refreshQueued = YES;
    dispatch_async(dispatch_get_main_queue(), ^{
        self->_refreshQueued = NO;
        self->_listsButton.title = MHTText(@"列表", @"Lists");
        [MHTNotificationService refresh:self.store.db];
        [[NSNotificationCenter defaultCenter] postNotificationName:MHTDidChangeNotification object:self.store];
        [self checkRollover];
    });
}

- (BOOL)configured {
    NSDictionary *settings = _store.db[@"settings"];
    NSString *url = settings[@"webdavUrl"], *user = settings[@"webdavUser"];
    return [url isKindOfClass:[NSString class]] && url.length && [user isKindOfClass:[NSString class]] && user.length &&
           [_store.secrets[@"account"] isEqual:@[url, user]];
}

- (void)didSave {
    [self queueRefresh];
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(syncChanges) object:nil];
    if ([_store.db[@"settings"][@"webdavAutoSyncOnChange"] isEqual:@YES] && [self configured]) {
        [self performSelector:@selector(syncChanges) withObject:nil afterDelay:1.5];
    }
}

- (void)syncChanges {
    if (![_store.db[@"settings"][@"webdavAutoSyncOnChange"] isEqual:@YES] || ![self configured]) return;
    if (_syncCount) _syncAgain = YES;
    else [self runSync:nil];
}

- (void)runSync:(void (^)(NSError *))completion {
    // An overlapping manual refresh may return SYNC_BUSY. It must not cancel
    // the deferred upload for a local edit made after the initial snapshot.
    if (!_syncCount) [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(syncChanges) object:nil];
    _syncCount++;
    __weak NSDictionary *before = _store.db;
    [_engine sync:^(NSError *error) {
        self->_syncCount--;
        // A durable DB install can succeed even when saving the new ETag fails.
        if (!error || before != self.store.db) [self queueRefresh];
        if (error) MHTShowError(error);
        if (completion) completion(error);
        if (!self->_syncCount && self->_syncAgain) {
            self->_syncAgain = NO;
            [self syncChanges];
        }
    }];
}

// Single rollover owner for both panes. A sync can replace the list of tasks
// while a prompt is open; never apply a decision to a different set of IDs.
- (void)checkRollover {
    if (_promptDay || _store.recoveryWarning || [UIApplication sharedApplication].applicationState != UIApplicationStateActive) return;
    NSString *mode = _store.db[@"settings"][@"myDayRollover"];
    if (![mode isEqual:@"auto"] && ![mode isEqual:@"prompt"]) return;
    NSString *today = [MHTDomain today];
    NSArray *ids = [MHTDomain pendingRollover:_store.db today:today];
    if (!ids.count) return;
    if ([mode isEqual:@"auto"]) {
        [MHTDomain applyRollover:_store.db today:today accept:YES];
        MHTSave();
        return;
    }
    _promptDay = today;
    _promptIDs = ids;
    NSString *message = [NSString stringWithFormat:MHTText(@"将之前未完成的 %lu 项任务移到今天？", @"Carry %lu unfinished tasks into today?"), (unsigned long)ids.count];
    [[[UIAlertView alloc] initWithTitle:MHTText(@"我的一天", @"My Day") message:message delegate:self
                      cancelButtonTitle:MHTText(@"跳过", @"Skip") otherButtonTitles:MHTText(@"顺延", @"Carry Over"), nil] show];
}

- (void)alertView:(UIAlertView *)alertView clickedButtonAtIndex:(NSInteger)index {
    NSString *day = _promptDay;
    NSArray *ids = _promptIDs;
    _promptDay = nil;
    _promptIDs = nil;
    if (![day isEqual:[MHTDomain today]] || ![_store.db[@"settings"][@"myDayRollover"] isEqual:@"prompt"] ||
        ![ids isEqual:[MHTDomain pendingRollover:_store.db today:day]]) {
        [self checkRollover];
        return;
    }
    [MHTDomain applyRollover:_store.db today:day accept:index != alertView.cancelButtonIndex];
    MHTSave();
}

- (void)applicationDidBecomeActive:(UIApplication *)application {
    if (_store) [self checkRollover];
}

- (void)resume {
    if (!_store || _store.recoveryWarning) return;
    if (!_syncCount && [self configured]) [self runSync:nil];
}

- (void)applicationWillEnterForeground:(UIApplication *)application {
    if (!_store) return;
    [self queueRefresh];
    [self resume];
}

- (void)applicationSignificantTimeChange:(UIApplication *)application {
    if (_store) [self queueRefresh];
}

- (void)applicationDidEnterBackground:(UIApplication *)application {
    [self.window endEditing:YES];
    if (_store) [MHTNotificationService refresh:_store.db];
}
@end
