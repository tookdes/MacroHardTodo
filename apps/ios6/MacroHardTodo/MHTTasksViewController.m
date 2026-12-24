#import "MHTTasksViewController.h"
#import "MHTListMenu.h"
#import "MHTDetailViewController.h"

static const CGFloat PaperHeight = 48;
static BOOL IsEvent(NSDictionary *task) { return [task[@"kind"] isEqual:@"event"]; }
static BOOL IsStarred(NSDictionary *task) { return [task[@"importance"] isEqual:@"high"]; }
static BOOL IsDone(NSDictionary *task) { return [task[@"completed"] isEqual:@YES]; }
static NSMutableDictionary *Task(NSString *key) { return MHTFind(MHTCurrentStore().db[@"tasks"], key); }

@interface MHTTasksViewController () <UITextFieldDelegate, UIGestureRecognizerDelegate>
@property (nonatomic, copy) NSString *swipeID;
@property (nonatomic, copy) NSString *page;
@property (nonatomic, copy) NSString *query;
@property (nonatomic, copy) NSArray *rows;
@property (nonatomic, strong) UITextField *entry;
@property (nonatomic, strong) UIImageView *entryHeader;
@property (nonatomic, strong) MHTListMenu *menu;
@property (nonatomic, strong) NSDateFormatter *clock;
@property (nonatomic, strong) UIImage *paper;
@property (nonatomic, assign) CGFloat paperWidth;
@property (nonatomic, assign) BOOL paperDark;
@property (nonatomic, assign) BOOL deferred;
@end

@implementation MHTTasksViewController
- (instancetype)initWithView:(NSString *)view query:(NSString *)query {
    self = [super initWithStyle:UITableViewStylePlain];
    if (self) {
        _page = [view hasPrefix:@"smart:"] ? [view substringFromIndex:6] : [view copy];
        _query = [query copy];
        _menu = [[MHTListMenu alloc] init];
    }
    return self;
}
- (void)dealloc { [[NSNotificationCenter defaultCenter] removeObserver:self]; }
- (NSString *)viewKey { return [self.page hasPrefix:@"list:"] ? self.page : [@"smart:" stringByAppendingString:self.page]; }

- (void)viewDidLoad {
    [super viewDidLoad];
    self.tableView.separatorStyle = UITableViewCellSeparatorStyleNone;
    self.tableView.rowHeight = PaperHeight;
    self.tableView.alwaysBounceVertical = YES;
    self.paperDark = [MHTTheme isDark];
    self.paper = [MHTTheme paperRow];
    self.clock = [[NSDateFormatter alloc] init];
    self.clock.calendar = [[NSCalendar alloc] initWithCalendarIdentifier:NSGregorianCalendar];
    self.clock.dateFormat = @"MM/dd HH:mm";
    self.refreshControl = [[UIRefreshControl alloc] init];
    [self.refreshControl addTarget:self action:@selector(sync) forControlEvents:UIControlEventValueChanged];
    UILongPressGestureRecognizer *hold = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(held:)];
    hold.delegate = self;
    [self.tableView addGestureRecognizer:hold];
    if (!self.query.length && ![self.page isEqual:@"completed"]) {
        // Keep the field out of reusable cells: only the rows below it change on Return.
        CGFloat width = self.tableView.bounds.size.width;
        UIImageView *header = [[UIImageView alloc] initWithFrame:CGRectMake(0, 0, width, PaperHeight)];
        header.image = self.paper;
        header.userInteractionEnabled = YES;
        self.entryHeader = header;
        UIButton *plus = [UIButton buttonWithType:UIButtonTypeCustom];
        plus.frame = CGRectMake(0, 0, 44, PaperHeight);
        plus.titleLabel.font = [UIFont boldSystemFontOfSize:26];
        [plus setTitle:@"＋" forState:UIControlStateNormal];
        [plus setTitleColor:[MHTTheme accent:nil] forState:UIControlStateNormal];
        [plus addTarget:self action:@selector(add) forControlEvents:UIControlEventTouchUpInside];
        [header addSubview:plus];
        self.entry = [[UITextField alloc] initWithFrame:CGRectMake(56, 0, width-64, PaperHeight)];
        self.entry.autoresizingMask = UIViewAutoresizingFlexibleWidth;
        self.entry.contentVerticalAlignment = UIControlContentVerticalAlignmentCenter;
        self.entry.font = [UIFont systemFontOfSize:16];
        self.entry.clearButtonMode = UITextFieldViewModeWhileEditing;
        self.entry.enablesReturnKeyAutomatically = YES;
        self.entry.delegate = self;
        self.entry.inputAccessoryView = MHTKeyboardToolbar(self.view);
        [header addSubview:self.entry];
        self.tableView.tableHeaderView = header;
    }
    for (NSString *notification in @[MHTDidChangeNotification, UIApplicationDidBecomeActiveNotification,
                                     UIApplicationSignificantTimeChangeNotification])
        [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(changed:) name:notification object:nil];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self reload];
    NSMutableDictionary *settings = MHTCurrentStore().db[@"settings"];
    if (!self.query.length && ![self.page isEqual:settings[@"lastView"]]) {
        settings[@"lastView"] = self.page;
        MHTSave();
    }
}
// The app delegate applies rollover once for both panes. Its save refreshes us.
- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    [self.view endEditing:YES];
}
- (void)changed:(NSNotification *)note {
    if (!self.view.window) return;
    if (self.entry.isFirstResponder || self.swipeID) { self.deferred = YES; return; }
    [self reload];
}
- (void)sync {
    __weak MHTTasksViewController *weakSelf = self;
    MHTRunSync(^(NSError *error) {
        [weakSelf.refreshControl endRefreshing];
    });
}

- (void)add {
    if (!self.entry.text.length) { [self.entry becomeFirstResponder]; return; }
    [self textFieldShouldReturn:self.entry];
}
- (BOOL)textFieldShouldReturn:(UITextField *)field {
    if (field.markedTextRange) return NO;
    NSMutableDictionary *db = MHTCurrentStore().db;
    NSString *page = [self.page isEqual:@"calendar"] ? @"planned" : self.page;
    NSMutableDictionary *task = [MHTDomain createTask:field.text view:page database:db today:[MHTDomain today]];
    if (!task) return NO;
    [db[@"tasks"] addObject:task];
    if (!MHTSave()) { [db[@"tasks"] removeObjectIdenticalTo:task]; return NO; }
    field.text = @"";
    [self reload];
    [field becomeFirstResponder];
    return NO;
}
- (void)textFieldDidEndEditing:(UITextField *)field {
    if (self.deferred && !self.swipeID) [self reload];
}

- (NSArray *)collapsed {
    NSArray *stored = ListDict(MHTCurrentStore().db[@"settings"][@"collapsedSections"])[self.viewKey];
    if ([stored isKindOfClass:[NSArray class]]) return stored;
    return self.query.length ? @[] : @[@"completed"];
}
- (void)toggleSection:(NSString *)section {
    NSMutableDictionary *settings = MHTCurrentStore().db[@"settings"];
    NSMutableDictionary *all = [ListDict(settings[@"collapsedSections"]) mutableCopy] ?: [NSMutableDictionary dictionary];
    NSMutableArray *keys = [self.collapsed mutableCopy];
    if ([keys containsObject:section]) [keys removeObject:section]; else [keys addObject:section];
    all[self.viewKey] = keys;
    settings[@"collapsedSections"] = all;
    MHTSave();
}

- (NSArray *)completed:(NSDictionary *)db today:(NSString *)today {
    if (!self.query.length && [self.page isEqual:@"all"]) return @[];
    if ([self.page isEqual:@"completed"] || [self.page isEqual:@"calendar"] || [self.page isEqual:@"planned"]) return @[];
    NSArray *done = [MHTDomain tasksForView:@"completed" database:db query:self.query today:today];
    if ([self.page isEqual:@"all"]) return done;
    NSMutableArray *result = [NSMutableArray array];
    if ([self.page hasPrefix:@"list:"] || [self.page isEqual:@"important"]) {
        NSString *listID = [self.page hasPrefix:@"list:"] ? [self.page substringFromIndex:5] : nil;
        for (NSDictionary *task in done)
            if (listID ? [task[@"listId"] isEqual:listID] : IsStarred(task)) [result addObject:task];
        return result;
    }
    // Project only the date fields needed for the domain's day/span rules; never
    // duplicate a full task history (including steps and attachments) on ARMv7.
    NSMutableArray *candidates = [NSMutableArray array];
    for (NSDictionary *item in done) {
        [candidates addObject:@{@"id":item[@"id"], @"myDay":item[@"myDay"] ?: [NSNull null],
                                @"startDate":item[@"startDate"] ?: [NSNull null], @"dueDate":item[@"dueDate"] ?: [NSNull null]}];
    }
    NSMutableDictionary *snapshot = [db mutableCopy];
    snapshot[@"tasks"] = candidates;
    NSMutableDictionary *settings = [db[@"settings"] mutableCopy];
    settings[@"showOverdueInMyDay"] = @NO;
    snapshot[@"settings"] = settings;
    NSArray *matches = [MHTDomain tasksForView:self.page database:snapshot query:nil today:today];
    NSSet *ids = [NSSet setWithArray:[matches valueForKey:@"id"]];
    for (NSDictionary *row in done) if ([ids containsObject:row[@"id"]]) [result addObject:row];
    return result;
}

- (void)append:(NSArray *)tasks section:(NSString *)section title:(NSString *)title rows:(NSMutableArray *)rows {
    if (!tasks.count) return;
    if (section) {
        BOOL closed = [self.collapsed containsObject:section];
        NSString *label = [NSString stringWithFormat:@"%@  %@ (%lu)", closed ? @"▸" : @"▾", title, (unsigned long)tasks.count];
        [rows addObject:@{@"section":section, @"title":label}];
        if (closed) return;
    }
    for (NSDictionary *task in tasks) [rows addObject:@{@"id":task[@"id"]}];
}

- (void)reload {
    self.deferred = NO;
    BOOL dark = [MHTTheme isDark];
    if (dark != self.paperDark || !self.paper) {
        self.paperDark = dark;
        self.paperWidth = 0;
    }
    self.paper = [MHTTheme paperRow];
    self.entryHeader.image = self.paper;
    self.refreshControl.tintColor = dark ? [UIColor colorWithWhite:0.75 alpha:1] : nil;
    NSDictionary *db = MHTCurrentStore().db;
    if ([self.page hasPrefix:@"list:"] && !MHTFind(db[@"lists"], [self.page substringFromIndex:5])) self.page = @"list:list_default";
    self.title = self.query.length ? [NSString stringWithFormat:MHTText(@"搜索：%@", @"Search: %@"), self.query] : ListViewTitle(self.page);
    if (self.entry) [MHTTheme styleTextField:self.entry placeholder:MHTText(@"添加任务…", @"Add a task…") blue:NO];
    if (![self.page isEqual:@"completed"]) self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc]
        initWithTitle:MHTText(@"排序", @"Sort") style:UIBarButtonItemStyleBordered target:self action:@selector(sort)];
    NSString *today = [MHTDomain today];
    NSArray *active = [MHTDomain tasksForView:self.page database:db query:self.query today:today];
    NSMutableArray *rows = [NSMutableArray array];
    if ([self.page isEqual:@"planned"]) {
        NSMutableDictionary *buckets = [NSMutableDictionary dictionary];
        for (NSDictionary *task in active) {
            NSString *key = [MHTDomain plannedGroup:task today:today];
            if (!buckets[key]) buckets[key] = [NSMutableArray array];
            [buckets[key] addObject:task];
        }
        NSDictionary *labels = @{@"overdue":MHTText(@"逾期", @"Overdue"), @"today":MHTText(@"今天", @"Today"),
                                 @"tomorrow":MHTText(@"明天", @"Tomorrow"), @"later":MHTText(@"稍后", @"Later")};
        for (NSString *key in @[@"overdue", @"today", @"tomorrow", @"later"])
            [self append:buckets[key] section:key title:labels[key] rows:rows];
    } else {
        if (self.query.length) {
            NSMutableArray *events = [NSMutableArray array];
            for (NSDictionary *item in [MHTDomain tasksForView:@"calendar" database:db query:self.query today:today])
                if (IsEvent(item)) [events addObject:item];
            [self append:events section:@"events" title:MHTText(@"日程", @"Events") rows:rows];
        }
        [self append:active section:nil title:nil rows:rows];
    }
    [self append:[self completed:db today:today] section:@"completed" title:ListViewTitle(@"completed") rows:rows];
    if (!rows.count && !self.entry) [rows addObject:@{@"title":MHTText(@"没有匹配的任务", @"No matching tasks")}];
    self.rows = rows;
    if (self.entry.isFirstResponder)
        [self.tableView reloadSections:[NSIndexSet indexSetWithIndex:0] withRowAnimation:UITableViewRowAnimationNone];
    else [self.tableView reloadData];
    [self updatePaper];
}

// Tile a single full-width rendered strip vertically. Never scale the margin rules,
// including below the last task or during a rotation in the split-view detail.
- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    [self updatePaper];
}
- (void)updatePaper {
    UITableView *table = self.tableView;
    CGFloat width = table.bounds.size.width;
    if (!width || !self.paper) return;
    CGFloat height = MAX(0, table.bounds.size.height - (self.rows.count + (self.entry ? 1 : 0))*PaperHeight);
    UIView *footer = table.tableFooterView ?: [[UIView alloc] init];
    if (self.paperWidth != width) {
        self.paperWidth = width;
        UIGraphicsBeginImageContextWithOptions(CGSizeMake(width, PaperHeight), YES, 0);
        [self.paper drawInRect:CGRectMake(0, 0, width, PaperHeight)];
        footer.backgroundColor = [UIColor colorWithPatternImage:UIGraphicsGetImageFromCurrentImageContext()];
        UIGraphicsEndImageContext();
    }
    if (!table.tableFooterView || footer.frame.size.height != height || footer.frame.size.width != width) {
        footer.frame = CGRectMake(0, 0, width, height);
        table.tableFooterView = footer;
    }
}

- (NSString *)metadata:(NSDictionary *)task {
    NSMutableArray *parts = [NSMutableArray array];
    NSString *date = ListString(task[@"dueDate"]), *time = ListString(task[@"dueTime"]);
    NSString *start = ListString(task[@"startDate"]), *from = ListString(task[@"startTime"]);
    if (start.length) {
        [parts addObject:[NSString stringWithFormat:@"%@ %@", start, from ?: @""]];
        if ([date isEqual:start]) date = @"";
    }
    if (date.length || time.length) [parts addObject:[NSString stringWithFormat:@"%@ %@", date ?: @"", time ?: @""]];
    NSArray *times = [MHTDomain reminderTimes:task];
    if (times.count) {
        NSNumber *next = times[0];
        long long now = MHTNow();
        for (NSNumber *stamp in times) if (stamp.longLongValue > now) { next = stamp; break; }
        NSDate *alarm = [NSDate dateWithTimeIntervalSince1970:next.doubleValue/1000.0];
        [parts addObject:[NSString stringWithFormat:@"⏰ %@", [self.clock stringFromDate:alarm]]];
    }
    if (ListDict(task[@"recurrence"])) [parts addObject:@"↻"];
    NSUInteger total = 0, done = 0;
    for (NSDictionary *step in ListArray(task[@"steps"])) if (ListLive(step)) { total++; if (IsDone(step)) done++; }
    if (total) [parts addObject:[NSString stringWithFormat:@"✓%lu/%lu", (unsigned long)done, (unsigned long)total]];
    if (ListString(task[@"notes"]).length) [parts addObject:MHTText(@"备注", @"Note")];
    for (NSDictionary *file in ListArray(task[@"attachments"])) if (ListLive(file)) { [parts addObject:@"📎"]; break; }
    if (![self.page hasPrefix:@"list:"]) {
        NSDictionary *list = MHTFind(MHTCurrentStore().db[@"lists"], ListString(task[@"listId"]));
        if (list) [parts addObject:MHTListName(list, MHTLanguage())];
    }
    for (id tag in ListArray(task[@"tags"])) if (ListString(tag).length) [parts addObject:[@"#" stringByAppendingString:tag]];
    return [parts componentsJoinedByString:@" · "];
}

- (NSInteger)tableView:(UITableView *)table numberOfRowsInSection:(NSInteger)section { return self.rows.count; }
- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)path {
    NSDictionary *row = self.rows[path.row];
    BOOL heading = !row[@"id"];
    NSString *reuse = heading ? @"divider" : @"task";
    UITableViewCell *cell = [table dequeueReusableCellWithIdentifier:reuse];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:reuse];
        cell.backgroundView = [[UIImageView alloc] initWithImage:self.paper];
        UIView *body = cell.contentView;
        for (NSInteger i = 0; i < (heading ? 1 : 2); i++) {
            UILabel *label = [[UILabel alloc] initWithFrame:CGRectZero];
            label.autoresizingMask = UIViewAutoresizingFlexibleWidth;
            label.tag = 10+i;
            label.backgroundColor = [UIColor clearColor];
            label.font = i ? [UIFont systemFontOfSize:11] : [UIFont boldSystemFontOfSize:16];
            [body addSubview:label];
        }
        if (!heading) for (NSInteger i = 0; i < 2; i++) {
            UIButton *button = [UIButton buttonWithType:UIButtonTypeCustom];
            button.frame = CGRectMake(i ? body.bounds.size.width-44 : 0, 0, 44, PaperHeight);
            button.autoresizingMask = i ? UIViewAutoresizingFlexibleLeftMargin : UIViewAutoresizingNone;
            button.tag = 12+i;
            [button addTarget:self action:i ? @selector(star:) : @selector(check:) forControlEvents:UIControlEventTouchUpInside];
            [body addSubview:button];
        }
    }
    ((UIImageView *)cell.backgroundView).image = self.paper;
    UIView *body = cell.contentView;
    CGFloat width = body.bounds.size.width;
    UILabel *title = (UILabel *)[body viewWithTag:10];
    if (heading) {
        title.frame = CGRectMake(55, 0, width-62, PaperHeight);
        title.text = row[@"title"];
        title.textColor = [MHTTheme paperSectionColor:[row[@"section"] isEqual:@"overdue"]];
        body.backgroundColor = [UIColor colorWithWhite:[MHTTheme isDark] ? 1 : 0.1 alpha:0.06];
        return cell;
    }
    NSDictionary *task = Task(row[@"id"]);
    UILabel *detail = (UILabel *)[body viewWithTag:11];
    UIButton *check = (UIButton *)[body viewWithTag:12], *star = (UIButton *)[body viewWithTag:13];
    BOOL done = IsDone(task), important = IsStarred(task), event = IsEvent(task);
    check.accessibilityIdentifier = star.accessibilityIdentifier = row[@"id"];
    check.enabled = !event;
    [check setImage:event ? nil : [UIImage imageNamed:done ? @"MHTCheckOn" : @"MHTCheckOff"] forState:UIControlStateNormal];
    [check setTitle:event ? @"◷" : nil forState:UIControlStateNormal];
    [check setTitleColor:[MHTTheme accent:nil] forState:UIControlStateDisabled];
    [star setImage:[UIImage imageNamed:important ? @"MHTStarOn" : @"MHTStarOff"] forState:UIControlStateNormal];
    check.accessibilityLabel = event ? MHTText(@"日程", @"Event") : done ? MHTText(@"标为未完成", @"Reopen") : MHTText(@"完成", @"Complete");
    star.accessibilityLabel = important ? MHTText(@"取消重要", @"Unstar") : MHTText(@"标为重要", @"Star");
    title.text = ListString(task[@"title"]);
    title.textColor = done ? [MHTTheme paperMutedColor] : [MHTTheme paperTextColor];
    detail.text = [self metadata:task];
    NSString *due = ListString(task[@"dueDate"]);
    BOOL late = !done && !event && due.length && [due compare:[MHTDomain today]] == NSOrderedAscending;
    detail.textColor = [MHTTheme paperDetailColor:late];
    title.frame = CGRectMake(55, detail.text.length ? 3 : 0, MAX(0, width-100), detail.text.length ? 23 : PaperHeight);
    detail.frame = CGRectMake(55, 25, MAX(0, width-100), 18);
    return cell;
}

- (void)tableView:(UITableView *)table didSelectRowAtIndexPath:(NSIndexPath *)path {
    [table deselectRowAtIndexPath:path animated:YES];
    NSDictionary *row = self.rows[path.row];
    [self.view endEditing:YES];
    if (row[@"section"]) [self toggleSection:row[@"section"]];
    else if (Task(row[@"id"])) [self.navigationController pushViewController:[[MHTDetailViewController alloc] initWithTaskID:row[@"id"]] animated:YES];
}
- (void)check:(UIButton *)sender {
    NSString *key = sender.accessibilityIdentifier;
    [self.view endEditing:YES];
    NSDictionary *task = Task(key);
    if (task && !IsEvent(task)) {
        MHTSetCompleted(key, !IsDone(task));
    }
}
- (void)star:(UIButton *)sender {
    NSString *key = sender.accessibilityIdentifier;
    [self.view endEditing:YES];
    NSMutableDictionary *task = Task(key);
    if (!task) return;
    [MHTDomain setTask:task starred:!IsStarred(task) database:MHTCurrentStore().db];
    MHTTouch(task, MHTCurrentStore().db[@"deviceId"]);
    MHTSave();
}

- (void)sort {
    [self.view endEditing:YES];
    NSArray *keys = @[@"manual", @"importance", @"due", @"added", @"alpha"];
    NSMutableArray *names = [@[MHTText(@"手动", @"Manual"), MHTText(@"重要程度", @"Importance"), MHTText(@"截止日期", @"Due date"),
                              MHTText(@"添加时间", @"Date added"), MHTText(@"标题", @"Title")] mutableCopy];
    NSString *page = self.viewKey;
    NSString *value = ListString(ListDict(MHTCurrentStore().db[@"settings"][@"sortBy"])[page]) ?: @"manual";
    NSUInteger selected = [keys indexOfObject:value];
    if (selected != NSNotFound) names[selected] = [@"✓ " stringByAppendingString:names[selected]];
    [self.menu choose:MHTText(@"排序", @"Sort") options:names destructive:-1 from:self.navigationController.navigationBar selected:^(NSInteger index) {
        NSMutableDictionary *settings = MHTCurrentStore().db[@"settings"];
        NSMutableDictionary *sorts = [ListDict(settings[@"sortBy"]) mutableCopy] ?: [NSMutableDictionary dictionary];
        sorts[page] = keys[index];
        settings[@"sortBy"] = sorts;
        MHTSave();
    }];
}

- (void)removeTask:(NSString *)key {
    NSDictionary *task = Task(key);
    if (!task) return;
    void (^remove)(BOOL, NSString *) = ^(BOOL yes, NSString *text) {
        NSMutableDictionary *item = Task(key);
        if (!yes || !item) return;
        item[@"deletedAt"] = @(MHTNow());
        MHTTouch(item, MHTCurrentStore().db[@"deviceId"]);
        MHTSave();
    };
    if ([MHTCurrentStore().db[@"settings"][@"confirmBeforeDelete"] isEqual:@NO]) remove(YES, nil);
    else [self.menu ask:MHTText(@"删除此项？", @"Delete this item?") message:ListString(task[@"title"])
                initial:nil accept:MHTText(@"删除", @"Delete") reply:remove];
}
- (void)tableView:(UITableView *)table willBeginEditingRowAtIndexPath:(NSIndexPath *)path {
    self.swipeID = self.rows[path.row][@"id"];
    [self.view endEditing:YES];
}
- (void)tableView:(UITableView *)table didEndEditingRowAtIndexPath:(NSIndexPath *)path {
    self.swipeID = nil;
    if (self.deferred && !self.entry.isFirstResponder) [self reload];
}
- (BOOL)tableView:(UITableView *)table canEditRowAtIndexPath:(NSIndexPath *)path { return self.rows[path.row][@"id"] != nil; }
- (NSString *)tableView:(UITableView *)table titleForDeleteConfirmationButtonForRowAtIndexPath:(NSIndexPath *)path {
    return MHTText(@"删除", @"Delete");
}
- (void)tableView:(UITableView *)table commitEditingStyle:(UITableViewCellEditingStyle)style forRowAtIndexPath:(NSIndexPath *)path {
    if (style != UITableViewCellEditingStyleDelete) return;
    NSString *key = self.swipeID ?: self.rows[path.row][@"id"];
    self.swipeID = nil;
    [table setEditing:NO animated:YES];
    [self.view endEditing:YES];
    [self removeTask:key];
}

- (void)moveTask:(NSString *)key {
    NSMutableArray *names = [NSMutableArray array], *ids = [NSMutableArray array];
    for (NSDictionary *list in MHTCurrentStore().db[@"lists"]) if (ListLive(list)) {
        [names addObject:MHTListName(list, MHTLanguage())];
        [ids addObject:list[@"id"]];
    }
    [self.menu choose:MHTText(@"移至清单", @"Move to list") options:names destructive:-1 from:self.navigationController.navigationBar selected:^(NSInteger index) {
        NSMutableDictionary *db = MHTCurrentStore().db, *task = Task(key);
        NSString *target = ids[index];
        if (!task || [task[@"listId"] isEqual:target] || !MHTFind(db[@"lists"], target)) return;
        task[@"order"] = @(ListNextOrder(db[@"tasks"], target));
        task[@"listId"] = target;
        MHTTouch(task, db[@"deviceId"]);
        MHTSave();
    }];
}
- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)gesture {
    return !self.swipeID && [self.tableView indexPathForRowAtPoint:[gesture locationInView:self.tableView]] != nil;
}
- (void)held:(UILongPressGestureRecognizer *)gesture {
    if (gesture.state != UIGestureRecognizerStateBegan) return;
    NSIndexPath *path = [self.tableView indexPathForRowAtPoint:[gesture locationInView:self.tableView]];
    if (!path) return;
    NSString *key = self.rows[path.row][@"id"];
    NSDictionary *task = Task(key);
    if (!task) return;
    UIView *anchor = [self.tableView cellForRowAtIndexPath:path];
    [self.view endEditing:YES];
    BOOL high = IsStarred(task), inDay = [task[@"myDay"] isEqual:[MHTDomain today]];
    NSMutableArray *titles = [NSMutableArray arrayWithObjects:high ? MHTText(@"取消重要", @"Unstar") : MHTText(@"标为重要", @"Star"),
                              MHTText(@"移至清单", @"Move to list"), nil];
    if (!IsEvent(task)) [titles addObject:inDay ? MHTText(@"从我的一天移除", @"Remove from My Day") : MHTText(@"加入我的一天", @"Add to My Day")];
    NSInteger destructive = titles.count;
    [titles addObject:MHTText(@"删除", @"Delete")];
    __weak MHTTasksViewController *weakSelf = self;
    [self.menu choose:ListString(task[@"title"]) options:titles destructive:destructive from:anchor selected:^(NSInteger index) {
        NSMutableDictionary *item = Task(key);
        if (!item) return;
        if (index == destructive) { [weakSelf removeTask:key]; return; }
        if (index == 1) { [weakSelf moveTask:key]; return; }
        if (!index) [MHTDomain setTask:item starred:!high database:MHTCurrentStore().db];
        else if (!IsEvent(item)) item[@"myDay"] = inDay ? [NSNull null] : [MHTDomain today];
        else return;
        MHTTouch(item, MHTCurrentStore().db[@"deviceId"]);
        MHTSave();
    }];
}
@end
