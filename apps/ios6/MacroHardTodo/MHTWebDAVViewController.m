#import "MHTWebDAVViewController.h"
#import "MHTSettingsForm.h"
#import "MHTWebDAVClient.h"

static NSString *TrimField(UITextField *field) {
    return [SettingString(field.text) stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
}

@interface MHTWebDAVViewController () <UITextFieldDelegate, UIAlertViewDelegate>
@end

@implementation MHTWebDAVViewController {
    NSArray *_rows;
    UITextField *_url, *_user, *_password, *_passphrase;
    UISwitch *_insecure, *_encrypt, *_automatic;
    UITableViewCell *_lastSync;
    UIAlertView *_confirmation;
    NSDictionary *_confirmedAccount;
    BOOL _failed;
}

- (instancetype)init { return [super initWithStyle:UITableViewStyleGrouped]; }

- (UITableViewCell *)switchCell:(NSString *)label control:(UISwitch *)control {
    UITableViewCell *cell = SettingCell(label);
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
    cell.accessoryView = control;
    [control addTarget:self action:@selector(toggle:) forControlEvents:UIControlEventValueChanged];
    return cell;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = MHTText(@"WebDAV 同步", @"WebDAV Sync");
    [MHTTheme styleGroupedTable:self.tableView];
    _url = [UITextField new];
    _url.keyboardType = UIKeyboardTypeURL;
    [MHTTheme styleTextField:_url placeholder:@"https://…" blue:YES];
    _user = [UITextField new];
    _password = [UITextField new];
    _passphrase = [UITextField new];
    _password.secureTextEntry = _passphrase.secureTextEntry = YES;
    _automatic = [UISwitch new];
    _encrypt = [UISwitch new];
    _insecure = [UISwitch new];
    _lastSync = SettingCell(MHTText(@"上次同步", @"Last Sync"));
    _lastSync.selectionStyle = UITableViewCellSelectionStyleNone;
    UITableViewCell *test = SettingCell(MHTText(@"测试连接", @"Test Connection"));
    UITableViewCell *sync = SettingCell(MHTText(@"立即同步", @"Sync Now"));
    test.textLabel.textColor = sync.textLabel.textColor = [MHTTheme groupedAccentColor];
    UITableViewCell *clear = SettingCell(MHTText(@"清除本机同步配置", @"Clear Local Sync Settings"));
    clear.textLabel.textColor = [MHTTheme groupedDestructiveColor];
    _rows = @[
        @[SettingField(MHTText(@"地址", @"Server"), _url, self.view, self),
          SettingField(MHTText(@"账号", @"Username"), _user, self.view, self),
          SettingField(MHTText(@"密码", @"Password"), _password, self.view, self)],
        @[[self switchCell:MHTText(@"允许 HTTP / 自签名证书", @"Allow HTTP / Self-Signed") control:_insecure]],
        @[SettingField(MHTText(@"加密口令", @"Passphrase"), _passphrase, self.view, self),
          [self switchCell:MHTText(@"MHT1 数据加密", @"MHT1 Encryption") control:_encrypt]],
        @[[self switchCell:MHTText(@"更改后自动同步", @"Sync on Change") control:_automatic], test, sync, _lastSync],
        @[clear]
    ];
    [self loadAccount];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(updateDate:) name:MHTDidChangeNotification object:nil];
}

- (void)dealloc {
    _confirmation.delegate = nil;
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)viewWillDisappear:(BOOL)animated {
    [self.view endEditing:YES];
    BOOL unsavedHTTP = [self accountChanged] && [TrimField(_url).lowercaseString hasPrefix:@"http://"];
    if (unsavedHTTP && self.isMovingFromParentViewController) MHTShowError(MHTDAVError(@"WEBDAV_HTTPS_REQUIRED"));
    [super viewWillDisappear:animated];
}

- (void)updateDate:(NSNotification *)note {
    id stamp = MHTCurrentStore().db[@"settings"][@"lastSyncAt"];
    NSString *label = MHTText(@"从未", @"Never");
    if ([stamp isKindOfClass:[NSNumber class]] && [stamp doubleValue] > 0) {
        NSDate *date = [NSDate dateWithTimeIntervalSince1970:[stamp doubleValue] / 1000.0];
        label = [NSDateFormatter localizedStringFromDate:date dateStyle:NSDateFormatterShortStyle timeStyle:NSDateFormatterShortStyle];
    }
    _lastSync.detailTextLabel.text = label;
    [_lastSync setNeedsLayout];
}

- (void)loadAccount {
    NSDictionary *settings = MHTCurrentStore().db[@"settings"], *secrets = MHTCurrentStore().secrets;
    self.navigationItem.prompt = nil;
    _url.text = SettingString(settings[@"webdavUrl"]);
    _user.text = SettingString(settings[@"webdavUser"]);
    _automatic.on = [settings[@"webdavAutoSyncOnChange"] isEqual:@YES];
    _encrypt.on = [settings[@"webdavEncrypt"] isEqual:@YES];
    _insecure.on = [secrets[@"webdavAllowInsecure"] isEqual:@YES];
    NSString *saved = MHTText(@"已保存", @"Saved"), *empty = MHTText(@"未设置", @"Not Set");
    [MHTTheme styleTextField:_password placeholder:SettingString(secrets[@"webdavPassword"]).length ? saved : empty blue:YES];
    [MHTTheme styleTextField:_passphrase placeholder:SettingString(secrets[@"webdavPassphrase"]).length ? saved : empty blue:YES];
    [self updateDate:nil];
}

- (NSDictionary *)account {
    return @{@"webdavUrl":TrimField(_url), @"webdavUser":TrimField(_user)};
}

- (BOOL)accountChanged {
    NSDictionary *settings = MHTCurrentStore().db[@"settings"];
    return ![TrimField(_url) isEqual:SettingString(settings[@"webdavUrl"])] ||
           ![TrimField(_user) isEqual:SettingString(settings[@"webdavUser"])];
}

// configure: owns both atomic installs and resets all account-bound flags and secrets.
// Do not call MHTSave here: changing a credential must not initiate an upload.
- (void)apply:(NSDictionary *)patch {
    NSError *error = nil;
    _failed = ![MHTSync() configure:patch error:&error];
    if (_failed) {
        MHTShowError(error);
        if (![self accountChanged]) [self loadAccount];
        else self.navigationItem.prompt = MHTText(@"更改未保存", @"Changes not saved");
        return;
    }
    [self loadAccount];
    [[NSNotificationCenter defaultCenter] postNotificationName:MHTDidChangeNotification object:nil];
}

- (void)textFieldDidBeginEditing:(UITextField *)field { _failed = NO; }
- (BOOL)textFieldShouldReturn:(UITextField *)field { return [field resignFirstResponder]; }
- (void)textFieldDidEndEditing:(UITextField *)field {
    if (field == _url || field == _user) {
        if (![self accountChanged]) { [self loadAccount]; return; }
        _automatic.on = _insecure.on = _encrypt.on = NO;
        _password.placeholder = _passphrase.placeholder = MHTText(@"未设置", @"Not Set");
        // HTTP is a draft until explicitly authorized for this exact account.
        if ([TrimField(_url).lowercaseString hasPrefix:@"http://"]) {
            self.navigationItem.prompt = MHTText(@"尚未保存：请确认 HTTP 权限", @"Not saved: allow HTTP to continue");
            return;
        }
        [self apply:[self account]];
        return;
    }
    NSString *secret = [field.text copy];
    field.text = @"";
    if (!secret.length || ![self ready]) return;
    if (field == _password) [self apply:@{@"webdavPassword":secret}];
    else [self apply:@{@"webdavPassphrase":secret, @"webdavEncrypt":@YES}];
}

- (BOOL)ready {
    if (_failed) {
        MHTShowError(MHTDAVError(@"INVALID_CONFIG"));
        return NO;
    }
    if ([self accountChanged]) {
        MHTShowError(MHTDAVError([TrimField(_url).lowercaseString hasPrefix:@"http://"] ? @"WEBDAV_HTTPS_REQUIRED" : @"WEBDAV_URL"));
        return NO;
    }
    if (!TrimField(_url).length || !TrimField(_user).length) {
        MHTShowError(MHTDAVError(@"CONFIG_MISSING"));
        return NO;
    }
    return YES;
}

- (void)confirm:(NSInteger)tag message:(NSString *)message {
    _confirmedAccount = [self account];
    _confirmation = [[UIAlertView alloc] initWithTitle:self.title message:message delegate:self
        cancelButtonTitle:MHTText(@"取消", @"Cancel") otherButtonTitles:MHTText(@"继续", @"Continue"), nil];
    _confirmation.tag = tag;
    [_confirmation show];
}

- (void)alertView:(UIAlertView *)alert didDismissWithButtonIndex:(NSInteger)index {
    if (alert != _confirmation || index == alert.cancelButtonIndex || ![_confirmedAccount isEqual:[self account]]) return;
    if (alert.tag == 1) {
        NSMutableDictionary *patch = [_confirmedAccount mutableCopy];
        patch[@"webdavAllowInsecure"] = @YES;
        [self apply:patch];
    } else if (alert.tag == 2) [self apply:@{@"webdavEncrypt":@NO}];
    else [self apply:@{@"webdavUrl":@"", @"webdavUser":@"", @"webdavPassword":@"", @"webdavPassphrase":@"",
                       @"webdavAllowInsecure":@NO, @"webdavEncrypt":@NO, @"webdavAutoSyncOnChange":@NO}];
}

- (void)toggle:(UISwitch *)sender {
    BOOL enable = sender.on;
    sender.on = !enable;
    _failed = NO;
    [self.view endEditing:YES];
    if (_failed) return;
    if (sender == _insecure && enable) {
        NSError *error = nil;
        if (![MHTWebDAVClient validateSettings:[self account] secrets:@{@"webdavAllowInsecure":@YES} error:&error]) {
            MHTShowError(error);
            return;
        }
        NSString *host = [NSURL URLWithString:TrimField(_url)].host;
        if (!host.length || !TrimField(_user).length) { MHTShowError(MHTDAVError(@"CONFIG_MISSING")); return; }
        [self confirm:1 message:[NSString stringWithFormat:MHTText(@"仅对 %@ 放宽连接安全检查？只在可信内网使用。密码和数据可能被截获。",
            @"Allow HTTP or untrusted certificates for %@ only? Use only on a trusted LAN. Passwords and data may be intercepted."), host]];
    } else if (sender == _insecure && !enable && [TrimField(_url).lowercaseString hasPrefix:@"http://"]) {
        [self confirm:3 message:MHTText(@"HTTP 无法在安全模式下使用。清除本机账号、密码与口令？也可取消并改用 HTTPS。",
            @"HTTP requires this exception. Forget the account, password and passphrase on this device? Or cancel and switch to HTTPS.")];
    } else if ([self ready]) {
        if (sender == _encrypt && !enable) {
            [self confirm:2 message:MHTText(@"下次同步将上传未加密的数据文件。确定关闭加密？", @"The next sync will upload an unencrypted document. Turn encryption off?")];
        } else {
            NSString *key = sender == _insecure ? @"webdavAllowInsecure" : sender == _encrypt ? @"webdavEncrypt" : @"webdavAutoSyncOnChange";
            [self apply:@{key:@(enable)}];
        }
    }
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return _rows.count; }
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section { return [_rows[section] count]; }
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)path { return _rows[path.section][path.row]; }
- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    if (section == 0) return MHTText(@"输入目录或 JSON 文件地址。更改地址或账号会重置凭据和同步选项。密码留空不变。",
        @"Enter a folder or JSON URL. Changing the URL or username resets credentials and sync options. Blank passwords keep the saved value.");
    if (section == 1) return MHTText(@"仅限可信内网。使用 HTTP 时，请先填写地址和账号，再开启此项以保存。",
        @"Trusted networks only. For HTTP, enter the URL and username, then enable this switch to save.");
    if (section == 2) return MHTText(@"输入口令即启用数据文件加密，附件和头像除外。所有设备须使用相同口令。留空不变。",
        @"Entering a passphrase encrypts the document, not attachments or avatars. Use the same passphrase on every device. Leave blank to keep it.");
    return nil;
}
- (CGFloat)tableView:(UITableView *)tableView heightForFooterInSection:(NSInteger)section {
    return [MHTTheme groupedFooterHeight:[self tableView:tableView titleForFooterInSection:section] inTable:tableView];
}
- (UIView *)tableView:(UITableView *)tableView viewForFooterInSection:(NSInteger)section {
    return [MHTTheme groupedFooterView:[self tableView:tableView titleForFooterInSection:section] inTable:tableView];
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)path {
    [tableView deselectRowAtIndexPath:path animated:YES];
    if (path.section == 0) { [@[_url, _user, _password][path.row] becomeFirstResponder]; return; }
    if (path.section == 2 && !path.row) { [_passphrase becomeFirstResponder]; return; }
    BOOL wasEditing = _url.isFirstResponder || _user.isFirstResponder || _password.isFirstResponder || _passphrase.isFirstResponder;
    [self.view endEditing:YES];
    if (_failed && wasEditing) return;
    if (path.section == 4) {
        [self confirm:3 message:MHTText(@"移除此设备上的同步账号、密码和加密口令？本地任务与远端文件将保留。",
            @"Forget this account, password and passphrase? Local tasks and remote files will remain.")];
        return;
    }
    if (path.section != 3 || (path.row != 1 && path.row != 2) || ![self ready]) return;
    BOOL test = path.row == 1;
    UIActivityIndicatorView *spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleWhite];
    [spinner startAnimating];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithCustomView:spinner];
    tableView.userInteractionEnabled = NO;
    void (^finished)(NSError *) = ^(NSError *error) {
        self.navigationItem.rightBarButtonItem = nil;
        self.tableView.userInteractionEnabled = YES;
        if (!self.view.window) return;
        if (error) { if (test) MHTShowError(error); return; }
        [self updateDate:nil];
        NSString *message = test ? MHTText(@"连接成功。", @"Connection succeeded.") : MHTText(@"同步完成。", @"Sync finished.");
        [[[UIAlertView alloc] initWithTitle:self.title message:message delegate:nil cancelButtonTitle:MHTText(@"好", @"OK") otherButtonTitles:nil] show];
    };
    if (test) [MHTSync() testConnection:finished];
    else MHTRunSync(finished);
}
@end
