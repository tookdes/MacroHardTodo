#import "MHTProfileViewController.h"
#import "MHTSettingsForm.h"

// Seed the first shared edit from the legacy local profile, never from display fallbacks.
static NSDictionary *ProfileValues(NSDictionary *db) {
    NSDictionary *entry = SettingObject(SettingObject(db[@"shared"])[@"profile"]);
    NSDictionary *value = SettingObject(entry[@"value"]);
    if (value) return value;
    NSDictionary *settings = db[@"settings"];
    NSMutableDictionary *local = [NSMutableDictionary dictionary];
    SettingSet(local, @"name", settings[@"profileName"]);
    SettingSet(local, @"subtitle", settings[@"profileSubtitle"]);
    SettingSet(local, @"avatar", settings[@"avatar"]);
    return local;
}

static id ProfileChange(NSString *key, id previous, id change) {
    if (![key isEqual:@"avatar"] || !change) return change;
    // Keep extensions independently in each copy; a local extension need not be public.
    NSMutableDictionary *image = [SettingObject(previous) mutableCopy] ?: [NSMutableDictionary dictionary];
    [image addEntriesFromDictionary:change];
    return image;
}

static void SaveProfileField(NSString *key, id change) {
    NSMutableDictionary *db = MHTCurrentStore().db;
    id previous = db[@"shared"][@"profile"];
    NSMutableDictionary *entry = [SettingObject(previous) mutableCopy] ?: [NSMutableDictionary dictionary];
    NSMutableDictionary *value = [ProfileValues(db) mutableCopy];
    SettingSet(value, key, ProfileChange(key, value[key], change));
    entry[@"value"] = value;
    MHTTouch(entry, db[@"deviceId"]);
    db[@"shared"][@"profile"] = entry;
    NSString *localKey = [@{@"name":@"profileName", @"subtitle":@"profileSubtitle", @"avatar":@"avatar"} objectForKey:key];
    id local = db[@"settings"][localKey];
    SettingSet(db[@"settings"], localKey, ProfileChange(key, local, change));
    if (!MHTSave()) {
        SettingSet(db[@"settings"], localKey, local);
        SettingSet(db[@"shared"], @"profile", previous);
    }
}

@interface MHTProfileViewController () <UITextFieldDelegate, UIImagePickerControllerDelegate,
    UINavigationControllerDelegate, UIPopoverControllerDelegate>
@end

@implementation MHTProfileViewController {
    NSArray *_fields, *_rows;
    NSString *_original, *_requestedPath;
    UIImageView *_avatar;
    UITableViewCell *_clear;
    UIPopoverController *_popover;
}

- (instancetype)init { return [super initWithStyle:UITableViewStyleGrouped]; }

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = MHTText(@"个人资料", @"Profile");
    [MHTTheme styleGroupedTable:self.tableView];
    UITableViewCell *photo = SettingCell(MHTText(@"头像", @"Picture"));
    photo.selectionStyle = UITableViewCellSelectionStyleNone;
    _avatar = [[UIImageView alloc] initWithFrame:CGRectMake(0, 0, 64, 64)];
    [MHTTheme styleAvatar:_avatar];
    photo.accessoryView = _avatar;
    UITableViewCell *album = SettingCell(MHTText(@"从相册选择", @"Choose Photo"));
    album.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    [MHTTheme styleGroupedAccessory:album];
    UITableViewCell *camera = SettingCell(MHTText(@"拍照", @"Take Photo"));
    camera.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    [MHTTheme styleGroupedAccessory:camera];
    _clear = SettingCell(MHTText(@"移除头像", @"Remove Picture"));
    NSMutableArray *pictures = [NSMutableArray arrayWithObject:photo];
    if ([UIImagePickerController isSourceTypeAvailable:UIImagePickerControllerSourceTypePhotoLibrary]) [pictures addObject:album];
    if ([UIImagePickerController isSourceTypeAvailable:UIImagePickerControllerSourceTypeCamera]) [pictures addObject:camera];
    camera.tag = UIImagePickerControllerSourceTypeCamera;
    album.tag = UIImagePickerControllerSourceTypePhotoLibrary;
    [pictures addObject:_clear];
    UITextField *name = [UITextField new], *subtitle = [UITextField new];
    _fields = @[name, subtitle];
    [MHTTheme styleTextField:name placeholder:@"MacroHard Todo" blue:YES];
    name.clearButtonMode = subtitle.clearButtonMode = UITextFieldViewModeWhileEditing;
    _rows = @[pictures, @[SettingField(MHTText(@"昵称", @"Name"), name, self.view, self),
                          SettingField(MHTText(@"副标题", @"Subtitle"), subtitle, self.view, self)]];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(refresh:) name:MHTDidChangeNotification object:nil];
    [self refresh:nil];
}

- (void)dealloc { [[NSNotificationCenter defaultCenter] removeObserver:self]; }

- (void)refresh:(NSNotification *)notification {
    MHTStore *store = MHTCurrentStore();
    NSDictionary *values = ProfileValues(store.db);
    UITextField *name = _fields[0], *subtitle = _fields[1];
    if (!name.isFirstResponder) name.text = SettingString(values[@"name"]);
    if (!subtitle.isFirstResponder) subtitle.text = SettingString(values[@"subtitle"]);
    [MHTTheme styleTextField:subtitle placeholder:SettingString(store.db[@"settings"][@"webdavUser"]) blue:YES];
    NSString *rel = SettingString(SettingObject(values[@"avatar"])[@"relPath"]);
    NSString *path = rel.length ? [store attachmentPath:rel] : nil;
    _clear.userInteractionEnabled = rel.length > 0;
    _clear.textLabel.textColor = rel.length ? [MHTTheme groupedDestructiveColor] : [MHTTheme groupedDisabledColor];
    UIImage *image = path ? [UIImage imageWithContentsOfFile:path] : nil;
    _avatar.image = image ?: [UIImage imageNamed:@"MHTDefaultAvatar"];
    if (image || !path || [_requestedPath isEqual:rel]) return;
    _requestedPath = [rel copy];
    __weak MHTProfileViewController *weakSelf = self;
    [MHTSync() ensureAttachment:rel completion:^(NSError *error) {
        MHTProfileViewController *controller = weakSelf;
        if (!controller || ![controller->_requestedPath isEqual:rel]) return;
        if (!error) [controller refresh:nil];
        controller->_requestedPath = nil;
    }];
}

- (void)viewWillDisappear:(BOOL)animated {
    [self.view endEditing:YES];
    [_popover dismissPopoverAnimated:NO];
    _popover = nil;
    [super viewWillDisappear:animated];
}

- (void)textFieldDidBeginEditing:(UITextField *)field { _original = [field.text copy] ?: @""; }
- (BOOL)textFieldShouldReturn:(UITextField *)field { return [field resignFirstResponder]; }
- (void)textFieldDidEndEditing:(UITextField *)field {
    if (![_original isEqual:field.text ?: @""]) {
        NSString *text = [field.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        SaveProfileField(field == _fields[0] ? @"name" : @"subtitle", text.length ? text : nil);
    }
    [self refresh:nil];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return _rows.count; }
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section { return [_rows[section] count]; }
- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)path {
    return path.section == 0 && path.row == 0 ? 84 : 44;
}
- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    return section ? MHTText(@"个人资料通过 WebDAV 同步。留空可恢复默认值。", @"WebDAV syncs your profile. Leave a field blank to use its default.") : nil;
}
- (CGFloat)tableView:(UITableView *)tableView heightForFooterInSection:(NSInteger)section {
    return [MHTTheme groupedFooterHeight:[self tableView:tableView titleForFooterInSection:section] inTable:tableView];
}
- (UIView *)tableView:(UITableView *)tableView viewForFooterInSection:(NSInteger)section {
    return [MHTTheme groupedFooterView:[self tableView:tableView titleForFooterInSection:section] inTable:tableView];
}
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)path {
    return _rows[path.section][path.row];
}
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)path {
    [tableView deselectRowAtIndexPath:path animated:YES];
    UITableViewCell *cell = _rows[path.section][path.row];
    if (path.section) { [_fields[path.row] becomeFirstResponder]; return; }
    [self.view endEditing:YES];
    if (!path.row) return;
    if (cell == _clear) { SaveProfileField(@"avatar", nil); return; }
    UIImagePickerControllerSourceType source = (UIImagePickerControllerSourceType)cell.tag;
    if (![UIImagePickerController isSourceTypeAvailable:source]) return;
    UIImagePickerController *picker = [UIImagePickerController new];
    picker.sourceType = source;
    picker.allowsEditing = YES;
    picker.delegate = self;
    if (UI_USER_INTERFACE_IDIOM() == UIUserInterfaceIdiomPad && picker.sourceType != UIImagePickerControllerSourceTypeCamera) {
        _popover = [[UIPopoverController alloc] initWithContentViewController:picker];
        _popover.delegate = self;
        [_popover presentPopoverFromRect:cell.bounds inView:cell permittedArrowDirections:UIPopoverArrowDirectionAny animated:YES];
    } else [self presentViewController:picker animated:YES completion:nil];
}

- (void)popoverControllerDidDismissPopover:(UIPopoverController *)popover { _popover = nil; }
- (void)imagePickerControllerDidCancel:(UIImagePickerController *)picker {
    if (_popover) { [_popover dismissPopoverAnimated:YES]; _popover = nil; }
    else [picker dismissViewControllerAnimated:YES completion:nil];
}

- (void)imagePickerController:(UIImagePickerController *)picker didFinishPickingMediaWithInfo:(NSDictionary *)info {
    UIImage *source = info[UIImagePickerControllerEditedImage] ?: info[UIImagePickerControllerOriginalImage];
    [self imagePickerControllerDidCancel:picker];
    CGFloat side = MIN(source.size.width, source.size.height);
    NSData *jpeg = nil;
    if (side > 0) {
        // Redraw to normalize camera orientation, strip metadata and cap sync size.
        CGSize size = CGSizeMake(source.size.width * 256 / side, source.size.height * 256 / side);
        UIGraphicsBeginImageContextWithOptions(CGSizeMake(256, 256), YES, 1);
        [[UIColor whiteColor] setFill];
        UIRectFill(CGRectMake(0, 0, 256, 256));
        [source drawInRect:CGRectMake((256 - size.width) / 2, (256 - size.height) / 2, size.width, size.height)];
        UIImage *square = UIGraphicsGetImageFromCurrentImageContext();
        UIGraphicsEndImageContext();
        if (square) jpeg = UIImageJPEGRepresentation(square, 0.85);
    }
    NSError *error = nil;
    NSDictionary *avatar = jpeg.length ? [MHTCurrentStore() importData:jpeg name:@"avatar.jpg" mime:@"image/jpeg" error:&error] : nil;
    if (avatar) SaveProfileField(@"avatar", avatar);
    else if (error) MHTShowError(error);
    else [[[UIAlertView alloc] initWithTitle:self.title message:MHTText(@"无法读取图片。", @"Unable to read this photo.") delegate:nil
        cancelButtonTitle:MHTText(@"好", @"OK") otherButtonTitles:nil] show];
}
@end
