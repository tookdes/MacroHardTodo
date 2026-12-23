#import "MHTListMenu.h"

@interface MHTListMenu () <UIActionSheetDelegate, UIAlertViewDelegate>
@property (nonatomic, strong) UIActionSheet *sheet;
@property (nonatomic, strong) UIAlertView *alert;
@property (nonatomic, copy) void (^selection)(NSInteger);
@property (nonatomic, copy) void (^reply)(BOOL, NSString *);
@end

@implementation MHTListMenu
- (BOOL)visible { return self.sheet || self.alert; }

- (void)dealloc {
    _sheet.delegate = nil;
    _alert.delegate = nil;
    [_sheet dismissWithClickedButtonIndex:_sheet.cancelButtonIndex animated:NO];
    [_alert dismissWithClickedButtonIndex:_alert.cancelButtonIndex animated:NO];
}

- (void)choose:(NSString *)title options:(NSArray *)options destructive:(NSInteger)index
          from:(UIView *)anchor selected:(void (^)(NSInteger))selected {
    if (self.visible || !anchor.window) return;
    self.selection = selected;
    self.sheet = [[UIActionSheet alloc] initWithTitle:title delegate:self cancelButtonTitle:nil
                               destructiveButtonTitle:nil otherButtonTitles:nil];
    for (NSString *item in options) [self.sheet addButtonWithTitle:item];
    if (index >= 0) self.sheet.destructiveButtonIndex = index;
    self.sheet.cancelButtonIndex = [self.sheet addButtonWithTitle:MHTText(@"取消", @"Cancel")];
    if (UI_USER_INTERFACE_IDIOM() == UIUserInterfaceIdiomPad)
        [self.sheet showFromRect:anchor.bounds inView:anchor animated:YES];
    else [self.sheet showInView:anchor.window];
}

- (void)actionSheet:(UIActionSheet *)sheet didDismissWithButtonIndex:(NSInteger)index {
    void (^selection)(NSInteger) = self.selection;
    self.sheet = nil;
    self.selection = nil;
    if (index >= 0 && index < sheet.cancelButtonIndex) selection(index);
}

- (void)ask:(NSString *)title message:(NSString *)message initial:(NSString *)initial
     accept:(NSString *)accept reply:(void (^)(BOOL, NSString *))reply {
    if (self.visible) return;
    self.reply = reply;
    self.alert = [[UIAlertView alloc] initWithTitle:title message:message delegate:self
        cancelButtonTitle:MHTText(@"取消", @"Cancel") otherButtonTitles:accept, nil];
    if (initial) {
        self.alert.alertViewStyle = UIAlertViewStylePlainTextInput;
        [self.alert textFieldAtIndex:0].text = initial;
    }
    [self.alert show];
}

- (void)alertView:(UIAlertView *)alert didDismissWithButtonIndex:(NSInteger)index {
    void (^reply)(BOOL, NSString *) = self.reply;
    self.reply = nil;
    self.alert = nil;
    NSString *text = alert.alertViewStyle == UIAlertViewStylePlainTextInput ? [alert textFieldAtIndex:0].text : nil;
    reply(index == alert.firstOtherButtonIndex, [text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]]);
}
@end
