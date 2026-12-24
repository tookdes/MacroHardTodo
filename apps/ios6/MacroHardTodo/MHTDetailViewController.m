#import "MHTDetailViewController.h"
#import "MHTDatePickerSheet.h"
#import "MHTUI.h"

static NSString *String(id value) { return [value isKindOfClass:[NSString class]] ? value : @""; }
static NSNumber *Number(id value) { return [value isKindOfClass:[NSNumber class]] ? value : nil; }
static NSArray *Array(id value) { return [value isKindOfClass:[NSArray class]] ? value : @[]; }
static NSDictionary *Dict(id value) { return [value isKindOfClass:[NSDictionary class]] ? value : nil; }
static NSString *Trim(NSString *s) { return [s stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]]; }
static BOOL Event(NSDictionary *task) { return [task[@"kind"] isEqual:@"event"]; }
// Range dates require a coordinated start/end editor. A legacy span is still a todo.
static BOOL ReadOnlySchedule(NSDictionary *task) { return Event(task) || String(task[@"startDate"]).length; }
static NSString *None(void) { return MHTText(@"无", @"None"); }
static NSArray *Active(NSArray *items) {
    NSMutableArray *active = [NSMutableArray array];
    for (id item in Array(items)) {
        if (String(Dict(item)[@"id"]).length && !Number(item[@"deletedAt"]).longLongValue) [active addObject:item];
    }
    return active;
}
static NSDateFormatter *DateFormat(NSString *format) {
    NSDateFormatter *formatter = [[NSDateFormatter alloc] init];
    formatter.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    formatter.calendar = [[NSCalendar alloc] initWithCalendarIdentifier:NSGregorianCalendar];
    formatter.dateFormat = format;
    return formatter;
}
static NSArray *Reminders(NSDictionary *task) {
    NSArray *rules = Array(task[@"reminders"]);
    NSNumber *legacy = Number(task[@"reminderAt"]);
    if (!rules.count && legacy) return @[@{@"kind":@"absolute", @"at":legacy}];
    return rules;
}
static NSDate *ReminderDate(NSDictionary *task, id rule) {
    if (!Dict(rule)) return nil;
    NSMutableDictionary *single = [task mutableCopy];
    single[@"reminders"] = @[rule];
    NSArray *times = [MHTDomain reminderTimes:single];
    NSNumber *stamp = times.count ? times[0] : nil;
    return stamp ? [NSDate dateWithTimeIntervalSince1970:stamp.doubleValue / 1000.0] : nil;
}
static void RefreshLegacyTime(NSMutableDictionary *task) {
    if (![task[@"reminders"] isKindOfClass:[NSArray class]]) return;
    [task removeObjectForKey:@"reminderAt"];
    NSArray *times = [MHTDomain reminderTimes:task];
    long long now = MHTNow();
    for (NSNumber *time in times) {
        if (!task[@"reminderAt"] || time.longLongValue > now) task[@"reminderAt"] = time;
        if (time.longLongValue > now) break;
    }
}
static NSArray *Frequencies(void) { return @[@"", @"daily", @"weekly", @"monthly", @"yearly", @"cn_workday"]; }
static NSArray *FrequencyNames(void) {
    return @[None(), MHTText(@"每天", @"Daily"), MHTText(@"每周", @"Weekly"), MHTText(@"每月", @"Monthly"),
             MHTText(@"每年", @"Yearly"), MHTText(@"中国法定工作日", @"China workdays")];
}
static NSArray *Weekdays(void) {
    return @[MHTText(@"周日", @"Sun"), MHTText(@"周一", @"Mon"), MHTText(@"周二", @"Tue"), MHTText(@"周三", @"Wed"),
             MHTText(@"周四", @"Thu"), MHTText(@"周五", @"Fri"), MHTText(@"周六", @"Sat")];
}
static NSArray *TagStrings(NSArray *tags) {
    NSMutableArray *names = [NSMutableArray array];
    for (id tag in Array(tags)) if (String(tag).length) [names addObject:tag];
    return names;
}
static void Notice(NSString *message) {
    [[[UIAlertView alloc] initWithTitle:message message:nil delegate:nil cancelButtonTitle:MHTText(@"好", @"OK") otherButtonTitles:nil] show];
}

typedef NS_ENUM(NSInteger, DetailSection) { Main, Schedule, Repeat, Alerts, Steps, Notes, Files, SectionCount };

@interface MHTDetailViewController () <UITextFieldDelegate, UITextViewDelegate, UIActionSheetDelegate,
    UIAlertViewDelegate, UINavigationControllerDelegate, UIImagePickerControllerDelegate, UIDocumentInteractionControllerDelegate>
@property (nonatomic, copy) NSString *taskID;
@property (nonatomic, strong) NSDictionary *snapshot;
@property (nonatomic, strong) NSArray *sections;
@property (nonatomic, strong) UITextField *titleField;
@property (nonatomic, strong) UITextField *stepField;
@property (nonatomic, strong) UITextView *notesView;
@property (nonatomic) BOOL titleDirty;
@property (nonatomic) BOOL notesDirty;
@property (nonatomic) BOOL swiping;
@property (nonatomic, weak) UIActionSheet *menu;
@property (nonatomic, weak) UIAlertView *promptView;
@property (nonatomic, copy) void (^choice)(NSInteger);
@property (nonatomic, copy) void (^input)(NSString *);
@property (nonatomic, strong) MHTDatePickerSheet *dateSheet;
@property (nonatomic, strong) UIPopoverController *photos;
@property (nonatomic, strong) UIDocumentInteractionController *document;
@end

@implementation MHTDetailViewController
- (instancetype)initWithTaskID:(NSString *)taskID {
    if ((self = [super initWithStyle:UITableViewStyleGrouped])) _taskID = [taskID copy];
    return self;
}
- (NSMutableDictionary *)task { return MHTFind(MHTCurrentStore().db[@"tasks"], self.taskID); }
- (void)touch:(NSMutableDictionary *)entity { MHTTouch(entity, String(MHTCurrentStore().db[@"deviceId"])); }
- (BOOL)save:(NSMutableDictionary *)task {
    if (!task) return NO;
    [self touch:task];
    BOOL saved = MHTSave();
    [self requestRefresh];
    return saved;
}
- (UITextField *)field:(NSString *)placeholder {
    UITextField *field = [[UITextField alloc] init];
    field.font = [UIFont systemFontOfSize:17];
    field.contentVerticalAlignment = UIControlContentVerticalAlignmentCenter;
    field.returnKeyType = UIReturnKeyDone;
    field.inputAccessoryView = MHTKeyboardToolbar(self.view);
    field.delegate = self;
    [MHTTheme styleTextField:field placeholder:placeholder blue:NO];
    return field;
}
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = MHTText(@"详情", @"Details");
    [MHTTheme styleGroupedTable:self.tableView];
    self.titleField = [self field:MHTText(@"标题", @"Title")];
    self.titleField.font = [UIFont boldSystemFontOfSize:18];
    [self.titleField addTarget:self action:@selector(titleChanged) forControlEvents:UIControlEventEditingChanged];
    self.stepField = [self field:MHTText(@"＋ 添加步骤", @"＋ Add step")];
    self.stepField.returnKeyType = UIReturnKeyNext;
    self.notesView = [[UITextView alloc] init];
    self.notesView.font = [UIFont systemFontOfSize:16];
    self.notesView.backgroundColor = [UIColor clearColor];
    [MHTTheme styleTextView:self.notesView];
    self.notesView.inputAccessoryView = MHTKeyboardToolbar(self.view);
    self.notesView.delegate = self;
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(changed:) name:MHTDidChangeNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(background:) name:UIApplicationWillResignActiveNotification object:nil];
}
- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [NSObject cancelPreviousPerformRequestsWithTarget:self];
    _menu.delegate = nil;
    _promptView.delegate = nil;
    _document.delegate = nil;
}
- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [MHTTheme styleGroupedTable:self.tableView];
    [MHTTheme styleTextField:self.titleField placeholder:MHTText(@"标题", @"Title") blue:NO];
    [MHTTheme styleTextField:self.stepField placeholder:MHTText(@"＋ 添加步骤", @"＋ Add step") blue:NO];
    [MHTTheme styleTextView:self.notesView];
    [self.navigationController setToolbarHidden:YES animated:animated];
    [self refresh];
}
- (void)viewWillDisappear:(BOOL)animated {
    [self finishEditing];
    [self.dateSheet dismiss];
    [self.photos dismissPopoverAnimated:NO];
    [super viewWillDisappear:animated];
}
- (void)background:(NSNotification *)note { [self finishEditing]; }
- (void)changed:(NSNotification *)note { [self requestRefresh]; }
- (void)requestRefresh {
    // MHTSave can notify synchronously inside a delegate callback. Never remove a live editor.
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(refresh) object:nil];
    [self performSelector:@selector(refresh) withObject:nil afterDelay:0];
}
- (void)refresh {
    if (self.swiping || self.titleField.isFirstResponder || self.notesView.isFirstResponder || self.stepField.isFirstResponder) return;
    NSDictionary *task = self.task;
    if (!task) {
        self.sections = nil;
        [self.tableView reloadData];
        if (self.navigationController.topViewController == self) [self.navigationController popViewControllerAnimated:YES];
        return;
    }
    self.snapshot = MHTMutableCopy(task);
    if (!self.titleDirty) self.titleField.text = String(task[@"title"]);
    if (!self.notesDirty) self.notesView.text = String(task[@"notes"]);
    BOOL event = Event(task);
    NSMutableArray *main = [@[@"title", @"importance", @"myDay", @"listId", @"tags"] mutableCopy];
    if (!event) [main insertObject:@"completed" atIndex:1];
    NSMutableArray *repeat = [NSMutableArray array];
    NSMutableArray *steps = [NSMutableArray array];
    if (!event) {
        [repeat addObject:@"freq"];
        NSString *freq = String(Dict(task[@"recurrence"])[@"freq"]);
        if (freq.length && [Frequencies() containsObject:freq]) {
            [repeat addObjectsFromArray:@[@"interval", @"basis"]];
            if ([freq isEqual:@"weekly"]) [repeat addObject:@"byWeekday"];
            if ([freq isEqual:@"monthly"] || [freq isEqual:@"yearly"]) [repeat addObject:@"anchorDay"];
            if ([freq isEqual:@"yearly"]) [repeat addObject:@"anchorMonth"];
            [repeat addObjectsFromArray:@[@"endDate", @"totalOccurrences"]];
        }
        [steps addObjectsFromArray:Active(self.snapshot[@"steps"])];
        [steps addObject:@"addStep"];
    }
    self.sections = @[main, ReadOnlySchedule(task) ? @[@"startDate", @"dueDate"] : @[@"dueDate", @"dueTime"], repeat,
        [Reminders(self.snapshot) arrayByAddingObject:@"addReminder"], steps, @[@"notes"],
        [Active(self.snapshot[@"attachments"]) arrayByAddingObject:@"addFile"]];
    [self.tableView reloadData];
}

#pragma mark - Editors
- (void)titleChanged { self.titleDirty = YES; }
- (void)textViewDidChange:(UITextView *)textView { self.notesDirty = YES; }
- (void)flushText {
    if (!self.titleDirty && !self.notesDirty) return;
    NSMutableDictionary *task = self.task;
    if (!task) return;
    if (self.titleDirty) {
        if (Trim(self.titleField.text).length) task[@"title"] = self.titleField.text;
        else {
            self.titleField.text = String(task[@"title"]);
            self.titleDirty = NO;
            if (!self.notesDirty) return;
        }
    }
    if (self.notesDirty) task[@"notes"] = self.notesView.text ?: @"";
    if ([self save:task]) self.titleDirty = self.notesDirty = NO;
}
- (void)finishEditing {
    [self.view endEditing:YES];
    [self flushText];
}
- (void)textViewDidEndEditing:(UITextView *)textView { [self flushText]; [self requestRefresh]; }
- (void)textFieldDidEndEditing:(UITextField *)field { [self flushText]; [self requestRefresh]; }
- (void)scrollViewWillBeginDragging:(UIScrollView *)scrollView {
    if (scrollView == self.tableView) [self finishEditing];
}
- (BOOL)textFieldShouldReturn:(UITextField *)field {
    if (field.markedTextRange) return NO;
    if (field == self.stepField && Trim(field.text).length) {
        NSString *text = Trim(field.text);
        [self finishEditing];
        NSMutableDictionary *task = self.task;
        if (!task || Event(task)) return NO;
        NSMutableArray *steps = [Array(task[@"steps"]) mutableCopy];
        double order = 0;
        for (id item in steps) order = MAX(order, Number(Dict(item)[@"order"]).doubleValue + 1);
        NSMutableDictionary *step = [@{@"id":MHTUUID(), @"title":text, @"completed":@NO, @"order":@(order)} mutableCopy];
        [self touch:step];
        [steps addObject:step];
        NSDictionary *original = [task copy];
        task[@"steps"] = steps;
        if (![self save:task]) {
            [task setDictionary:original];
            return NO;
        }
        field.text = @"";
        [self refresh];
        NSIndexPath *path = [NSIndexPath indexPathForRow:[self.sections[Steps] count] - 1 inSection:Steps];
        [self.tableView scrollToRowAtIndexPath:path atScrollPosition:UITableViewScrollPositionMiddle animated:NO];
        [self.tableView layoutIfNeeded];
        [field becomeFirstResponder];
    } else [self finishEditing];
    return NO;
}

#pragma mark - Grouped rows
- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return self.sections.count; }
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section { return [self.sections[section] count]; }
- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    if (![self.sections[section] count]) return nil;
    switch (section) {
        case Alerts: return MHTText(@"提醒", @"Reminders");
        case Steps: return MHTText(@"步骤", @"Steps");
        case Notes: return MHTText(@"备注", @"Notes");
        case Files: return MHTText(@"附件", @"Attachments");
        default: return nil;
    }
}
- (CGFloat)tableView:(UITableView *)tableView heightForHeaderInSection:(NSInteger)section {
    return [MHTTheme groupedHeaderHeight:[self tableView:tableView titleForHeaderInSection:section] inTable:tableView];
}
- (UIView *)tableView:(UITableView *)tableView viewForHeaderInSection:(NSInteger)section {
    return [MHTTheme groupedHeaderView:[self tableView:tableView titleForHeaderInSection:section] inTable:tableView];
}
- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)path { return path.section == Notes ? 128 : 44; }
- (NSString *)label:(NSString *)key {
    NSDictionary *labels = @{@"completed":MHTText(@"已完成", @"Completed"), @"importance":MHTText(@"重要", @"Important"),
        @"myDay":MHTText(@"我的一天", @"My Day"), @"listId":MHTText(@"清单", @"List"), @"tags":MHTText(@"标签", @"Tags"),
        @"startDate":MHTText(@"开始", @"Start"), @"dueDate":ReadOnlySchedule(self.snapshot) ? MHTText(@"结束", @"End") : MHTText(@"截止日期", @"Due date"),
        @"dueTime":MHTText(@"截止时间", @"Due time"), @"freq":MHTText(@"重复", @"Repeat"), @"interval":MHTText(@"间隔", @"Interval"),
        @"basis":MHTText(@"重复基准", @"Based on"), @"byWeekday":MHTText(@"星期", @"Days"), @"anchorDay":MHTText(@"每月几号", @"Day of month"),
        @"anchorMonth":MHTText(@"月份", @"Month"), @"endDate":MHTText(@"重复至", @"Until"), @"totalOccurrences":MHTText(@"总次数", @"Occurrences"),
        @"addReminder":MHTText(@"＋ 添加提醒", @"＋ Add reminder"), @"addFile":MHTText(@"＋ 添加照片", @"＋ Add photo")};
    return labels[key];
}
- (NSString *)value:(NSString *)key {
    NSDictionary *task = self.snapshot, *rule = Dict(task[@"recurrence"]);
    if ([key isEqual:@"listId"]) {
        NSDictionary *list = MHTFind(MHTCurrentStore().db[@"lists"], String(task[key]));
        return list ? MHTListName(list, MHTLanguage()) : String(task[key]);
    }
    if ([key isEqual:@"tags"]) return [TagStrings(task[key]) componentsJoinedByString:@", "];
    if ([key isEqual:@"freq"]) {
        NSString *freq = String(rule[key]);
        NSUInteger index = [Frequencies() indexOfObject:freq];
        return index == NSNotFound ? freq : FrequencyNames()[index];
    }
    if ([key isEqual:@"basis"]) return [rule[key] isEqual:@"completion"] ? MHTText(@"完成日期", @"Completion") : MHTText(@"计划日期", @"Schedule");
    if ([key isEqual:@"byWeekday"]) {
        NSMutableArray *names = [NSMutableArray array];
        for (NSInteger i = 0; i < 7; i++) if ([Array(rule[key]) containsObject:@(i)]) [names addObject:Weekdays()[i]];
        return names.count ? [names componentsJoinedByString:@" "] : MHTText(@"同截止日", @"As due date");
    }
    if ([key isEqual:@"endDate"]) return String(rule[key]);
    if ([key isEqual:@"interval"]) return (Number(rule[key]) ?: @1).stringValue;
    if ([key isEqual:@"anchorMonth"] || [key isEqual:@"anchorDay"]) {
        if (!Number(rule[key])) return MHTText(@"同截止日", @"As due date");
        return @(Number(rule[key]).integerValue + ([key isEqual:@"anchorMonth"] ? 1 : 0)).stringValue;
    }
    if ([key isEqual:@"totalOccurrences"]) return Number(rule[key]).stringValue;
    if (ReadOnlySchedule(task) && ([key isEqual:@"startDate"] || [key isEqual:@"dueDate"])) {
        NSString *time = String(task[[key isEqual:@"startDate"] ? @"startTime" : @"dueTime"]);
        if (time.length) return [NSString stringWithFormat:@"%@ %@", String(task[key]), time];
    }
    return String(task[key]);
}
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)path {
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];
    [MHTTheme styleGroupedCell:cell];
    id item = self.sections[path.section][path.row];
    NSString *key = String(item);
    UIView *editor = path.section == Notes ? self.notesView : (path.section == Main && [key isEqual:@"title"]) ? self.titleField :
        (path.section == Steps && [key isEqual:@"addStep"] ? self.stepField : nil);
    if (editor) {
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        editor.frame = CGRectInset(cell.contentView.bounds, 10, 2);
        editor.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        [cell.contentView addSubview:editor];
        return cell;
    }
    cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    if (path.section == Steps) {
        BOOL done = Number(item[@"completed"]).boolValue;
        cell.textLabel.text = [NSString stringWithFormat:@"%@  %@", done ? @"✓" : @"○", String(item[@"title"])];
        cell.textLabel.textColor = done ? [MHTTheme paperMutedColor] : [MHTTheme paperTextColor];
        cell.accessoryType = UITableViewCellAccessoryNone;
    } else if (path.section == Files && Dict(item)) {
        cell.textLabel.text = String(item[@"name"]);
        cell.detailTextLabel.text = [NSByteCountFormatter stringFromByteCount:Number(item[@"size"]).longLongValue countStyle:NSByteCountFormatterCountStyleFile];
    } else if (path.section == Alerts && path.row + 1 < (NSInteger)[self.sections[Alerts] count]) {
        NSDate *date = ReminderDate(self.snapshot, item);
        cell.textLabel.text = MHTText(@"提醒", @"Alert");
        cell.detailTextLabel.text = date ? [DateFormat(@"yyyy-MM-dd HH:mm") stringFromDate:date] : MHTText(@"未定", @"Unscheduled");
    } else {
        cell.textLabel.text = [self label:key];
        if ([@[@"completed", @"importance", @"myDay"] containsObject:key]) {
            UISwitch *toggle = [[UISwitch alloc] init];
            toggle.tag = path.row;
            toggle.on = [key isEqual:@"completed"] ? Number(self.snapshot[key]).boolValue :
                [self.snapshot[key] isEqual:([key isEqual:@"importance"] ? @"high" : [MHTDomain today])];
            [toggle addTarget:self action:@selector(toggle:) forControlEvents:UIControlEventValueChanged];
            cell.accessoryView = toggle;
            cell.selectionStyle = UITableViewCellSelectionStyleNone;
        } else if (path.section == Alerts || path.section == Files) {
            cell.textLabel.textColor = [MHTTheme groupedAccentColor];
        } else {
            NSString *value = [self value:key];
            cell.detailTextLabel.text = value.length ? value : None();
            if (ReadOnlySchedule(self.snapshot) && path.section == Schedule) {
                cell.accessoryType = UITableViewCellAccessoryNone;
                cell.selectionStyle = UITableViewCellSelectionStyleNone;
            }
        }
    }
    [MHTTheme styleGroupedAccessory:cell];
    return cell;
}
- (void)toggle:(UISwitch *)sender {
    NSString *key = self.sections[Main][sender.tag];
    [self finishEditing];
    NSMutableDictionary *task = self.task;
    if (!task) return;
    if ([key isEqual:@"completed"]) MHTSetCompleted(self.taskID, sender.on);
    else {
        if ([key isEqual:@"importance"]) [MHTDomain setTask:task starred:sender.on database:MHTCurrentStore().db];
        else task[key] = sender.on ? [MHTDomain today] : [NSNull null];
        [self save:task];
    }
    [self requestRefresh];
}
// Keep the displayed child IDs and reminder order stable until UIKit finishes the swipe.
- (void)tableView:(UITableView *)tableView willBeginEditingRowAtIndexPath:(NSIndexPath *)path {
    self.swiping = YES;
    [self finishEditing];
}
- (void)tableView:(UITableView *)tableView didEndEditingRowAtIndexPath:(NSIndexPath *)path {
    self.swiping = NO;
    [self requestRefresh];
}
- (BOOL)tableView:(UITableView *)tableView canEditRowAtIndexPath:(NSIndexPath *)path {
    return (path.section == Steps || path.section == Files || path.section == Alerts) && path.row + 1 < (NSInteger)[self.sections[path.section] count];
}
- (void)tableView:(UITableView *)tableView commitEditingStyle:(UITableViewCellEditingStyle)style forRowAtIndexPath:(NSIndexPath *)path {
    if (style != UITableViewCellEditingStyleDelete) return;
    self.swiping = NO;
    [self requestRefresh];
    [self finishEditing];
    if (path.section == Alerts) { [self setReminder:nil index:path.row original:Reminders(self.snapshot)]; return; }
    NSMutableDictionary *task = self.task;
    NSDictionary *item = self.sections[path.section][path.row];
    NSMutableDictionary *child = MHTFind(Array(task[path.section == Steps ? @"steps" : @"attachments"]), String(item[@"id"]));
    if (!child) return;
    child[@"deletedAt"] = @(MHTNow());
    [self touch:child];
    [self save:task];
}

#pragma mark - Selection and native prompts
- (void)choose:(NSArray *)names path:(NSIndexPath *)path handler:(void (^)(NSInteger))handler {
    self.choice = handler;
    UIActionSheet *sheet = [[UIActionSheet alloc] initWithTitle:nil delegate:self cancelButtonTitle:nil destructiveButtonTitle:nil otherButtonTitles:nil];
    self.menu = sheet;
    for (NSString *name in names) [sheet addButtonWithTitle:name];
    sheet.cancelButtonIndex = [sheet addButtonWithTitle:MHTText(@"取消", @"Cancel")];
    if (UI_USER_INTERFACE_IDIOM() == UIUserInterfaceIdiomPad)
        [sheet showFromRect:[self.tableView rectForRowAtIndexPath:path] inView:self.tableView animated:YES];
    else [sheet showInView:self.navigationController.view];
}
- (void)actionSheet:(UIActionSheet *)sheet didDismissWithButtonIndex:(NSInteger)index {
    void (^handler)(NSInteger) = self.choice;
    self.choice = nil;
    if (handler && index >= 0 && index != sheet.cancelButtonIndex) handler(index);
}
- (void)prompt:(NSString *)key value:(NSString *)value handler:(void (^)(NSString *))handler {
    self.input = handler;
    UIAlertView *alert = [[UIAlertView alloc] initWithTitle:[self label:key] message:nil delegate:self
        cancelButtonTitle:MHTText(@"取消", @"Cancel") otherButtonTitles:MHTText(@"完成", @"Done"), nil];
    self.promptView = alert;
    alert.alertViewStyle = UIAlertViewStylePlainTextInput;
    UITextField *field = [alert textFieldAtIndex:0];
    field.text = value;
    if ([key isEqual:@"tags"]) field.placeholder = MHTText(@"用逗号分隔", @"Separate with commas");
    else field.keyboardType = UIKeyboardTypeNumberPad;
    field.clearButtonMode = UITextFieldViewModeAlways;
    [alert show];
}
- (void)alertView:(UIAlertView *)alert didDismissWithButtonIndex:(NSInteger)index {
    void (^handler)(NSString *) = self.input;
    self.input = nil;
    if (handler && index > 0) handler(Trim([alert textFieldAtIndex:0].text));
}
- (void)pick:(NSDate *)date timed:(BOOL)timed handler:(void (^)(NSDate *))handler {
    self.dateSheet = [[MHTDatePickerSheet alloc] init];
    [self.dateSheet showInView:self.navigationController.view date:date
        mode:timed ? UIDatePickerModeDateAndTime : UIDatePickerModeDate completion:handler];
}
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)path {
    [tableView deselectRowAtIndexPath:path animated:YES];
    [self finishEditing];
    if (!self.task) return;
    id item = self.sections[path.section][path.row];
    NSString *key = String(item);
    __weak MHTDetailViewController *owner = self;
    if (path.section == Steps && Dict(item)) {
        NSMutableDictionary *task = self.task;
        NSMutableDictionary *step = MHTFind(Array(task[@"steps"]), item[@"id"]);
        if (!step || Event(task)) return;
        BOOL done = !Number(step[@"completed"]).boolValue;
        step[@"completed"] = @(done);
        [self touch:step];
        if ([self save:task] && done) [MHTSound playStep:YES];
    } else if (path.section == Files) {
        if (Dict(item)) [self preview:item];
        else [self addPhoto:path];
    } else if (path.section == Repeat) [self editRule:key path:path];
    else if (path.section == Schedule && !ReadOnlySchedule(self.snapshot) && !ReadOnlySchedule(self.task)) [self editDue:key];
    else if (path.section == Alerts) {
        NSArray *original = Reminders(self.snapshot);
        NSDate *date = ReminderDate(self.snapshot, item) ?: [NSDate dateWithTimeIntervalSinceNow:3600];
        [self pick:date timed:YES handler:^(NSDate *selected) { [owner setReminder:selected index:path.row original:original]; }];
    } else if ([key isEqual:@"listId"]) {
        NSMutableArray *ids = [NSMutableArray array], *names = [NSMutableArray array];
        for (NSDictionary *list in Active(MHTCurrentStore().db[@"lists"])) {
            [ids addObject:list[@"id"]];
            [names addObject:MHTListName(list, MHTLanguage()) ?: list[@"id"]];
        }
        [self choose:names path:path handler:^(NSInteger index) {
            NSMutableDictionary *task = owner.task;
            if (!task || !MHTFind(MHTCurrentStore().db[@"lists"], ids[index])) return;
            task[key] = ids[index];
            [owner save:task];
        }];
    } else if ([key isEqual:@"tags"]) {
        [self prompt:key value:[self value:key] handler:^(NSString *value) {
            NSMutableArray *tags = [NSMutableArray array];
            for (NSString *part in [value componentsSeparatedByCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@",，"]]) {
                NSString *tag = Trim(part);
                if ([tag hasPrefix:@"#"]) tag = Trim([tag substringFromIndex:1]);
                if (tag.length && ![tags containsObject:tag]) [tags addObject:tag];
            }
            NSMutableDictionary *task = owner.task;
            task[key] = tags;
            [owner save:task];
        }];
    }
}

#pragma mark - Schedule
- (void)editDue:(NSString *)key {
    BOOL timed = [key isEqual:@"dueTime"];
    NSString *day = String(self.task[@"dueDate"]), *time = String(self.task[@"dueTime"]);
    if (!day.length) day = [MHTDomain today];
    NSDate *date = [DateFormat(@"yyyy-MM-dd HH:mm") dateFromString:[NSString stringWithFormat:@"%@ %@", day, time.length ? time : @"09:00"]];
    __weak MHTDetailViewController *owner = self;
    [self pick:date timed:timed handler:^(NSDate *selected) {
        NSMutableDictionary *task = owner.task;
        if (!task || ReadOnlySchedule(task)) return;
        if (selected) {
            task[@"dueDate"] = [DateFormat(@"yyyy-MM-dd") stringFromDate:selected];
            if (timed) {
                task[@"dueTime"] = [DateFormat(@"HH:mm") stringFromDate:selected];
                task[@"isAllDay"] = @NO;
            }
        } else {
            if (!timed) {
                if (Dict(task[@"recurrence"])) { Notice(MHTText(@"请先关闭重复。", @"Turn off repeat first.")); return; }
                [task removeObjectForKey:@"dueDate"];
            }
            [task removeObjectForKey:@"dueTime"];
            task[@"isAllDay"] = @YES;
        }
        if (Array(task[@"reminders"]).count) RefreshLegacyTime(task);
        [owner save:task];
    }];
}
- (void)setReminder:(NSDate *)date index:(NSUInteger)index original:(NSArray *)original {
    NSMutableDictionary *task = self.task;
    if (!task) return;
    NSMutableArray *rules = [Reminders(task) mutableCopy];
    // Rules have no IDs. Never edit a different rule after a sync reordered the array.
    if (index < original.count && ![rules isEqualToArray:original]) {
        Notice(MHTText(@"提醒已更改，请重试。", @"Reminders changed. Please try again."));
        return;
    }
    if (date) {
        NSMutableDictionary *rule = index < original.count ? [Dict(rules[index]) mutableCopy] : nil;
        if (!rule) rule = [NSMutableDictionary dictionary];
        [rule removeObjectsForKeys:@[@"minutes", @"days", @"time"]];
        rule[@"kind"] = @"absolute";
        rule[@"at"] = @((long long)(date.timeIntervalSince1970 / 60) * 60000LL);
        if (index < original.count) rules[index] = rule;
        else [rules addObject:rule];
    } else if (index < original.count) [rules removeObjectAtIndex:index];
    else return;
    task[@"reminders"] = rules;
    RefreshLegacyTime(task);
    [self save:task];
}
- (void)setRuleKey:(NSString *)key value:(id)value frequency:(NSString *)frequency {
    NSMutableDictionary *task = self.task;
    if (!task || Event(task)) return;
    NSMutableDictionary *rule = [Dict(task[@"recurrence"]) mutableCopy] ?: [NSMutableDictionary dictionary];
    if (![String(rule[@"freq"]) isEqual:frequency]) {
        Notice(MHTText(@"重复规则已更改，请重试。", @"Repeat changed. Please try again."));
        return;
    }
    if ([key isEqual:@"freq"] && !String(value).length) [task removeObjectForKey:@"recurrence"];
    else {
        if ([key isEqual:@"freq"] && ![frequency isEqual:value]) {
            [rule removeObjectsForKeys:@[@"byWeekday", @"anchorDay", @"anchorMonth"]];
        }
        if (value) rule[key] = value;
        else [rule removeObjectForKey:key];
        if (!Number(rule[@"interval"]).integerValue) rule[@"interval"] = @1;
        if (!String(task[@"dueDate"]).length) {
            task[@"dueDate"] = [MHTDomain today];
            if (Array(task[@"reminders"]).count) RefreshLegacyTime(task);
        }
        task[@"recurrence"] = rule;
    }
    [self save:task];
}
- (void)editRule:(NSString *)key path:(NSIndexPath *)path {
    NSDictionary *rule = Dict(self.snapshot[@"recurrence"]);
    NSString *frequency = String(rule[@"freq"]);
    __weak MHTDetailViewController *owner = self;
    void (^apply)(id) = ^(id value) { [owner setRuleKey:key value:value frequency:frequency]; };
    if ([key isEqual:@"freq"]) {
        [self choose:FrequencyNames() path:path handler:^(NSInteger index) { apply(Frequencies()[index]); }];
    } else if ([key isEqual:@"basis"]) {
        [self choose:@[MHTText(@"按计划日期", @"Schedule"), MHTText(@"按完成日期", @"Completion")]
                 path:path handler:^(NSInteger index) { apply(index ? @"completion" : @"schedule"); }];
    } else if ([key isEqual:@"byWeekday"]) {
        NSMutableArray *days = [Array(rule[key]) mutableCopy];
        NSMutableArray *names = [Weekdays() mutableCopy];
        for (NSInteger i = 0; i < 7; i++) if ([days containsObject:@(i)]) names[i] = [@"✓ " stringByAppendingString:names[i]];
        [self choose:names path:path handler:^(NSInteger index) {
            if ([days containsObject:@(index)]) [days removeObject:@(index)];
            else [days addObject:@(index)];
            apply(days.count ? days : nil);
        }];
    } else if ([key isEqual:@"endDate"]) {
        NSDateFormatter *format = DateFormat(@"yyyy-MM-dd");
        [self pick:[format dateFromString:String(rule[key])] timed:NO handler:^(NSDate *date) {
            apply(date ? [format stringFromDate:date] : nil);
        }];
    } else {
        BOOL month = [key isEqual:@"anchorMonth"];
        NSInteger maximum = month ? 12 : [key isEqual:@"anchorDay"] ? 31 : 9999;
        [self prompt:key value:Number(rule[key]) ? [self value:key] : @"" handler:^(NSString *text) {
            if (!text.length) { apply(nil); return; }
            NSInteger number = text.integerValue;
            if (number < 1 || number > maximum || [text rangeOfCharacterFromSet:[[NSCharacterSet decimalDigitCharacterSet] invertedSet]].location != NSNotFound) {
                Notice([NSString stringWithFormat:MHTText(@"请输入 1 至 %ld。", @"Enter 1 to %ld."), (long)maximum]);
                return;
            }
            apply(@(month ? number - 1 : number));
        }];
    }
}

#pragma mark - Attachments
- (void)addPhoto:(NSIndexPath *)path {
    NSMutableArray *names = [NSMutableArray array], *sources = [NSMutableArray array];
    if ([UIImagePickerController isSourceTypeAvailable:UIImagePickerControllerSourceTypeCamera]) {
        [names addObject:MHTText(@"拍照", @"Camera")];
        [sources addObject:@(UIImagePickerControllerSourceTypeCamera)];
    }
    if ([UIImagePickerController isSourceTypeAvailable:UIImagePickerControllerSourceTypePhotoLibrary]) {
        [names addObject:MHTText(@"从相册选择", @"Photo library")];
        [sources addObject:@(UIImagePickerControllerSourceTypePhotoLibrary)];
    }
    if (!names.count) { Notice(MHTText(@"照片不可用", @"Photos unavailable")); return; }
    __weak MHTDetailViewController *owner = self;
    [self choose:names path:path handler:^(NSInteger index) {
        if (!owner.task) return;
        UIImagePickerController *picker = [[UIImagePickerController alloc] init];
        picker.delegate = owner;
        picker.sourceType = [sources[index] integerValue];
        if (UI_USER_INTERFACE_IDIOM() == UIUserInterfaceIdiomPad && picker.sourceType != UIImagePickerControllerSourceTypeCamera) {
            owner.photos = [[UIPopoverController alloc] initWithContentViewController:picker];
            CGRect anchor = [owner.tableView rectForRowAtIndexPath:[NSIndexPath indexPathForRow:[owner.sections[Files] count] - 1 inSection:Files]];
            [owner.photos presentPopoverFromRect:anchor inView:owner.tableView
                         permittedArrowDirections:UIPopoverArrowDirectionAny animated:YES];
        } else [owner presentViewController:picker animated:YES completion:nil];
    }];
}
- (void)imagePickerControllerDidCancel:(UIImagePickerController *)picker {
    if (self.photos.popoverVisible) [self.photos dismissPopoverAnimated:YES];
    else [picker dismissViewControllerAnimated:YES completion:nil];
    self.photos = nil;
}
- (void)imagePickerController:(UIImagePickerController *)picker didFinishPickingMediaWithInfo:(NSDictionary *)info {
    UIImage *image = info[UIImagePickerControllerOriginalImage];
    [self imagePickerControllerDidCancel:picker];
    NSMutableDictionary *task = self.task;
    if (!image || !task) return;
    NSError *error = nil;
    NSData *data = UIImageJPEGRepresentation(image, 0.85);
    if (!data) { Notice(MHTText(@"无法读取照片", @"Cannot read photo")); return; }
    NSMutableDictionary *attachment = [[MHTCurrentStore() importData:data name:MHTText(@"照片.jpg", @"Photo.jpg") mime:@"image/jpeg" error:&error] mutableCopy];
    if (!attachment) { MHTShowError(error); return; }
    [self touch:attachment];
    NSMutableArray *files = [Array(task[@"attachments"]) mutableCopy];
    [files addObject:attachment];
    task[@"attachments"] = files;
    [self save:task];
}
- (void)preview:(NSDictionary *)item {
    NSString *identifier = String(item[@"id"]), *relative = String(item[@"relPath"]);
    __weak MHTDetailViewController *owner = self;
    [MHTSync() ensureAttachment:relative completion:^(NSError *error) {
        MHTDetailViewController *controller = owner;
        if (!controller || controller.navigationController.topViewController != controller || controller.presentedViewController) return;
        NSDictionary *file = MHTFind(Array(controller.task[@"attachments"]), identifier);
        if (![file[@"relPath"] isEqual:relative]) return;
        if (error) { MHTShowError(error); return; }
        NSString *path = [MHTCurrentStore() attachmentPath:relative];
        if (!path) { Notice(MHTText(@"附件不可用", @"Attachment unavailable")); return; }
        controller.document = [UIDocumentInteractionController interactionControllerWithURL:[NSURL fileURLWithPath:path]];
        controller.document.delegate = controller;
        controller.document.name = String(file[@"name"]);
        if (![controller.document presentPreviewAnimated:YES]) Notice(MHTText(@"无法预览此文件", @"No preview available"));
    }];
}
- (UIViewController *)documentInteractionControllerViewControllerForPreview:(UIDocumentInteractionController *)controller {
    return self.navigationController;
}
@end
