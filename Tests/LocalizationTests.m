#import "../Sources/Localization.h"
#include <assert.h>

int main(void) {
    @autoreleasepool {
        assert([UVResolveLanguage(@"de", @[@"zh-Hans-CN"]) isEqualToString:@"de"]);
        assert([UVResolveLanguage(@"", @[@"zh-TW"]) isEqualToString:@"zh-Hant"]);
        assert([UVResolveLanguage(@"", @[@"zh-CN"]) isEqualToString:@"zh-Hans"]);
        assert([UVResolveLanguage(@"", @[@"pt-PT"]) isEqualToString:@"pt-BR"]);
        assert([UVResolveLanguage(@"", @[@"en-GB"]) isEqualToString:@"en"]);
        assert([UVResolveLanguage(@"invalid", @[@"ja-JP"]) isEqualToString:@"ja"]);
        assert([UVResolveLanguage(@"", @[@"xx-YY"]) isEqualToString:@"en"]);
        assert([UVStringForLanguage(@"设置", @"de") isEqualToString:@"Einstellungen"]);
        assert([UVStringForLanguage(@"设置", @"unknown") isEqualToString:@"Settings"]);
        assert([UVStringForLanguage(@"关于 USB 音量", @"zh-Hans") containsString:@"Volo"]);
        assert([UVStringForLanguage(@"退出 USB 音量", @"zh-Hant") containsString:@"Volo"]);
        assert([UVStringForLanguage(@"Volo", @"en") isEqualToString:@"Volo"]);
        assert([UVStringForLanguage(@"输入设备", @"unknown") isEqualToString:@"Input device"]);
        assert([UVStringForLanguage(@"missing-key", @"de") isEqualToString:@"missing-key"]);
        // Keep preference changes in this test process's volatile argument domain.
        [NSUserDefaults.standardUserDefaults setVolatileDomain:@{@"USBVolume.language":@"ar"} forName:NSArgumentDomain];
        UVRefreshLanguage();
        assert(UVIsRightToLeft());
        NSString *arabicPercent = UVPercentString(0.42);
        assert(arabicPercent.length && ![arabicPercent isEqual:@"42%"]);
        assert([UVIsolateText(@"Music") isEqual:@"\u2068Music\u2069"]);
        [NSUserDefaults.standardUserDefaults setVolatileDomain:@{@"USBVolume.language":@"en"} forName:NSArgumentDomain];
        __block NSUInteger notifications = 0;
        id observer = [NSNotificationCenter.defaultCenter addObserverForName:UVLanguageDidChangeNotification object:nil queue:nil usingBlock:^(NSNotification *note) { (void)note; notifications++; }];
        UVRefreshLanguage();
        assert(!UVIsRightToLeft() && notifications == 1);
        assert([UVL(@"设置") isEqualToString:@"Settings"]);
        assert([UVPercentString(0.42) isEqual:@"42%"]);
        assert([UVPercentString(1.5) isEqual:@"100%"]);
        assert([UVPercentString(-1) isEqual:@"0%"]);
        assert([UVIsolateText(@"Music") isEqual:@"Music"]);
        [NSUserDefaults.standardUserDefaults setVolatileDomain:@{@"USBVolume.language":@"fr"} forName:NSArgumentDomain];
        UVRefreshLanguage();
        assert(![UVPercentString(0.42) isEqual:@"42%"]); // French separates the percent sign.
        assert(![UVPercentString(0.42) isEqual:arabicPercent]);
        [NSNotificationCenter.defaultCenter removeObserver:observer];
        puts("Localization: region matching, fallback, runtime refresh and RTL passed.");
    }
    return 0;
}
