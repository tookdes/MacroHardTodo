#import <UIKit/UIKit.h>

@interface MHTDatePickerSheet : UIControl
// Clear returns nil. Tapping the backdrop dismisses without changing the value.
- (void)showInView:(UIView *)view date:(NSDate *)date mode:(UIDatePickerMode)mode
        completion:(void (^)(NSDate *date))completion;
- (void)dismiss;
@end
