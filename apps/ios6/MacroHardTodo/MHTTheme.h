#import <UIKit/UIKit.h>

@interface MHTTheme : NSObject
+ (void)styleNavigation:(UINavigationController *)nav;
+ (UIView *)linenBackground;
+ (UIView *)leatherBackground;
+ (UIImage *)paperRow;
+ (UIColor *)accent:(NSString *)hex;
+ (void)styleAvatar:(UIImageView *)image;
+ (void)styleEmbossed:(UILabel *)label;
@end
