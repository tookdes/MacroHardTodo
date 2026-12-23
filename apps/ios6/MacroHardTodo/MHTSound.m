#import "MHTUI.h"
#import "MHTLogger.h"
#import <AudioToolbox/AudioToolbox.h>

@implementation MHTSound
+ (void)playStep:(BOOL)isStep {
    MHTStore *store = MHTCurrentStore();
    if ([store.db[@"settings"][@"playCompletionSound"] isEqual:@NO]) return;
    // Two process-lifetime IDs. System Sound Services observes the silent switch.
    static SystemSoundID sounds[2];
    SystemSoundID *sound = &sounds[isStep ? 1 : 0];
    if (!*sound) {
        NSURL *url = [[NSBundle mainBundle] URLForResource:isStep ? @"step-complete" : @"complete" withExtension:@"wav"];
        if (!url || AudioServicesCreateSystemSoundID((__bridge CFURLRef)url, sound) != noErr) {
            [MHTLogger logAtRoot:store.root level:@"WARN" scope:@"ios.audio" message:@"Cannot load completion sound"];
            return;
        }
    }
    AudioServicesPlaySystemSound(*sound);
}
@end
