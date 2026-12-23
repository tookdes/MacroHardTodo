#import <UIKit/UIKit.h>

@interface MHTTheme : NSObject
+ (BOOL)isDark;
+ (void)styleNavigation:(UINavigationController *)nav;
+ (UIView *)linenBackground;
+ (UIView *)leatherBackground;
+ (UIImage *)paperRow;
+ (UIColor *)paperTextColor;
+ (UIColor *)paperMutedColor;
+ (UIColor *)paperDetailColor:(BOOL)late;
+ (UIColor *)paperSectionColor:(BOOL)overdue;
+ (UIColor *)groupedAccentColor;
+ (UIColor *)groupedDestructiveColor;
+ (UIColor *)groupedDisabledColor;
+ (void)styleSearchBar:(UISearchBar *)search placeholder:(NSString *)placeholder;
+ (void)styleTextField:(UITextField *)field placeholder:(NSString *)placeholder blue:(BOOL)blue;
+ (void)styleTextView:(UITextView *)view;
+ (void)styleGroupedTable:(UITableView *)table;
+ (void)styleGroupedCell:(UITableViewCell *)cell;
+ (void)styleGroupedAccessory:(UITableViewCell *)cell;
+ (UIColor *)accent:(NSString *)hex;
+ (void)styleAvatar:(UIImageView *)image;
+ (void)styleEmbossed:(UILabel *)label;
+ (CGFloat)groupedHeaderHeight:(NSString *)title inTable:(UITableView *)table;
+ (UIView *)groupedHeaderView:(NSString *)title inTable:(UITableView *)table;
+ (CGFloat)groupedFooterHeight:(NSString *)title inTable:(UITableView *)table;
+ (UIView *)groupedFooterView:(NSString *)title inTable:(UITableView *)table;
@end
