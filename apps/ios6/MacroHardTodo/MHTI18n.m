#import "MHTUI.h"

NSString *MHTLanguage(void) {
    NSString *language = MHTCurrentStore().db[@"settings"][@"language"];
    if ([language isEqual:@"zh-CN"] || [language isEqual:@"en"]) return language;
    NSArray *preferred = [NSLocale preferredLanguages];
    NSString *tag = preferred.count ? [preferred[0] lowercaseString] : @"";
    return [tag isEqual:@"zh"] || [tag hasPrefix:@"zh-"] || [tag hasPrefix:@"zh_"] || [tag hasPrefix:@"zh."] ? @"zh-CN" : @"en";
}

NSString *MHTText(NSString *zh, NSString *en) {
    return [MHTLanguage() isEqual:@"zh-CN"] ? zh : en;
}
