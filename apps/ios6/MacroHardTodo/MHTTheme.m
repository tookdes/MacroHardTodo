#import "MHTTheme.h"
#import "MHTUI.h"
#import <QuartzCore/QuartzCore.h>

@implementation MHTTheme
+ (BOOL)isDark {
    return [MHTCurrentStore().db[@"settings"][@"theme"] isEqual:@"dark"];
}
+ (void)styleNavigation:(UINavigationController *)nav {
    UIImage *bar = [UIImage imageNamed:@"MHTLeatherBar"];
    nav.navigationBar.barStyle = UIBarStyleBlackOpaque;
    nav.toolbar.barStyle = UIBarStyleBlackOpaque;
    nav.navigationBar.titleTextAttributes = @{
        UITextAttributeTextColor:[UIColor colorWithWhite:0.97 alpha:1],
        UITextAttributeTextShadowColor:[UIColor blackColor],
        UITextAttributeTextShadowOffset:[NSValue valueWithUIOffset:UIOffsetMake(0, -1)]
    };
    for (NSNumber *metric in @[@(UIBarMetricsDefault), @(UIBarMetricsLandscapePhone)]) {
        // Crop the middle for the short bar, never scale the stitching.
        CGFloat height = metric.integerValue == UIBarMetricsDefault ? 44 : 32;
        UIGraphicsBeginImageContextWithOptions(CGSizeMake(bar.size.width, height), YES, 0);
        [bar drawAtPoint:CGPointMake(0, height - bar.size.height)];
        UIRectClip(CGRectMake(0, 0, bar.size.width, 2));
        [bar drawAtPoint:CGPointZero];
        UIImage *slice = UIGraphicsGetImageFromCurrentImageContext();
        UIGraphicsEndImageContext();
        UIImage *tile = [slice resizableImageWithCapInsets:UIEdgeInsetsMake(2, 0, 6, 0) resizingMode:UIImageResizingModeTile];
        [nav.navigationBar setBackgroundImage:tile forBarMetrics:metric.integerValue];
        [nav.toolbar setBackgroundImage:tile forToolbarPosition:UIToolbarPositionAny barMetrics:metric.integerValue];
    }
}

+ (UIView *)background:(NSString *)name {
    UIView *view = [[UIView alloc] initWithFrame:CGRectZero];
    view.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    view.backgroundColor = [UIColor colorWithPatternImage:[UIImage imageNamed:name]];
    return view;
}
+ (UIView *)linenBackground {
    if (![self isDark]) return [self background:@"MHTLinenTile"];
    UIImage *tile = [UIImage imageNamed:@"MHTLinenTile"];
    if (!tile) return [self background:@"MHTLinenTile"];
    UIGraphicsBeginImageContextWithOptions(tile.size, YES, tile.scale);
    [tile drawAtPoint:CGPointZero];
    [[UIColor colorWithWhite:0 alpha:0.44] setFill];
    UIRectFillUsingBlendMode(CGRectMake(0, 0, tile.size.width, tile.size.height), kCGBlendModeNormal);
    UIImage *darkTile = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    UIView *view = [[UIView alloc] initWithFrame:CGRectZero];
    view.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    view.backgroundColor = [UIColor colorWithPatternImage:darkTile];
    return view;
}
+ (UIView *)leatherBackground { return [self background:@"MHTLeatherTile"]; }

+ (UIImage *)paperRow {
    if (![self isDark]) {
        // Only the blank paper to the right of both rules (x=44,46) can stretch.
        return [[UIImage imageNamed:@"MHTPaperRow"] resizableImageWithCapInsets:UIEdgeInsetsMake(0, 48, 1, 1)
                                                                  resizingMode:UIImageResizingModeStretch];
    }
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(64, 48), YES, 0);
    [[UIColor colorWithRed:0.11 green:0.125 blue:0.15 alpha:1] setFill];
    UIRectFill(CGRectMake(0, 0, 64, 48));
    [[UIColor colorWithRed:0.18 green:0.205 blue:0.245 alpha:1] setFill];
    UIRectFill(CGRectMake(0, 47, 64, 1));
    [[UIColor colorWithRed:0.43 green:0.20 blue:0.23 alpha:1] setFill];
    UIRectFill(CGRectMake(44, 0, 1, 48));
    UIRectFill(CGRectMake(46, 0, 1, 48));
    UIImage *tile = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return [tile resizableImageWithCapInsets:UIEdgeInsetsMake(0, 48, 1, 1)
                               resizingMode:UIImageResizingModeStretch];
}

+ (UIColor *)paperTextColor {
    return [self isDark] ? [UIColor colorWithWhite:0.92 alpha:1] : [UIColor colorWithWhite:0.18 alpha:1];
}
+ (UIColor *)paperMutedColor {
    return [self isDark] ? [UIColor colorWithWhite:0.50 alpha:1] : [UIColor grayColor];
}
+ (UIColor *)paperDetailColor:(BOOL)late {
    if ([self isDark]) return [self accent:late ? @"#E56B60" : @"#8D98A8"];
    return [self accent:late ? @"#AF352C" : @"#606E7F"];
}
+ (UIColor *)paperSectionColor:(BOOL)overdue {
    if ([self isDark]) return [self accent:overdue ? @"#E56B60" : @"#8DA8C8"];
    return [self accent:overdue ? @"#B34130" : @"#53667E"];
}
+ (UIColor *)groupedAccentColor {
    return [self isDark] ? [UIColor colorWithRed:0.44 green:0.66 blue:1.0 alpha:1]
                         : [UIColor colorWithRed:0.19 green:0.31 blue:0.52 alpha:1];
}
+ (UIColor *)groupedDestructiveColor {
    return [self isDark] ? [UIColor colorWithRed:1.0 green:0.42 blue:0.42 alpha:1]
                         : [UIColor colorWithRed:0.72 green:0.1 blue:0.12 alpha:1];
}
+ (UIColor *)groupedDisabledColor {
    return [self isDark] ? [UIColor colorWithWhite:0.48 alpha:1] : [UIColor grayColor];
}

static UITextField *FindTextField(UIView *root) {
    for (UIView *sub in root.subviews) {
        if ([sub isKindOfClass:[UITextField class]]) return (UITextField *)sub;
        UITextField *nested = FindTextField(sub);
        if (nested) return nested;
    }
    return nil;
}

+ (void)styleSearchBar:(UISearchBar *)search placeholder:(NSString *)placeholder {
    BOOL dark = [self isDark];
    UITextField *field = FindTextField(search);
    if (dark) {
        UIGraphicsBeginImageContextWithOptions(CGSizeMake(30, 30), NO, 0);
        UIBezierPath *pill = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(0.5, 0.5, 29, 29) cornerRadius:14];
        [[UIColor colorWithRed:0.13 green:0.14 blue:0.17 alpha:1] setFill];
        [pill fill];
        [[UIColor colorWithWhite:1 alpha:0.16] setStroke];
        pill.lineWidth = 1;
        [pill stroke];
        UIImage *bg = [UIGraphicsGetImageFromCurrentImageContext() resizableImageWithCapInsets:UIEdgeInsetsMake(0, 15, 0, 15)];
        UIGraphicsEndImageContext();
        [search setSearchFieldBackgroundImage:bg forState:UIControlStateNormal];
    } else {
        [search setSearchFieldBackgroundImage:nil forState:UIControlStateNormal];
    }
    if (placeholder) {
        if (dark && field) {
            field.attributedPlaceholder = [[NSAttributedString alloc] initWithString:placeholder
                attributes:@{NSForegroundColorAttributeName:[UIColor colorWithWhite:0.56 alpha:1]}];
        } else {
            search.placeholder = placeholder;
        }
    }
    if (field) {
        field.textColor = dark ? [UIColor colorWithWhite:0.92 alpha:1] : [UIColor blackColor];
        field.keyboardAppearance = dark ? UIKeyboardAppearanceAlert : UIKeyboardAppearanceDefault;
    }
}

+ (void)styleTextField:(UITextField *)field placeholder:(NSString *)placeholder blue:(BOOL)blue {
    BOOL dark = [self isDark];
    if (dark) {
        field.textColor = blue ? [UIColor colorWithRed:0.54 green:0.72 blue:0.98 alpha:1]
                               : [UIColor colorWithWhite:0.92 alpha:1];
        field.keyboardAppearance = UIKeyboardAppearanceAlert;
        if (placeholder) {
            field.attributedPlaceholder = [[NSAttributedString alloc] initWithString:placeholder
                attributes:@{NSForegroundColorAttributeName:[UIColor colorWithWhite:0.50 alpha:1]}];
        }
    } else {
        field.textColor = blue ? [UIColor colorWithRed:0.22 green:0.32 blue:0.47 alpha:1] : [UIColor blackColor];
        field.keyboardAppearance = UIKeyboardAppearanceDefault;
        if (placeholder) field.placeholder = placeholder;
    }
}

+ (void)styleTextView:(UITextView *)view {
    BOOL dark = [self isDark];
    view.textColor = dark ? [UIColor colorWithWhite:0.92 alpha:1] : [UIColor blackColor];
    view.keyboardAppearance = dark ? UIKeyboardAppearanceAlert : UIKeyboardAppearanceDefault;
}

+ (void)styleGroupedTable:(UITableView *)table {
    BOOL dark = [self isDark];
    table.backgroundView = [self linenBackground];
    table.separatorStyle = dark ? UITableViewCellSeparatorStyleSingleLine : UITableViewCellSeparatorStyleSingleLineEtched;
    table.separatorColor = dark ? [UIColor colorWithWhite:1 alpha:0.12] : nil;
}

+ (void)styleGroupedCell:(UITableViewCell *)cell {
    BOOL dark = [self isDark];
    cell.backgroundColor = dark ? [UIColor colorWithRed:0.15 green:0.17 blue:0.20 alpha:1] : [UIColor whiteColor];
    cell.textLabel.backgroundColor = [UIColor clearColor];
    cell.detailTextLabel.backgroundColor = [UIColor clearColor];
    cell.textLabel.textColor = dark ? [UIColor colorWithWhite:0.92 alpha:1] : [UIColor blackColor];
    cell.detailTextLabel.textColor = dark ? [UIColor colorWithRed:0.60 green:0.71 blue:0.86 alpha:1]
                                          : [UIColor colorWithRed:0.22 green:0.33 blue:0.53 alpha:1];
}

+ (void)styleGroupedAccessory:(UITableViewCell *)cell {
    if (![self isDark]) {
        if (cell.accessoryView.tag == 19032) cell.accessoryView = nil;
        return;
    }
    if (cell.accessoryView) return;
    if (cell.accessoryType == UITableViewCellAccessoryDisclosureIndicator) {
        UILabel *chevron = [[UILabel alloc] initWithFrame:CGRectMake(0, 0, 14, 20)];
        chevron.tag = 19032;
        chevron.backgroundColor = [UIColor clearColor];
        chevron.font = [UIFont boldSystemFontOfSize:20];
        chevron.textAlignment = NSTextAlignmentRight;
        chevron.textColor = [UIColor colorWithWhite:0.62 alpha:1];
        chevron.text = @"›";
        cell.accessoryView = chevron;
    } else if (cell.accessoryType == UITableViewCellAccessoryCheckmark) {
        UILabel *check = [[UILabel alloc] initWithFrame:CGRectMake(0, 0, 18, 20)];
        check.tag = 19032;
        check.backgroundColor = [UIColor clearColor];
        check.font = [UIFont boldSystemFontOfSize:17];
        check.textAlignment = NSTextAlignmentRight;
        check.textColor = [self groupedAccentColor];
        check.text = @"✓";
        cell.accessoryView = check;
    }
}

+ (UIColor *)accent:(NSString *)hex {
    unsigned rgb = 0x387ac0;
    if ([hex isKindOfClass:[NSString class]]) {
        if ([hex hasPrefix:@"#"]) hex = [hex substringFromIndex:1];
        unsigned value;
        if (hex.length == 6 && [[NSScanner scannerWithString:hex] scanHexInt:&value] &&
            [hex rangeOfCharacterFromSet:[[NSCharacterSet characterSetWithCharactersInString:@"0123456789abcdefABCDEF"] invertedSet]].location == NSNotFound) rgb = value;
    }
    return [UIColor colorWithRed:(rgb >> 16) / 255.0 green:((rgb >> 8) & 255) / 255.0 blue:(rgb & 255) / 255.0 alpha:1];
}

+ (void)styleAvatar:(UIImageView *)image {
    image.contentMode = UIViewContentModeScaleAspectFill;
    image.clipsToBounds = YES;
    image.layer.cornerRadius = 9;
    image.layer.borderWidth = 1;
    image.layer.borderColor = [UIColor colorWithWhite:0 alpha:0.55].CGColor;
    const NSInteger glossTag = 19031;
    if ([image viewWithTag:glossTag]) return;
    UIView *gloss = [[UIView alloc] initWithFrame:image.bounds];
    gloss.tag = glossTag;
    gloss.userInteractionEnabled = NO;
    gloss.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    gloss.layer.cornerRadius = 9;
    gloss.layer.borderWidth = 2;
    gloss.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.45].CGColor;
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(1, 48), NO, 0);
    for (NSInteger y = 0; y < 22; y++) {
        [[UIColor colorWithWhite:1 alpha:0.3 - y * 0.01] setFill];
        UIRectFill(CGRectMake(0, y, 1, 1));
    }
    gloss.layer.contents = (__bridge id)UIGraphicsGetImageFromCurrentImageContext().CGImage;
    UIGraphicsEndImageContext();
    gloss.clipsToBounds = YES;
    [image addSubview:gloss];
}

+ (void)styleEmbossed:(UILabel *)label {
    label.backgroundColor = [UIColor clearColor];
    label.textColor = [UIColor colorWithRed:1 green:0.96 blue:0.87 alpha:1];
    label.shadowColor = [UIColor colorWithWhite:0 alpha:0.9];
    label.shadowOffset = CGSizeMake(0, -1);
}

static void GroupedMetrics(UITableView *table, BOOL header, CGFloat *insetOut, CGFloat *topOut,
                           CGFloat *bottomOut, UIFont **fontOut) {
    CGFloat width = table.bounds.size.width;
    if (width <= 0) width = 320;
    *insetOut = (UI_USER_INTERFACE_IDIOM() == UIUserInterfaceIdiomPad && width >= 500) ? 55 : 19;
    *topOut = header ? 12 : 6;
    *bottomOut = header ? 6 : 10;
    *fontOut = header ? [UIFont boldSystemFontOfSize:16] : [UIFont systemFontOfSize:14];
}

static CGFloat GroupedHeight(NSString *title, UITableView *table, BOOL header) {
    if (!title.length) return UITableViewAutomaticDimension;
    CGFloat inset, top, bottom;
    UIFont *font;
    GroupedMetrics(table, header, &inset, &top, &bottom, &font);
    CGFloat width = table.bounds.size.width;
    if (width <= 0) width = 320;
    CGFloat contentWidth = MAX(40, width - inset * 2);
    CGSize size = [title sizeWithFont:font constrainedToSize:CGSizeMake(contentWidth, CGFLOAT_MAX)
                        lineBreakMode:NSLineBreakByWordWrapping];
    return ceil(size.height) + top + bottom;
}

static UIView *GroupedView(NSString *title, UITableView *table, BOOL header) {
    if (!title.length) return nil;
    CGFloat inset, top, bottom;
    UIFont *font;
    GroupedMetrics(table, header, &inset, &top, &bottom, &font);
    CGFloat width = table.bounds.size.width;
    if (width <= 0) width = 320;
    CGFloat height = GroupedHeight(title, table, header);
    UIView *container = [[UIView alloc] initWithFrame:CGRectMake(0, 0, width, height)];
    container.backgroundColor = [UIColor clearColor];
    UILabel *label = [[UILabel alloc] initWithFrame:CGRectMake(inset, top, MAX(40, width - inset * 2),
                                                                MAX(0, height - top - bottom))];
    label.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    label.backgroundColor = [UIColor clearColor];
    label.font = font;
    label.textColor = [UIColor colorWithWhite:header ? 0.95 : 0.86 alpha:1];
    label.shadowColor = [UIColor colorWithWhite:0 alpha:0.85];
    label.shadowOffset = CGSizeMake(0, -1);
    label.numberOfLines = 0;
    label.lineBreakMode = NSLineBreakByWordWrapping;
    label.text = title;
    [container addSubview:label];
    return container;
}

+ (CGFloat)groupedHeaderHeight:(NSString *)title inTable:(UITableView *)table {
    return GroupedHeight(title, table, YES);
}
+ (UIView *)groupedHeaderView:(NSString *)title inTable:(UITableView *)table {
    return GroupedView(title, table, YES);
}
+ (CGFloat)groupedFooterHeight:(NSString *)title inTable:(UITableView *)table {
    return GroupedHeight(title, table, NO);
}
+ (UIView *)groupedFooterView:(NSString *)title inTable:(UITableView *)table {
    return GroupedView(title, table, NO);
}
@end
