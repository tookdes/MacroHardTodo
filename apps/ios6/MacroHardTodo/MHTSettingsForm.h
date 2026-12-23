#import "MHTUI.h"

static inline NSString *SettingString(id value) {
    return [value isKindOfClass:[NSString class]] ? value : @"";
}

static inline NSDictionary *SettingObject(id value) {
    return [value isKindOfClass:[NSDictionary class]] ? value : nil;
}

static inline UIView *SettingLinen(void) {
    UIView *linen = [MHTTheme linenBackground];
    if ([MHTCurrentStore().db[@"settings"][@"theme"] isEqual:@"dark"]) {
        UIView *shade = [[UIView alloc] initWithFrame:linen.bounds];
        shade.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        shade.backgroundColor = [UIColor colorWithWhite:0 alpha:0.36];
        [linen addSubview:shade];
    }
    return linen;
}

static inline UITableViewCell *SettingCell(NSString *title) {
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];
    cell.textLabel.text = title;
    cell.textLabel.font = [UIFont boldSystemFontOfSize:16];
    cell.textLabel.adjustsFontSizeToFitWidth = YES;
    cell.detailTextLabel.adjustsFontSizeToFitWidth = YES;
    return cell;
}

static inline UITableViewCell *SettingField(NSString *title, UITextField *field, UIView *form,
                                          id<UITextFieldDelegate> delegate) {
    UITableViewCell *cell = SettingCell(title);
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
    UIView *content = cell.contentView;
    field.translatesAutoresizingMaskIntoConstraints = NO;
    field.font = [UIFont systemFontOfSize:16];
    field.textColor = [UIColor colorWithRed:0.22 green:0.32 blue:0.47 alpha:1];
    field.contentVerticalAlignment = UIControlContentVerticalAlignmentCenter;
    field.textAlignment = NSTextAlignmentRight;
    field.accessibilityLabel = title;
    field.autocorrectionType = UITextAutocorrectionTypeNo;
    field.autocapitalizationType = UITextAutocapitalizationTypeNone;
    field.returnKeyType = UIReturnKeyDone;
    field.inputAccessoryView = MHTKeyboardToolbar(form);
    field.delegate = delegate;
    [content addSubview:field];
    NSDictionary *views = NSDictionaryOfVariableBindings(field);
    for (NSString *format in @[@"H:|-110-[field]-12-|", @"V:|[field]|"]) {
        [content addConstraints:[NSLayoutConstraint constraintsWithVisualFormat:format options:0 metrics:nil views:views]];
    }
    return cell;
}
