#import "MHTSettingsViewController.h"
#import "MHTSettingsForm.h"
#import "MHTProfileViewController.h"
#import "MHTWebDAVViewController.h"

@implementation MHTSettingsViewController {
    NSArray *_headers, *_groups;
    NSDictionary *_choices;
    NSString *_choiceKey;
    id _selected;
}

- (instancetype)init {
    return [super initWithStyle:UITableViewStyleGrouped];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [MHTTheme styleGroupedTable:self.tableView];
    [MHTTheme styleNavigation:self.navigationController];
    if (!_choiceKey) {
        self.title = MHTText(@"设置", @"Settings");
        NSString *system = MHTText(@"跟随系统", @"System");
        _headers = @[@"", MHTText(@"外观", @"Appearance"), MHTText(@"任务", @"Tasks"),
                     MHTText(@"我的一天", @"My Day"), MHTText(@"智能列表", @"Smart Lists")];
        // Rows: key, label, optional default. Smart view flags live in a nested dictionary.
        _groups = @[
            @[@[@"profile", MHTText(@"个人资料", @"Profile")], @[@"webdav", MHTText(@"WebDAV 多端同步", @"WebDAV Sync")]],
            @[@[@"language", MHTText(@"语言", @"Language"), @"system"],
              @[@"theme", MHTText(@"主题", @"Theme"), @"system"],
              @[@"weekStartsOn", MHTText(@"每周开始于", @"Week Starts"), @1],
              @[@"showListAccentDots", MHTText(@"清单色点", @"List Colors"), @YES]],
            @[@[@"reminderEnabled", MHTText(@"任务提醒", @"Reminders"), @YES],
              @[@"appBadgeMode", MHTText(@"应用角标", @"App Badge"), @"myday"],
              @[@"playCompletionSound", MHTText(@"完成提示音", @"Completion Sound"), @YES],
              @[@"addTasksOnTop", MHTText(@"新任务置顶", @"New Tasks First"), @YES],
              @[@"moveStarredToTop", MHTText(@"重要任务置顶", @"Starred First"), @YES],
              @[@"confirmBeforeDelete", MHTText(@"删除前确认", @"Confirm Deletion"), @YES]],
            @[@[@"showDueTodayInMyDay", MHTText(@"显示今天到期", @"Include Due Today"), @YES],
              @[@"showOverdueInMyDay", MHTText(@"显示已逾期", @"Include Overdue"), @NO],
              @[@"myDayRollover", MHTText(@"未完成任务顺延", @"Carry Over"), @"off"]],
            @[@[@"smart.tomorrow", MHTText(@"明天", @"Tomorrow"), @NO],
              @[@"smart.important", MHTText(@"重要", @"Important"), @YES],
              @[@"smart.planned", MHTText(@"计划内", @"Planned"), @YES],
              @[@"smart.calendar", MHTText(@"日历", @"Calendar"), @YES],
              @[@"smart.all", MHTText(@"全部", @"All"), @YES],
              @[@"smart.completed", MHTText(@"已完成", @"Completed"), @YES],
              @[@"autoHideEmptySmartLists", MHTText(@"自动隐藏空列表", @"Hide Empty Lists"), @NO]]
        ];
        NSString *off = MHTText(@"关闭", @"Off");
        _choices = @{
            @"language": @[@[@"system", system], @[@"zh-CN", MHTText(@"简体中文", @"Simplified Chinese")], @[@"en", MHTText(@"英语", @"English")]],
            @"theme": @[@[@"system", system], @[@"light", MHTText(@"浅色", @"Light")], @[@"dark", MHTText(@"深色", @"Dark")]],
            @"weekStartsOn": @[@[@"system", system], @[@0, MHTText(@"周日", @"Sunday")], @[@1, MHTText(@"周一", @"Monday")],
                @[@2, MHTText(@"周二", @"Tuesday")], @[@3, MHTText(@"周三", @"Wednesday")], @[@4, MHTText(@"周四", @"Thursday")],
                @[@5, MHTText(@"周五", @"Friday")], @[@6, MHTText(@"周六", @"Saturday")]],
            @"myDayRollover": @[@[@"off", off], @[@"prompt", MHTText(@"先询问", @"Ask")], @[@"auto", MHTText(@"自动", @"Automatic")]],
            @"appBadgeMode": @[@[@"off", off], @[@"myday", MHTText(@"我的一天", @"My Day")],
                @[@"overdue_and_today", MHTText(@"逾期和今天", @"Overdue & Today")]]
        };
    }
    [self.tableView reloadData];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return _groups.count; }
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return [_groups[section] count];
}
- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    return [_headers[section] length] ? _headers[section] : nil;
}
- (CGFloat)tableView:(UITableView *)tableView heightForHeaderInSection:(NSInteger)section {
    return [MHTTheme groupedHeaderHeight:[self tableView:tableView titleForHeaderInSection:section] inTable:tableView];
}
- (UIView *)tableView:(UITableView *)tableView viewForHeaderInSection:(NSInteger)section {
    return [MHTTheme groupedHeaderView:[self tableView:tableView titleForHeaderInSection:section] inTable:tableView];
}

- (void)toggle:(UISwitch *)sender {
    NSString *key = sender.accessibilityIdentifier;
    NSMutableDictionary *settings = MHTCurrentStore().db[@"settings"];
    NSString *storageKey = [key hasPrefix:@"smart."] ? @"smartListVisibility" : key;
    id old = settings[storageKey];
    if ([key hasPrefix:@"smart."]) {
        NSMutableDictionary *visibility = [SettingObject(settings[@"smartListVisibility"]) mutableCopy] ?: [NSMutableDictionary dictionary];
        visibility[[key substringFromIndex:6]] = @(sender.on);
        settings[@"smartListVisibility"] = visibility;
    } else settings[key] = @(sender.on);
    if (!MHTSave()) {
        SettingSet(settings, storageKey, old);
        sender.on = !sender.on;
    }
}

- (id)selectedValue:(NSArray *)row {
    id current = MHTCurrentStore().db[@"settings"][row[0]];
    for (NSArray *option in _choices[row[0]]) if ([option[0] isEqual:current]) return option[0];
    return row[2];
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)path {
    NSArray *row = _groups[path.section][path.row];
    UITableViewCell *cell = SettingCell(row[1]);
    NSDictionary *settings = MHTCurrentStore().db[@"settings"];
    if (_choiceKey) {
        if ([row[0] isEqual:_selected]) cell.accessoryType = UITableViewCellAccessoryCheckmark;
        [MHTTheme styleGroupedAccessory:cell];
        return cell;
    }
    NSString *key = row[0];
    cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    if ([key isEqual:@"profile"]) cell.detailTextLabel.text = MHTProfile(MHTCurrentStore().db)[@"name"];
    else if ([key isEqual:@"webdav"]) cell.detailTextLabel.text = SettingString(settings[@"webdavUser"]);
    else if (_choices[key]) {
        id selected = [self selectedValue:row];
        for (NSArray *option in _choices[key]) if ([option[0] isEqual:selected]) cell.detailTextLabel.text = option[1];
    } else {
        id value = [key hasPrefix:@"smart."] ? SettingObject(settings[@"smartListVisibility"])[[key substringFromIndex:6]] : settings[key];
        UISwitch *toggle = [[UISwitch alloc] initWithFrame:CGRectZero];
        toggle.on = [value isKindOfClass:[NSNumber class]] ? [value boolValue] : [row[2] boolValue];
        toggle.accessibilityIdentifier = key;
        [toggle addTarget:self action:@selector(toggle:) forControlEvents:UIControlEventValueChanged];
        cell.accessoryView = toggle;
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
    }
    [MHTTheme styleGroupedAccessory:cell];
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)path {
    [tableView deselectRowAtIndexPath:path animated:YES];
    NSArray *row = _groups[path.section][path.row];
    NSMutableDictionary *settings = MHTCurrentStore().db[@"settings"];
    if (_choiceKey) {
        id previous = settings[_choiceKey];
        settings[_choiceKey] = row[0];
        if (!MHTSave()) { SettingSet(settings, _choiceKey, previous); return; }
        [self.navigationController popViewControllerAnimated:YES];
        return;
    }
    NSString *key = row[0];
    UIViewController *next = nil;
    if ([key isEqual:@"profile"]) next = [[MHTProfileViewController alloc] init];
    else if ([key isEqual:@"webdav"]) next = [[MHTWebDAVViewController alloc] init];
    else if (_choices[key]) {
        MHTSettingsViewController *picker = [[MHTSettingsViewController alloc] init];
        picker.title = row[1];
        picker->_choiceKey = key;
        picker->_groups = @[_choices[key]];
        picker->_selected = [self selectedValue:row];
        next = picker;
    }
    if (next) [self.navigationController pushViewController:next animated:YES];
}
@end
