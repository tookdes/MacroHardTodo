#import "MHTTheme.h"
#import <QuartzCore/QuartzCore.h>

@implementation MHTTheme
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
+ (UIView *)linenBackground { return [self background:@"MHTLinenTile"]; }
+ (UIView *)leatherBackground { return [self background:@"MHTLeatherTile"]; }

+ (UIImage *)paperRow {
    // Only the blank paper to the right of both rules (x=44,46) can stretch.
    return [[UIImage imageNamed:@"MHTPaperRow"] resizableImageWithCapInsets:UIEdgeInsetsMake(0, 48, 1, 1)
                                                              resizingMode:UIImageResizingModeStretch];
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
@end
