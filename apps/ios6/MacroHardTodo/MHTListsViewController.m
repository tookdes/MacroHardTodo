#import "MHTListsViewController.h"
#import "MHTListMenu.h"
#import "MHTProfileViewController.h"
#import "MHTSettingsViewController.h"
#import <QuartzCore/QuartzCore.h>

@interface MHTListsViewController () <UISearchBarDelegate, UIGestureRecognizerDelegate>
@property (nonatomic, strong) CAShapeLayer *stitching;
@property (nonatomic, strong) MHTListMenu *menu;
@property (nonatomic, strong) UIImageView *avatar;
@property (nonatomic, copy) NSString *loadingAvatar;
@property (nonatomic, strong) UILabel *nameLabel;
@property (nonatomic, strong) UILabel *subtitleLabel;
@property (nonatomic, strong) UISearchBar *search;
@property (nonatomic, copy) NSArray *rows;
@end

@implementation MHTListsViewController
- (instancetype)init { return [super initWithStyle:UITableViewStylePlain]; }
- (void)dealloc { [[NSNotificationCenter defaultCenter] removeObserver:self]; }

static UILabel *LeatherLabel(UIView *parent, CGRect frame, CGFloat size, NSInteger tag) {
    UILabel *label = [[UILabel alloc] initWithFrame:frame];
    label.backgroundColor = [UIColor clearColor];
    label.font = [UIFont boldSystemFontOfSize:size];
    label.textColor = [UIColor whiteColor];
    label.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    label.tag = tag;
    [MHTTheme styleEmbossed:label];
    [parent addSubview:label];
    return label;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.menu = [[MHTListMenu alloc] init];
    self.tableView.backgroundView = [MHTTheme leatherBackground];
    self.tableView.separatorColor = [UIColor colorWithWhite:0 alpha:0.48];
    self.tableView.rowHeight = 48;
    CGFloat width = self.tableView.bounds.size.width;
    UIView *header = [[UIView alloc] initWithFrame:CGRectMake(0, 0, width, 132)];
    UIControl *plate = [[UIControl alloc] initWithFrame:CGRectMake(10, 8, width-20, 76)];
    plate.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    plate.backgroundColor = [UIColor colorWithWhite:0 alpha:0.27];
    plate.layer.cornerRadius = 10;
    plate.layer.borderWidth = 1;
    plate.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.25].CGColor;
    [plate addTarget:self action:@selector(profile) forControlEvents:UIControlEventTouchUpInside];
    plate.isAccessibilityElement = YES;
    plate.accessibilityTraits = UIAccessibilityTraitButton;
    [header addSubview:plate];
    self.stitching = [CAShapeLayer layer];
    self.stitching.lineDashPattern = @[@4, @3];
    self.stitching.fillColor = [UIColor clearColor].CGColor;
    self.stitching.strokeColor = [UIColor colorWithRed:1 green:0.87 blue:0.66 alpha:0.55].CGColor;
    [plate.layer addSublayer:self.stitching];
    self.avatar = [[UIImageView alloc] initWithFrame:CGRectMake(10, 10, 56, 56)];
    self.avatar.contentMode = UIViewContentModeScaleAspectFill;
    [MHTTheme styleAvatar:self.avatar];
    [plate addSubview:self.avatar];
    self.nameLabel = LeatherLabel(plate, CGRectMake(78, 12, width-126, 28), 19, 0);
    self.subtitleLabel = LeatherLabel(plate, CGRectMake(78, 40, width-126, 22), 13, 0);
    self.subtitleLabel.textColor = [UIColor colorWithWhite:0.81 alpha:1];
    UILabel *chevron = LeatherLabel(plate, CGRectMake(width-43, 18, 18, 38), 24, 0);
    chevron.text = @"›";
    chevron.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin;
    self.search = [[UISearchBar alloc] initWithFrame:CGRectMake(0, 88, width, 44)];
    self.search.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    self.search.barStyle = UIBarStyleBlack;
    self.search.backgroundImage = [[UIImage alloc] init];
    self.search.delegate = self;
    [MHTTheme styleSearchBar:self.search placeholder:nil];
    [header addSubview:self.search];
    self.tableView.tableHeaderView = header;
    UILongPressGestureRecognizer *hold = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(held:)];
    hold.delegate = self;
    [self.tableView addGestureRecognizer:hold];
    for (NSString *notification in @[MHTDidChangeNotification, UIApplicationDidBecomeActiveNotification,
                                     UIApplicationSignificantTimeChangeNotification])
        [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(changed:) name:notification object:nil];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    CGRect bounds = self.avatar.superview.bounds;
    if (CGRectEqualToRect(self.stitching.frame, bounds)) return;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    self.stitching.frame = bounds;
    self.stitching.path = [UIBezierPath bezierPathWithRoundedRect:CGRectInset(bounds, 4, 4) cornerRadius:7].CGPath;
    [CATransaction commit];
}
- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)gesture {
    return [self.tableView indexPathForRowAtPoint:[gesture locationInView:self.tableView]] != nil;
}
- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self refresh];
    [self.navigationController setToolbarHidden:NO animated:animated];
}
- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    [self.view endEditing:YES];
    [self.navigationController setToolbarHidden:YES animated:animated];
}
- (void)changed:(NSNotification *)note {
    if (self.view.window && !self.search.showsCancelButton) [self refresh];
}
- (void)profile {
    [self.navigationController pushViewController:[[MHTProfileViewController alloc] init] animated:YES];
}
- (void)settings {
    [self.navigationController pushViewController:[[MHTSettingsViewController alloc] init] animated:YES];
}
- (void)sync { MHTRunSync(nil); }
- (void)searchBarTextDidBeginEditing:(UISearchBar *)bar { [bar setShowsCancelButton:YES animated:YES]; }
- (void)searchBarTextDidEndEditing:(UISearchBar *)bar {
    [bar setShowsCancelButton:NO animated:YES];
    [self refresh];
}
- (void)searchBarCancelButtonClicked:(UISearchBar *)bar {
    bar.text = @"";
    [bar resignFirstResponder];
}
- (void)searchBarSearchButtonClicked:(UISearchBar *)bar {
    NSString *query = [bar.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    [bar resignFirstResponder];
    if (query.length) MHTOpenTasks(@"all", query);
}

- (void)loadProfile:(NSDictionary *)db {
    NSDictionary *profile = MHTProfile(db);
    self.nameLabel.text = profile[@"name"];
    NSString *subtitle = ListString(profile[@"subtitle"]);
    if (!subtitle.length) subtitle = ListString(db[@"settings"][@"webdavUrl"]).length ?
        MHTText(@"WebDAV 同步", @"WebDAV sync") : MHTText(@"仅本机", @"On this device");
    self.subtitleLabel.text = subtitle;
    self.avatar.superview.accessibilityLabel = [NSString stringWithFormat:@"%@, %@", self.nameLabel.text, subtitle];
    NSString *rel = ListString(ListDict(profile[@"avatar"])[@"relPath"]);
    NSString *path = rel.length ? [MHTCurrentStore() attachmentPath:rel] : nil;
    UIImage *image = path ? [UIImage imageWithContentsOfFile:path] : nil;
    self.avatar.image = image ?: [UIImage imageNamed:@"MHTDefaultAvatar"];
    if (image || !path || [self.loadingAvatar isEqual:rel] || !ListString(db[@"settings"][@"webdavUrl"]).length) return;
    self.loadingAvatar = rel;
    __weak MHTListsViewController *weakSelf = self;
    [MHTSync() ensureAttachment:rel completion:^(NSError *error) {
        MHTListsViewController *owner = weakSelf;
        if (![owner.loadingAvatar isEqual:rel]) return;
        owner.loadingAvatar = nil;
        NSDictionary *current = MHTProfile(MHTCurrentStore().db);
        if (!error && [ListDict(current[@"avatar"])[@"relPath"] isEqual:rel])
            owner.avatar.image = [UIImage imageWithContentsOfFile:path] ?: [UIImage imageNamed:@"MHTDefaultAvatar"];
    }];
}

- (void)refresh {
    self.title = MHTText(@"列表", @"Lists");
    [MHTTheme styleSearchBar:self.search placeholder:MHTText(@"搜索任务", @"Search tasks")];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:MHTText(@"设置", @"Settings")
        style:UIBarButtonItemStyleBordered target:self action:@selector(settings)];
    self.toolbarItems = @[
        [[UIBarButtonItem alloc] initWithTitle:MHTText(@"＋ 清单", @"＋ List") style:UIBarButtonItemStyleBordered target:self action:@selector(addList)],
        [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemFlexibleSpace target:nil action:NULL],
        [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemRefresh target:self action:@selector(sync)],
        [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemFlexibleSpace target:nil action:NULL],
        [[UIBarButtonItem alloc] initWithTitle:MHTText(@"＋ 分组", @"＋ Group") style:UIBarButtonItemStyleBordered target:self action:@selector(addGroup)]];
    NSDictionary *db = MHTCurrentStore().db, *settings = db[@"settings"];
    [self loadProfile:db];
    NSString *today = [MHTDomain today];
    NSMutableArray *rows = [NSMutableArray array];
    NSMutableDictionary *counts = [NSMutableDictionary dictionary];
    for (NSDictionary *task in db[@"tasks"]) {
        NSString *key = ListString(task[@"listId"]);
        if (!key || !ListLive(task) || [task[@"completed"] isEqual:@YES] || [task[@"kind"] isEqual:@"event"]) continue;
        counts[key] = @([counts[key] unsignedIntegerValue]+1);
    }
    NSDictionary *visible = ListDict(settings[@"smartListVisibility"]);
    NSDictionary *icons = @{@"myday":@"☀", @"tomorrow":@"☼", @"important":@"★", @"planned":@"◷", @"calendar":@"▦", @"all":@"☷", @"completed":@"✓"};
    for (NSString *key in @[@"myday", @"tomorrow", @"important", @"planned", @"calendar", @"all", @"completed"]) {
        BOOL pinned = [key isEqual:@"myday"];
        if (!pinned && ([visible[key] isEqual:@NO] || ([key isEqual:@"tomorrow"] && ![visible[key] isEqual:@YES]))) continue;
        NSUInteger count = [MHTDomain tasksForView:key database:db query:nil today:today].count;
        if (!pinned && !count && [settings[@"autoHideEmptySmartLists"] isEqual:@YES]) continue;
        [rows addObject:@{@"id":key, @"kind":@"smart", @"icon":icons[key], @"count":@(count)}];
    }
    [rows addObject:@{@"kind":@"list", @"id":@"list_default", @"count":counts[@"list_default"] ?: @0}];
    NSArray *collapsed = ListArray(settings[@"collapsedGroups"]);
    for (NSDictionary *entry in [MHTDomain sidebar:db]) {
        NSString *key = entry[@"id"];
        if ([entry[@"kind"] isEqual:@"list"]) {
            [rows addObject:@{@"id":key, @"kind":@"list", @"count":counts[key] ?: @0}];
            continue;
        }
        BOOL closed = [collapsed containsObject:key];
        [rows addObject:@{@"id":key, @"kind":@"group", @"icon":closed ? @"▸" : @"▾", @"count":@([entry[@"listIds"] count])}];
        if (!closed) for (NSString *child in entry[@"listIds"])
            [rows addObject:@{@"id":child, @"kind":@"list", @"nested":@YES, @"count":counts[child] ?: @0}];
    }
    self.rows = rows;
    [self.tableView reloadData];
}

- (NSInteger)tableView:(UITableView *)table numberOfRowsInSection:(NSInteger)section { return self.rows.count; }
- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [table dequeueReusableCellWithIdentifier:@"leather"];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"leather"];
        cell.backgroundColor = [UIColor clearColor];
        UIView *body = cell.contentView;
        LeatherLabel(body, CGRectZero, 20, 11).textAlignment = NSTextAlignmentCenter;
        LeatherLabel(body, CGRectZero, 17, 12);
        UILabel *badge = LeatherLabel(body, CGRectZero, 13, 13);
        badge.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin;
        badge.textAlignment = NSTextAlignmentCenter;
        badge.backgroundColor = [UIColor colorWithWhite:0 alpha:0.48];
        badge.layer.cornerRadius = 11;
        badge.clipsToBounds = YES;
        UIView *dot = [[UIView alloc] initWithFrame:CGRectZero];
        dot.tag = 14;
        dot.layer.cornerRadius = 4;
        [body addSubview:dot];
    }
    UIView *body = cell.contentView;
    UILabel *icon = (UILabel *)[body viewWithTag:11], *name = (UILabel *)[body viewWithTag:12];
    UILabel *badge = (UILabel *)[body viewWithTag:13];
    UIView *dot = [body viewWithTag:14];
    NSDictionary *row = self.rows[indexPath.row], *db = MHTCurrentStore().db;
    NSString *key = row[@"id"];
    BOOL group = [row[@"kind"] isEqual:@"group"], smart = [row[@"kind"] isEqual:@"smart"];
    NSDictionary *item = smart ? nil : MHTFind(db[group ? @"groups" : @"lists"], key);
    NSDictionary *theme = ListDict(item[@"theme"]);
    NSString *emoji = ListString(theme[@"emoji"]), *accent = ListString(theme[@"accent"]);
    name.text = smart ? ListViewTitle(key) : group ? ListString(item[@"name"]) : MHTListName(item, MHTLanguage());
    name.textColor = group ? [UIColor colorWithRed:1 green:0.83 blue:0.59 alpha:1] : [UIColor whiteColor];
    icon.text = row[@"icon"] ?: (emoji.length ? emoji : @"☰");
    icon.textColor = smart ? [UIColor colorWithRed:1 green:0.8 blue:0.42 alpha:1] : name.textColor;
    dot.hidden = !accent.length || [db[@"settings"][@"showListAccentDots"] isEqual:@NO];
    if (!dot.hidden) dot.backgroundColor = [MHTTheme accent:accent];
    badge.text = [row[@"count"] stringValue];
    badge.hidden = ![row[@"count"] unsignedIntegerValue];
    CGFloat x = row[@"nested"] ? 30 : 10, w = body.bounds.size.width;
    CGFloat bw = MAX(30, [badge.text sizeWithFont:badge.font].width+14);
    icon.frame = CGRectMake(x, 0, 32, 47);
    icon.autoresizingMask = UIViewAutoresizingNone;
    dot.frame = CGRectMake(x+34, 20, 8, 8);
    CGFloat left = x+(dot.hidden ? 38 : 48);
    name.frame = CGRectMake(left, 0, MAX(0, w-left-bw-22), 47);
    badge.frame = CGRectMake(w-bw-12, 13, bw, 22);
    cell.backgroundColor = group ? [UIColor colorWithWhite:0 alpha:0.25] : [UIColor clearColor];
    cell.accessibilityLabel = [NSString stringWithFormat:@"%@, %@", name.text ?: @"", badge.text];
    return cell;
}

- (void)tableView:(UITableView *)table didSelectRowAtIndexPath:(NSIndexPath *)path {
    [table deselectRowAtIndexPath:path animated:YES];
    NSDictionary *row = self.rows[path.row];
    NSString *key = row[@"id"];
    [self.view endEditing:YES];
    NSMutableDictionary *db = MHTCurrentStore().db;
    if ([row[@"kind"] isEqual:@"group"]) {
        if (!MHTFind(db[@"groups"], key)) return;
        NSMutableArray *collapsed = [ListArray(db[@"settings"][@"collapsedGroups"]) mutableCopy];
        if ([collapsed containsObject:key]) [collapsed removeObject:key]; else [collapsed addObject:key];
        db[@"settings"][@"collapsedGroups"] = collapsed;
        MHTSave();
    } else if ([row[@"kind"] isEqual:@"smart"]) MHTOpenTasks(key, nil);
    else if (MHTFind(db[@"lists"], key)) MHTOpenTasks([@"list:" stringByAppendingString:key], nil);
}

- (void)addList { [self editName:nil group:NO parent:nil]; }
- (void)addGroup { [self editName:nil group:YES parent:nil]; }
- (void)editName:(NSString *)key group:(BOOL)group parent:(NSString *)parent {
    NSString *collection = group ? @"groups" : @"lists";
    NSDictionary *old = MHTFind(MHTCurrentStore().db[collection], key);
    if (key && !old) return;
    NSString *title = key ? MHTText(@"重命名", @"Rename") : group ? MHTText(@"新建分组", @"New Group") : MHTText(@"新建清单", @"New List");
    NSString *initial = group ? ListString(old[@"name"]) : MHTListName(old, MHTLanguage());
    [self.menu ask:title message:nil initial:initial ?: @"" accept:MHTText(@"保存", @"Save") reply:^(BOOL yes, NSString *text) {
        if (!yes || !text.length || [initial isEqual:text]) return;
        NSMutableDictionary *db = MHTCurrentStore().db;
        NSMutableArray *rows = db[collection];
        NSMutableDictionary *item = MHTFind(rows, key);
        if (key && !item) return;
        if (!key) {
            if (parent && !MHTFind(db[@"groups"], parent)) return;
            NSString *prefix = group ? @"group_" : @"list_";
            item = [@{@"id":[prefix stringByAppendingString:MHTUUID()], @"order":@(ListNextOrder(rows, nil)), @"createdAt":@(MHTNow())} mutableCopy];
            if (parent) item[@"groupId"] = parent;
            [rows addObject:item];
        }
        item[@"name"] = text;
        MHTTouch(item, db[@"deviceId"]);
        MHTSave();
    }];
}

- (void)editTheme:(NSString *)key field:(NSString *)field {
    NSDictionary *list = MHTFind(MHTCurrentStore().db[@"lists"], key);
    if (!list) return;
    BOOL color = [field isEqual:@"accent"];
    NSString *title = color ? MHTText(@"标识色", @"Accent color") : MHTText(@"表情图标", @"Emoji");
    NSString *message = color ? MHTText(@"例如 #C2396A，留空清除", @"Use #C2396A or leave blank to clear") : MHTText(@"留空清除", @"Leave blank to clear");
    NSString *initial = ListString(ListDict(list[@"theme"])[field]) ?: @"";
    __weak MHTListsViewController *weakSelf = self;
    [self.menu ask:title message:message initial:initial accept:MHTText(@"保存", @"Save") reply:^(BOOL yes, NSString *text) {
        if (!yes || [initial isEqual:text]) return;
        if (color && text.length && [text rangeOfString:@"^#[0-9a-fA-F]{6}$" options:NSRegularExpressionSearch].location == NSNotFound) {
            [weakSelf editTheme:key field:field];
            return;
        }
        NSMutableDictionary *db = MHTCurrentStore().db, *item = MHTFind(db[@"lists"], key);
        if (!item) return;
        NSMutableDictionary *theme = [ListDict(item[@"theme"]) mutableCopy] ?: [NSMutableDictionary dictionary];
        if (!color && text.length) text = [text substringWithRange:[text rangeOfComposedCharacterSequenceAtIndex:0]];
        if (text.length) theme[field] = text; else [theme removeObjectForKey:field];
        item[@"theme"] = theme;
        MHTTouch(item, db[@"deviceId"]);
        MHTSave();
    }];
}

- (void)moveList:(NSString *)key {
    NSMutableArray *names = [NSMutableArray arrayWithObject:MHTText(@"移出分组", @"No group")];
    NSMutableArray *ids = [NSMutableArray array];
    for (NSDictionary *group in MHTCurrentStore().db[@"groups"]) if (ListLive(group)) {
        [names addObject:ListString(group[@"name"]) ?: @""];
        [ids addObject:group[@"id"]];
    }
    [self.menu choose:MHTText(@"移动到分组", @"Move to group") options:names destructive:-1 from:self.navigationController.navigationBar selected:^(NSInteger index) {
        NSMutableDictionary *db = MHTCurrentStore().db, *list = MHTFind(db[@"lists"], key);
        if (!list || (index && !MHTFind(db[@"groups"], ids[index-1]))) return;
        if (index) list[@"groupId"] = ids[index-1]; else [list removeObjectForKey:@"groupId"];
        list[@"order"] = @(ListNextOrder(db[@"lists"], nil));
        MHTTouch(list, db[@"deviceId"]);
        MHTSave();
    }];
}

- (void)remove:(NSString *)key group:(BOOL)group {
    if (!group && [key isEqual:@"list_default"]) return;
    NSString *title = group ? MHTText(@"删除分组？", @"Delete group?") : MHTText(@"删除清单？", @"Delete list?");
    NSString *message = group ? MHTText(@"保留其中的清单。", @"Lists will be kept.") : MHTText(@"任务将移至默认清单。", @"Tasks will move to the default list.");
    [self.menu ask:title message:message initial:nil accept:MHTText(@"删除", @"Delete") reply:^(BOOL yes, NSString *text) {
        if (!yes) return;
        NSMutableDictionary *db = MHTCurrentStore().db, *row = MHTFind(db[group ? @"groups" : @"lists"], key);
        if (!row) return;
        row[@"deletedAt"] = @(MHTNow());
        MHTTouch(row, db[@"deviceId"]);
        if (group) {
            for (NSMutableDictionary *list in db[@"lists"]) if (ListLive(list) && [list[@"groupId"] isEqual:key]) {
                [list removeObjectForKey:@"groupId"];
                MHTTouch(list, db[@"deviceId"]);
            }
            NSMutableArray *collapsed = [ListArray(db[@"settings"][@"collapsedGroups"]) mutableCopy];
            [collapsed removeObject:key];
            db[@"settings"][@"collapsedGroups"] = collapsed;
        } else {
            double order = ListNextOrder(db[@"tasks"], @"list_default");
            NSMutableArray *moving = [NSMutableArray array];
            for (NSDictionary *task in db[@"tasks"]) if (ListLive(task) && [task[@"listId"] isEqual:key]) [moving addObject:task];
            [moving sortWithOptions:NSSortStable usingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
                return [(ListNumber(a[@"order"]) ?: @0) compare:(ListNumber(b[@"order"]) ?: @0)];
            }];
            for (NSMutableDictionary *task in moving) {
                task[@"listId"] = @"list_default";
                task[@"order"] = @(order++);
                MHTTouch(task, db[@"deviceId"]);
            }
            if ([db[@"settings"][@"lastView"] isEqual:[@"list:" stringByAppendingString:key]]) db[@"settings"][@"lastView"] = @"list:list_default";
        }
        MHTSave();
    }];
}

- (void)held:(UILongPressGestureRecognizer *)gesture {
    if (gesture.state != UIGestureRecognizerStateBegan) return;
    NSIndexPath *path = [self.tableView indexPathForRowAtPoint:[gesture locationInView:self.tableView]];
    if (!path) return;
    NSDictionary *row = self.rows[path.row];
    if ([row[@"kind"] isEqual:@"smart"]) return;
    NSString *key = row[@"id"];
    BOOL group = [row[@"kind"] isEqual:@"group"], pinned = !group && [key isEqual:@"list_default"];
    NSMutableArray *options = [NSMutableArray arrayWithObject:MHTText(@"重命名", @"Rename")];
    if (group) [options addObject:MHTText(@"新建清单", @"New list")];
    else {
        [options addObjectsFromArray:@[MHTText(@"表情图标", @"Emoji"), MHTText(@"标识色", @"Accent color")]];
        if (!pinned) [options addObject:MHTText(@"移动到分组", @"Move to group")];
    }
    if (!pinned) [options addObject:MHTText(@"删除", @"Delete")];
    NSInteger destructive = pinned ? -1 : (NSInteger)options.count-1;
    __weak MHTListsViewController *weakSelf = self;
    [self.menu choose:nil options:options destructive:destructive from:[self.tableView cellForRowAtIndexPath:path] selected:^(NSInteger i) {
        if (i == destructive) [weakSelf remove:key group:group];
        else if (!i) [weakSelf editName:key group:group parent:nil];
        else if (group) [weakSelf editName:nil group:NO parent:key];
        else if (i == 3) [weakSelf moveList:key];
        else [weakSelf editTheme:key field:i == 1 ? @"emoji" : @"accent"];
    }];
}
@end
