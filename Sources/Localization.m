#import "Localization.h"
#include <math.h>

NSString *const UVLanguageDidChangeNotification = @"UVLanguageDidChange";
static NSString *const UVLanguagePreference = @"USBVolume.language";
static NSString *UVResolvedLanguage;
static NSString *UVSelectedLanguage;

NSArray<NSDictionary<NSString *, NSString *> *> *UVAvailableLanguages(void) {
    static NSArray *languages;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        languages = @[
            @{@"code":@"en", @"nativeName":@"English"},
            @{@"code":@"zh-Hans", @"nativeName":@"简体中文"},
            @{@"code":@"zh-Hant", @"nativeName":@"繁體中文"},
            @{@"code":@"ja", @"nativeName":@"日本語"},
            @{@"code":@"ko", @"nativeName":@"한국어"},
            @{@"code":@"fr", @"nativeName":@"Français"},
            @{@"code":@"de", @"nativeName":@"Deutsch"},
            @{@"code":@"es", @"nativeName":@"Español"},
            @{@"code":@"it", @"nativeName":@"Italiano"},
            @{@"code":@"pt-BR", @"nativeName":@"Português (Brasil)"},
            @{@"code":@"ru", @"nativeName":@"Русский"},
            @{@"code":@"ar", @"nativeName":@"العربية"},
            @{@"code":@"hi", @"nativeName":@"हिन्दी"},
            @{@"code":@"id", @"nativeName":@"Bahasa Indonesia"}
        ];
    });
    return languages;
}

static NSArray<NSString *> *UVLanguageCodes(void) {
    static NSArray *codes;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ codes = [UVAvailableLanguages() valueForKey:@"code"]; });
    return codes;
}

NSString *UVLanguageOverride(void) {
    NSString *value = [NSUserDefaults.standardUserDefaults stringForKey:UVLanguagePreference];
    return value && [UVLanguageCodes() containsObject:value] ? value : @"";
}

NSString *UVResolveLanguage(NSString *override, NSArray<NSString *> *preferredLanguages) {
    NSArray *codes = UVLanguageCodes();
    if ([codes containsObject:override]) return override;
    NSString *match = [NSBundle preferredLocalizationsFromArray:codes forPreferences:preferredLanguages].firstObject;
    return match && [codes containsObject:match] ? match : @"en";
}

NSString *UVCurrentLanguage(void) {
    if (!UVResolvedLanguage) {
        UVSelectedLanguage = UVLanguageOverride();
        UVResolvedLanguage = UVResolveLanguage(UVSelectedLanguage, NSLocale.preferredLanguages);
    }
    return UVResolvedLanguage;
}

NSString *UVStringForLanguage(NSString *key, NSString *language) {
    // Main-bundle lookup remains explicit so a language change applies without
    // touching AppleLanguages, restarting the app, or interrupting its audio.
    // Resolve bundle paths only once, even during continuous slider updates.
    static NSDictionary<NSString *, NSBundle *> *bundles;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSMutableDictionary *found = [NSMutableDictionary dictionary];
        for (NSString *code in UVLanguageCodes()) {
            NSString *path = [NSBundle.mainBundle pathForResource:code ofType:@"lproj"];
            if (path) found[code] = [NSBundle bundleWithPath:path];
        }
        bundles = [found copy];
    });
    NSString *value = [bundles[language] localizedStringForKey:key value:@"__UV_MISSING__" table:@"Localizable"];
    if (!value || [value isEqualToString:@"__UV_MISSING__"])
        return [bundles[@"en"] localizedStringForKey:key value:key table:@"Localizable"] ?: key;
    return value;
}

NSString *UVL(NSString *key) { return UVStringForLanguage(key, UVCurrentLanguage()); }
BOOL UVIsRightToLeft(void) { return [UVCurrentLanguage() isEqualToString:@"ar"]; }

NSString *UVPercentString(double fraction) {
    NSString *language = UVCurrentLanguage();
    NSString *cacheKey = [@"USBVolume.percentFormatter." stringByAppendingString:language];
    NSMutableDictionary *cache = NSThread.currentThread.threadDictionary;
    NSNumberFormatter *formatter = cache[cacheKey];
    if (!formatter) {
        formatter = [[NSNumberFormatter alloc] init];
        formatter.locale = [[NSLocale alloc] initWithLocaleIdentifier:language];
        formatter.numberStyle = NSNumberFormatterPercentStyle;
        formatter.minimumFractionDigits = 0;
        formatter.maximumFractionDigits = 0;
        cache[cacheKey] = formatter;
    }
    double value = isfinite(fraction) ? fmax(0, fmin(1, fraction)) : 0;
    return [formatter stringFromNumber:@(value)] ?: @"0%";
}

NSString *UVIsolateText(NSString *text) {
    return UVIsRightToLeft() ? [NSString stringWithFormat:@"\u2068%@\u2069", text] : text;
}

void UVRefreshLanguage(void) {
    NSString *old = UVCurrentLanguage();
    NSString *selected = UVLanguageOverride();
    NSString *current = UVResolveLanguage(selected, NSLocale.preferredLanguages);
    // System Default and a matching explicit language have different checkmarks.
    if ([old isEqualToString:current] && [UVSelectedLanguage isEqualToString:selected]) return;
    UVSelectedLanguage = selected;
    UVResolvedLanguage = current;
    [NSNotificationCenter.defaultCenter postNotificationName:UVLanguageDidChangeNotification object:nil];
}

void UVSetLanguageOverride(NSString *language) {
    NSCAssert(NSThread.isMainThread, @"Language changes must be made on the main thread.");
    (void)UVCurrentLanguage();
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    if ([UVLanguageCodes() containsObject:language]) [defaults setObject:language forKey:UVLanguagePreference];
    else [defaults removeObjectForKey:UVLanguagePreference];
    UVRefreshLanguage();
}
