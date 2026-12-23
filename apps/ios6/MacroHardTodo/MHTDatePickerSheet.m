#import "MHTDatePickerSheet.h"
#import "MHTI18n.h"

@interface MHTDatePickerSheet ()
@property (nonatomic, strong) UIView *panel;
@property (nonatomic, strong) UIToolbar *bar;
@property (nonatomic, strong) UISegmentedControl *shortcuts;
@property (nonatomic, strong) UIDatePicker *picker;
@property (nonatomic, copy) void (^completion)(NSDate *);
@end

@implementation MHTDatePickerSheet
- (void)showInView:(UIView *)view date:(NSDate *)date mode:(UIDatePickerMode)mode
        completion:(void (^)(NSDate *))completion {
    [view endEditing:YES];
    self.completion = completion;
    self.frame = view.bounds;
    self.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [self addTarget:self action:@selector(dismiss) forControlEvents:UIControlEventTouchUpInside];
    self.panel = [[UIView alloc] init];
    self.panel.backgroundColor = [UIColor blackColor];
    [self addSubview:self.panel];
    self.bar = [[UIToolbar alloc] init];
    self.bar.barStyle = UIBarStyleBlackOpaque;
    self.shortcuts = [[UISegmentedControl alloc] initWithItems:@[MHTText(@"今天", @"Today"),
        MHTText(@"明天", @"Tomorrow"), MHTText(@"下周", @"Next week")]];
    self.shortcuts.segmentedControlStyle = UISegmentedControlStyleBar;
    self.shortcuts.momentary = YES;
    self.shortcuts.apportionsSegmentWidthsByContent = YES;
    [self.shortcuts setTitleTextAttributes:@{UITextAttributeFont:[UIFont boldSystemFontOfSize:11]} forState:UIControlStateNormal];
    [self.shortcuts addTarget:self action:@selector(shortcut:) forControlEvents:UIControlEventValueChanged];
    UIBarButtonItem *clear = [[UIBarButtonItem alloc] initWithTitle:MHTText(@"清除", @"Clear")
        style:UIBarButtonItemStyleBordered target:self action:@selector(clearDate)];
    UIBarButtonItem *done = [[UIBarButtonItem alloc] initWithTitle:MHTText(@"完成", @"Done")
        style:UIBarButtonItemStyleDone target:self action:@selector(done)];
    self.bar.items = @[clear, [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemFlexibleSpace target:nil action:NULL],
        [[UIBarButtonItem alloc] initWithCustomView:self.shortcuts],
        [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemFlexibleSpace target:nil action:NULL], done];
    [self.panel addSubview:self.bar];
    self.picker = [[UIDatePicker alloc] init];
    self.picker.locale = [NSLocale localeWithLocaleIdentifier:MHTText(@"zh_CN", @"en_US")];
    self.picker.datePickerMode = mode;
    self.picker.date = date ?: [NSDate date];
    [self.panel addSubview:self.picker];
    [view addSubview:self];
    [self setNeedsLayout];
    [self layoutIfNeeded];
    self.panel.transform = CGAffineTransformMakeTranslation(0, self.panel.bounds.size.height);
    [UIView animateWithDuration:0.25 animations:^{
        self.backgroundColor = [UIColor colorWithWhite:0 alpha:0.35];
        self.panel.transform = CGAffineTransformIdentity;
    }];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat width = self.bounds.size.width, height = self.bounds.size.height;
    CGFloat barHeight = height < 360 ? 32 : 44;
    CGFloat wheelHeight = MIN(216, MAX(0, height - barHeight));
    self.panel.bounds = CGRectMake(0, 0, width, barHeight + wheelHeight);
    self.panel.center = CGPointMake(width / 2, height - self.panel.bounds.size.height / 2);
    self.shortcuts.frame = CGRectMake(0, 0, MIN(300, MAX(0, width - 132)), 29);
    self.bar.frame = CGRectMake(0, 0, width, barHeight);
    [self.bar setNeedsLayout];
    self.picker.frame = CGRectMake(0, barHeight, width, wheelHeight);
}

- (void)shortcut:(UISegmentedControl *)sender {
    NSCalendar *calendar = [[NSCalendar alloc] initWithCalendarIdentifier:NSGregorianCalendar];
    NSDateComponents *delta = [[NSDateComponents alloc] init];
    delta.day = sender.selectedSegmentIndex == 2 ? 7 : sender.selectedSegmentIndex;
    NSDate *day = [calendar dateByAddingComponents:delta toDate:[NSDate date] options:0];
    NSDateComponents *parts = [calendar components:NSYearCalendarUnit | NSMonthCalendarUnit | NSDayCalendarUnit fromDate:day];
    NSDateComponents *time = [calendar components:NSHourCalendarUnit | NSMinuteCalendarUnit fromDate:self.picker.date];
    parts.hour = time.hour;
    parts.minute = time.minute;
    [self.picker setDate:[calendar dateFromComponents:parts] ?: day animated:YES];
}

- (void)done { [self finish:self.picker.date]; }
- (void)clearDate { [self finish:nil]; }
- (void)dismiss { self.completion = nil; [self finish:nil]; }
- (void)finish:(NSDate *)date {
    self.userInteractionEnabled = NO;
    void (^handler)(NSDate *) = self.completion;
    self.completion = nil;
    [UIView animateWithDuration:0.2 animations:^{
        self.backgroundColor = [UIColor clearColor];
        self.panel.transform = CGAffineTransformMakeTranslation(0, self.panel.bounds.size.height);
    } completion:^(BOOL finished) { [self removeFromSuperview]; }];
    if (handler) handler(date);
}
@end
