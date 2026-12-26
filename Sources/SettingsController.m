#import "SettingsController.h"
#import "Localization.h"
#import "PickerButton.h"
#import "Glass.h"
#import "MixerControls.h"
#import <ServiceManagement/ServiceManagement.h>
#include <math.h>

static NSString *const UVSettingsFeedbackKey = @"USBVolume.feedback";
static NSString *const UVSettingsAutomaticDetectionKey = @"USBVolume.autoDetectUSB";

// Keep AppKit's native title bar, traffic lights and drag handling. The
// material behind them must extend to all four edges, including the title.
@interface UVSettingsWindow : NSWindow
@end
@implementation UVSettingsWindow
- (BOOL)performKeyEquivalent:(NSEvent *)event {
    if ((event.modifierFlags & NSEventModifierFlagDeviceIndependentFlagsMask) == NSEventModifierFlagCommand &&
        [event.charactersIgnoringModifiers isEqual:@"w"]) {
        [self performClose:nil];
        return YES;
    }
    return [super performKeyEquivalent:event];
}
- (void)cancelOperation:(id)sender { [self performClose:sender]; }
@end

@interface UVSettingsSurface : UVFrostView
@property(nonatomic) NSRect groupFrame;
@property(nonatomic) NSArray<NSNumber *> *dividers;
@end
@implementation UVSettingsSurface
- (BOOL)isFlipped { return YES; }
- (void)drawRect:(NSRect)dirtyRect {
    [super drawRect:dirtyRect];
    if (NSIsEmptyRect(self.groupFrame)) return;
    UVDrawGlassCapsule(self.groupFrame, 15, NO);
    [NSColor.separatorColor setFill];
    for (NSNumber *y in self.dividers) {
        NSRectFill(UVLocalizedRect(NSMakeRect(48, y.doubleValue, NSWidth(self.bounds) - 72, 0.5), NSWidth(self.bounds)));
    }
}
@end

static NSTextField *UVSettingsLabel(CGFloat size) {
    NSTextField *label = [NSTextField wrappingLabelWithString:@""];
    label.font = [NSFont systemFontOfSize:size];
    label.textColor = size < 12 ? UVGlassSecondaryColor() : NSColor.labelColor;
    return label;
}

@interface UVSettingsController () <NSWindowDelegate>
@property(nonatomic) SMAppService *loginService;
@property(nonatomic) NSTextField *languageLabel;
@property(nonatomic) UVPickerButton *languagePicker;
@property(nonatomic) NSArray<NSMenuItem *> *languageChoices;
@property(nonatomic) UVSettingsSurface *surface;
@property(nonatomic) NSArray<NSImageView *> *symbols;
@property(nonatomic) NSTextField *feedbackLabel;
@property(nonatomic) NSTextField *detectionLabel;
@property(nonatomic) NSTextField *versionLabel;
@property(nonatomic) BOOL showsLoginDetail;
@property(nonatomic) NSTextField *loginLabel;
@property(nonatomic) NSTextField *keyboardLabel;
@property(nonatomic) NSButton *aboutButton;
@property(nonatomic) NSSwitch *loginSwitch;
@property(nonatomic) NSTextField *loginStatusLabel;
@property(nonatomic) NSButton *loginSettingsButton;
@property(nonatomic) NSSwitch *feedbackSwitch;
@property(nonatomic) NSSwitch *detectionSwitch;
@property(nonatomic) NSTextField *keyboardStatusLabel;
@property(nonatomic) NSButton *keyboardPermissionButton;
@property(nonatomic) BOOL updatingLogin;
@property(nonatomic) BOOL keyboardActive;
@property(nonatomic) BOOL keyboardNeedsPermission;
@property(nonatomic) BOOL keyboardRouteOwned;
@property(nonatomic) BOOL keyboardConfirmed;
@property(nonatomic) BOOL systemVolume;
@property(nonatomic) NSError *loginError;
@property(nonatomic) BOOL requestedLogin;
@property(nonatomic) BOOL loginNotInstalled;
@property(nonatomic) SMAppServiceStatus lastLoginStatus;
@property(nonatomic) BOOL hasLoginStatus;
@end

@implementation UVSettingsController

- (SMAppService *)mainLoginService { return SMAppService.mainAppService; }

- (instancetype)init {
    NSWindow *window = [[UVSettingsWindow alloc] initWithContentRect:NSMakeRect(0, 0, 360, 280)
                                                styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskFullSizeContentView
                                                  backing:NSBackingStoreBuffered defer:NO];
    if ((self = [super initWithWindow:window])) {
        window.title = UVL(@"设置");
        window.releasedWhenClosed = NO;
        window.opaque = NO;
        window.backgroundColor = NSColor.clearColor;
        window.titlebarAppearsTransparent = YES;
        window.titlebarSeparatorStyle = NSTitlebarSeparatorStyleNone;
        _surface = [[UVSettingsSurface alloc] initWithFrame:window.contentView.bounds radius:16];
        window.contentView = [_surface wrappedInGlass];
        window.delegate = self;
        [window center];
        _loginService = [self mainLoginService];
        [self buildControls];
        [self applyLocalization];
        NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
        [center addObserver:self selector:@selector(applicationBecameActive:) name:NSApplicationDidBecomeActiveNotification object:NSApp];
        [center addObserver:self selector:@selector(defaultsChanged:) name:NSUserDefaultsDidChangeNotification object:NSUserDefaults.standardUserDefaults];
        [center addObserver:self selector:@selector(languageDidChange:) name:UVLanguageDidChangeNotification object:nil];
    }
    return self;
}

- (NSSwitch *)makeSwitch:(NSString *)identifier action:(SEL)action label:(NSTextField *)label {
    NSSwitch *toggle = [[NSSwitch alloc] initWithFrame:NSZeroRect];
    toggle.controlSize = NSControlSizeSmall;
    toggle.target = self;
    toggle.action = action;
    toggle.accessibilityIdentifier = identifier;
    [label addGestureRecognizer:[[NSClickGestureRecognizer alloc] initWithTarget:self action:@selector(switchLabelClicked:)]];
    return toggle;
}

- (void)switchLabelClicked:(NSClickGestureRecognizer *)sender {
    NSSwitch *toggle = sender.view == self.loginLabel ? self.loginSwitch :
        sender.view == self.feedbackLabel ? self.feedbackSwitch : self.detectionSwitch;
    if (toggle.enabled && !toggle.hidden) [toggle performClick:nil];
}

- (NSButton *)makeButton:(NSString *)identifier action:(SEL)action {
    NSButton *button = [NSButton buttonWithTitle:@"" target:self action:action];
    button.controlSize = NSControlSizeSmall;
    button.accessibilityIdentifier = identifier;
    return button;
}

- (void)buildControls {
    self.languageLabel = UVSettingsLabel(13);
    self.languagePicker = [UVPickerButton buttonWithTitle:@"" target:self action:@selector(showLanguages:)];
    self.languagePicker.controlSize = NSControlSizeSmall;
    self.languagePicker.font = [NSFont systemFontOfSize:12];
    self.languagePicker.bordered = NO;
    self.languagePicker.accessibilityIdentifier = @"languagePicker";
    self.loginLabel = UVSettingsLabel(13);
    self.loginSwitch = [self makeSwitch:@"launchAtLoginSwitch" action:@selector(loginChanged:) label:self.loginLabel];
    self.loginStatusLabel = UVSettingsLabel(11);
    self.loginSettingsButton = [self makeButton:@"loginSettingsButton" action:@selector(openLoginSettings:)];
    self.feedbackLabel = UVSettingsLabel(13);
    self.feedbackSwitch = [self makeSwitch:@"feedbackCheckbox" action:@selector(feedbackChanged:) label:self.feedbackLabel];
    self.detectionLabel = UVSettingsLabel(13);
    self.detectionSwitch = [self makeSwitch:@"automaticDetectionCheckbox" action:@selector(automaticDetectionChanged:) label:self.detectionLabel];
    self.keyboardLabel = UVSettingsLabel(13);
    self.keyboardStatusLabel = UVSettingsLabel(11);
    self.keyboardPermissionButton = [self makeButton:@"keyboardPermissionButton" action:@selector(requestKeyboardPermission:)];
    self.aboutButton = [self makeButton:@"aboutButton" action:@selector(aboutClicked:)];
    self.versionLabel = UVSettingsLabel(11);
    NSString *version = [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"];
    self.versionLabel.stringValue = version.length ? [NSString stringWithFormat:@"Volo  %@", version] : @"Volo";
    for (NSView *view in @[self.languageLabel, self.languagePicker, self.loginLabel, self.loginSwitch,
                          self.loginStatusLabel, self.loginSettingsButton, self.feedbackLabel, self.feedbackSwitch,
                          self.detectionLabel, self.detectionSwitch, self.keyboardLabel, self.keyboardStatusLabel,
                          self.keyboardPermissionButton, self.versionLabel, self.aboutButton]) {
        [self.surface addSubview:view];
    }
    NSMutableArray *symbols = [NSMutableArray array];
    for (NSString *name in @[@"globe", @"power", @"speaker.wave.2", @"hifispeaker", @"keyboard"]) {
        NSImageView *symbol = [NSImageView imageViewWithImage:[NSImage imageWithSystemSymbolName:name accessibilityDescription:nil]];
        symbol.symbolConfiguration = [NSImageSymbolConfiguration configurationWithPointSize:13 weight:NSFontWeightMedium];
        symbol.contentTintColor = UVGlassSecondaryColor();
        symbol.accessibilityElement = NO;
        [self.surface addSubview:symbol];
        [symbols addObject:symbol];
    }
    self.symbols = symbols;
}

- (void)applyLocalization {
    self.window.title = UVL(@"设置");
    self.languageLabel.stringValue = UVL(@"语言");
    self.languagePicker.accessibilityLabel = UVL(@"语言");
    self.loginLabel.stringValue = UVL(@"登录时自动启动");
    self.loginSwitch.accessibilityLabel = self.loginLabel.stringValue;
    self.loginSettingsButton.title = UVL(@"系统设置…");
    self.feedbackLabel.stringValue = UVL(@"调节时播放提示音");
    self.feedbackSwitch.accessibilityLabel = self.feedbackLabel.stringValue;
    self.detectionLabel.stringValue = UVL(@"自动检测 USB 音箱");
    self.detectionSwitch.accessibilityLabel = self.detectionLabel.stringValue;
    self.detectionSwitch.toolTip = UVL(@"断开后停止控制，连接时询问是否启用。");
    self.detectionSwitch.accessibilityHelp = self.detectionSwitch.toolTip;
    self.detectionLabel.toolTip = self.detectionSwitch.toolTip;
    self.keyboardLabel.stringValue = UVL(@"键盘音量键");
    self.aboutButton.title = UVL(@"关于…");
    [self.languagePicker dismissChoices];
    NSMutableArray *choices = [NSMutableArray array];
    NSString *override = UVLanguageOverride() ?: @"";
    NSMenuItem *selected = nil;
    NSArray *languages = [@[@{@"code":@"", @"nativeName":UVL(@"跟随系统")}] arrayByAddingObjectsFromArray:UVAvailableLanguages()];
    for (NSDictionary *language in languages) {
        NSString *code = language[@"code"];
        NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:language[@"nativeName"] ?: code
            action:@selector(languageChanged:) keyEquivalent:@""];
        item.target = self;
        item.representedObject = code;
        [choices addObject:item];
        if ([code isEqualToString:override]) selected = item;
    }
    self.languageChoices = choices;
    selected = selected ?: choices.firstObject;
    selected.state = NSControlStateValueOn;
    self.languagePicker.title = selected.title;
    self.languagePicker.accessibilityValue = selected.title;
    NSUserInterfaceLayoutDirection direction = UVIsRightToLeft() ? NSUserInterfaceLayoutDirectionRightToLeft : NSUserInterfaceLayoutDirectionLeftToRight;
    NSView *content = self.surface;
    content.userInterfaceLayoutDirection = direction;
    for (NSView *view in content.subviews) {
        view.userInterfaceLayoutDirection = direction;
        if ([view isKindOfClass:NSControl.class]) {
            NSControl *control = (NSControl *)view;
            control.cell.baseWritingDirection = UVIsRightToLeft() ? NSWritingDirectionRightToLeft : NSWritingDirectionLeftToRight;
            if ([control isKindOfClass:NSTextField.class])
                control.alignment = UVIsRightToLeft() ? NSTextAlignmentRight : NSTextAlignmentLeft;
        }
    }
    self.versionLabel.cell.baseWritingDirection = NSWritingDirectionLeftToRight;
    [self refreshPreferences];
    [self refreshKeyboardStatus];
    [self resizeForLocalizedContent];
}

static CGFloat LabelHeight(NSTextField *label, CGFloat width) {
    NSRect text = [label.stringValue boundingRectWithSize:NSMakeSize(width - 4, CGFLOAT_MAX)
        options:NSStringDrawingUsesLineFragmentOrigin | NSStringDrawingUsesFontLeading
        attributes:@{NSFontAttributeName:label.font}];
    return MAX(ceil(NSHeight(text)), ceil(label.font.ascender - label.font.descender)) + 2;
}

- (void)resizeForLocalizedContent {
    // Measure the actual title bar instead of assuming a particular macOS
    // version or traffic-light size. All rows use the same two column edges.
    CGFloat titleHeight = ceil(NSHeight(self.window.frame) - NSHeight(self.window.contentLayoutRect));
    CGFloat top = titleHeight + 6;
    CGFloat width = 360;
    CGFloat popupWidth = 150;
    for (NSMenuItem *item in self.languageChoices) {
        CGFloat text = [item.title sizeWithAttributes:@{NSFontAttributeName:self.languagePicker.font}].width;
        popupWidth = MAX(popupWidth, ceil(text) + 48);
    }
    NSArray<NSTextField *> *labels = @[self.languageLabel, self.loginLabel, self.feedbackLabel, self.detectionLabel, self.keyboardLabel];
    NSArray<NSControl *> *controls = @[self.languagePicker, self.loginSwitch, self.feedbackSwitch, self.detectionSwitch, self.keyboardPermissionButton];
    for (NSUInteger i = 0; i < labels.count; ++i) {
        CGFloat text = [labels[i].stringValue sizeWithAttributes:@{NSFontAttributeName:labels[i].font}].width;
        CGFloat control = i ? controls[i].intrinsicContentSize.width : popupWidth;
        width = MAX(width, ceil(text) + control + 88);
    }
    width = MIN(440, width);
    NSMutableArray *lines = [NSMutableArray array];
    CGFloat y = top;
    for (NSUInteger i = 0; i < labels.count; ++i) {
        NSTextField *label = labels[i];
        NSControl *control = controls[i];
        NSSize size = control.hidden ? NSZeroSize : control.intrinsicContentSize;
        if (control == self.languagePicker) size.width = popupWidth;
        CGFloat column = width - 48 - 24 - (size.width ? size.width + 12 : 0);
        CGFloat h = LabelHeight(label, column);
        BOOL keyboard = label == self.keyboardLabel;
        CGFloat detail = keyboard ? LabelHeight(self.keyboardStatusLabel, column) + 1 : 0;
        CGFloat rowHeight = MAX(38, MAX(h + detail, size.height) + 12);
        CGFloat mid = y + rowHeight / 2;
        self.symbols[i].frame = UVLocalizedRect(NSMakeRect(21, floor(mid - 9), 18, 18), width);
        label.frame = UVLocalizedRect(NSMakeRect(48, floor(mid - (h + detail) / 2), column, h), width);
        control.frame = UVLocalizedRect(NSMakeRect(width - 24 - size.width, floor(mid - size.height / 2), size.width, size.height), width);
        if (keyboard) {
            self.keyboardStatusLabel.frame = UVLocalizedRect(NSMakeRect(48, NSMaxY(label.frame) + 1, column, detail - 1), width);
        }
        y += rowHeight;
        if (label == self.loginLabel && self.showsLoginDetail) {
            NSSize button = self.loginSettingsButton.hidden ? NSZeroSize : self.loginSettingsButton.intrinsicContentSize;
            CGFloat w = width - 48 - 24 - (button.width ? button.width + 12 : 0);
            CGFloat status = LabelHeight(self.loginStatusLabel, w);
            CGFloat height = MAX(button.height, status);
            self.loginStatusLabel.frame = UVLocalizedRect(NSMakeRect(48, y + floor((height - status)/2), w, status), width);
            self.loginSettingsButton.frame = UVLocalizedRect(NSMakeRect(width - 24 - button.width,
                y + floor((height - button.height)/2), button.width, button.height), width);
            y += height + 8;
        }
        if (!keyboard) [lines addObject:@(y)];
    }
    self.surface.groupFrame = NSMakeRect(10, top, width - 20, y - top);
    self.surface.dividers = lines;
    NSSize about = self.aboutButton.intrinsicContentSize;
    CGFloat footer = MAX(42, about.height + 16);
    self.versionLabel.frame = UVLocalizedRect(NSMakeRect(22, y + floor((footer - 18)/2), 130, 18), width);
    self.aboutButton.frame = UVLocalizedRect(NSMakeRect(width - 18 - about.width, y + floor((footer - about.height)/2),
                                                        about.width, about.height), width);
    NSSize size = NSMakeSize(width, y + footer);
    NSRect old = self.window.frame;
    if (!NSEqualSizes(old.size, size)) {
        [self.languagePicker dismissChoices];
        NSRect frame = NSMakeRect(floor(NSMidX(old) - width / 2), NSMaxY(old) - size.height, width, size.height);
        [self.window setFrame:[self.window constrainFrameRect:frame toScreen:self.window.screen] display:self.window.visible];
    }
    [self.window.contentView layoutSubtreeIfNeeded];
    self.surface.needsDisplay = YES;
}

- (void)showLanguages:(UVPickerButton *)sender {
    [sender showChoices:self.languageChoices];
}

- (void)languageChanged:(NSMenuItem *)sender {
    NSString *code = sender.representedObject ?: @"";
    UVSetLanguageOverride(code);
}

- (void)languageDidChange:(NSNotification *)notification {
    (void)notification;
    if (NSThread.isMainThread) [self applyLocalization];
    else dispatch_async(dispatch_get_main_queue(), ^{ [self applyLocalization]; });
}

- (void)show {
    [self refreshPreferences];
    [NSApp activateIgnoringOtherApps:YES];
    [self.window makeKeyAndOrderFront:nil];
}

// A locally signed upgrade can leave a login entry for the previous
// executable. Only System Settings can reconcile a rejected identity.
// Never register, unregister, or retry in a read/refresh path.
- (void)refreshPreferences {
    SMAppServiceStatus status = self.loginService.status;
    BOOL pending = status == SMAppServiceStatusRequiresApproval;
    BOOL registered = pending || status == SMAppServiceStatusEnabled;
    if (self.hasLoginStatus && status != self.lastLoginStatus && !self.updatingLogin &&
        (registered == self.requestedLogin || status == SMAppServiceStatusNotRegistered)) {
        self.loginError = nil;
    }
    self.lastLoginStatus = status;
    self.hasLoginStatus = YES;
    self.loginSwitch.state = (self.updatingLogin ? self.requestedLogin : registered) ?
        NSControlStateValueOn : NSControlStateValueOff;
    self.loginSwitch.enabled = !self.updatingLogin;
    self.loginSettingsButton.hidden = self.updatingLogin || (!pending && !self.loginError);
    self.loginStatusLabel.toolTip = nil;
    if (self.updatingLogin) {
        self.loginStatusLabel.stringValue = UVL(@"正在更新…");
    } else if (pending) {
        self.loginStatusLabel.stringValue = UVL(@"待系统允许，尚未生效");
        self.loginStatusLabel.toolTip = UVL(@"系统尚未允许登录时启动。");
    } else if (self.loginNotInstalled) {
        self.loginStatusLabel.stringValue = UVL(@"请先将 Volo 移到“应用程序”再打开。");
    } else if (self.loginError) {
        NSError *error = self.loginError;
        BOOL stale = self.requestedLogin && status == SMAppServiceStatusNotFound &&
            (error.code == EPERM || error.code == kSMErrorInvalidSignature || error.code == kSMErrorAlreadyRegistered);
        self.loginStatusLabel.stringValue = stale ? UVL(@"请移除旧登录项，再从“应用程序”添加 Volo。") :
            self.requestedLogin ? UVL(@"未能开启登录启动，请检查登录项。") : UVL(@"未能关闭登录启动，请检查登录项。");
        self.loginStatusLabel.toolTip = [NSString stringWithFormat:@"%@ (%@ %ld)",
            error.localizedDescription, error.domain, (long)error.code];
    } else {
        self.loginStatusLabel.stringValue = registered ? UVL(@"已开启") : UVL(@"未开启");
    }
    self.showsLoginDetail = self.updatingLogin || pending || self.loginError || self.loginNotInstalled;
    self.loginStatusLabel.hidden = !self.showsLoginDetail;
    self.loginSwitch.toolTip = self.loginStatusLabel.stringValue;
    self.loginSwitch.accessibilityHelp = self.loginSwitch.toolTip;
    [self refreshSwitchPreferences];
    [self refreshKeyboardStatus];
    [self resizeForLocalizedContent];
}

- (void)refreshSwitchPreferences {
    NSNumber *feedback = [NSUserDefaults.standardUserDefaults objectForKey:UVSettingsFeedbackKey];
    self.feedbackSwitch.state = (!feedback || feedback.boolValue) ? NSControlStateValueOn : NSControlStateValueOff;
    NSNumber *automaticDetection = [NSUserDefaults.standardUserDefaults objectForKey:UVSettingsAutomaticDetectionKey];
    self.detectionSwitch.state = (!automaticDetection || automaticDetection.boolValue) ? NSControlStateValueOn : NSControlStateValueOff;
}

- (BOOL)runsFromTemporaryLocation {
    NSString *path = NSBundle.mainBundle.bundleURL.URLByResolvingSymlinksInPath.path;
    NSString *downloads = [NSFileManager.defaultManager URLsForDirectory:NSDownloadsDirectory
        inDomains:NSUserDomainMask].firstObject.path;
    return [path containsString:@"/AppTranslocation/"] ||
        (downloads.length && [path hasPrefix:[downloads stringByAppendingString:@"/"]]);
}

- (void)loginChanged:(NSSwitch *)sender {
    if (self.updatingLogin) return;
    BOOL enable = sender.state == NSControlStateValueOn;
    SMAppService *service = self.loginService;
    SMAppServiceStatus status = service.status;
    self.requestedLogin = enable;
    self.loginError = nil;
    self.loginNotInstalled = NO;
    if (enable && status == SMAppServiceStatusRequiresApproval) {
        [self refreshPreferences];
        [SMAppService openSystemSettingsLoginItems];
        return;
    }
    if ((enable && status == SMAppServiceStatusEnabled) ||
        (!enable && status == SMAppServiceStatusNotRegistered)) {
        [self refreshPreferences];
        return;
    }
    if (enable && [self runsFromTemporaryLocation]) {
        self.loginNotInstalled = YES;
        [self refreshPreferences];
        return;
    }
    self.updatingLogin = YES;
    [self refreshPreferences];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSError *error = nil;
        if (enable) [service registerAndReturnError:&error];
        else [service unregisterAndReturnError:&error];
        // A stale "already registered" result can race a status change. Check
        // the effective state once more after Service Management has settled.
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 200 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
            SMAppServiceStatus actual = service.status;
            BOOL settled = enable ? (actual == SMAppServiceStatusEnabled || actual == SMAppServiceStatusRequiresApproval)
                                  : actual == SMAppServiceStatusNotRegistered;
            self.updatingLogin = NO;
            self.lastLoginStatus = actual;
            self.loginError = settled ? nil : (error ?: [NSError errorWithDomain:@"Volo.LoginItem"
                code:actual userInfo:@{NSLocalizedDescriptionKey:UVL(@"系统未能更新登录启动设置。")}]);
            [self refreshPreferences];
        });
    });
}

- (void)openLoginSettings:(id)sender {
    (void)sender;
    [SMAppService openSystemSettingsLoginItems];
}

- (void)feedbackChanged:(NSSwitch *)sender {
    [NSUserDefaults.standardUserDefaults setBool:sender.state == NSControlStateValueOn forKey:UVSettingsFeedbackKey];
    if (self.feedbackChanged) self.feedbackChanged();
}

- (void)automaticDetectionChanged:(NSSwitch *)sender {
    [NSUserDefaults.standardUserDefaults setBool:sender.state == NSControlStateValueOn forKey:UVSettingsAutomaticDetectionKey];
    if (self.automaticDetectionChanged) self.automaticDetectionChanged();
}

- (void)updateKeyboardActive:(BOOL)active needsPermission:(BOOL)needsPermission
                  routeOwned:(BOOL)routeOwned confirmed:(BOOL)confirmed systemVolume:(BOOL)systemVolume {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self updateKeyboardActive:active needsPermission:needsPermission routeOwned:routeOwned confirmed:confirmed systemVolume:systemVolume];
        });
        return;
    }
    if (self.keyboardActive == active && self.keyboardNeedsPermission == needsPermission &&
        self.keyboardRouteOwned == routeOwned && self.keyboardConfirmed == confirmed && self.systemVolume == systemVolume) return;
    self.keyboardActive = active;
    self.keyboardNeedsPermission = needsPermission;
    self.keyboardRouteOwned = routeOwned;
    self.keyboardConfirmed = confirmed;
    self.systemVolume = systemVolume;
    [self refreshKeyboardStatus];
    [self resizeForLocalizedContent];
}

- (void)refreshKeyboardStatus {
    if (self.systemVolume) self.keyboardStatusLabel.stringValue = UVL(@"由 macOS 控制");
    else if (self.keyboardNeedsPermission) self.keyboardStatusLabel.stringValue = UVL(@"需要系统授权");
    else if (!self.keyboardRouteOwned) self.keyboardStatusLabel.stringValue = UVL(@"启用音量控制后可调节");
    else if (!self.keyboardActive) self.keyboardStatusLabel.stringValue = UVL(@"暂未启用");
    else self.keyboardStatusLabel.stringValue = self.keyboardConfirmed ? UVL(@"已收到音量键") : UVL(@"按音量键测试");
    self.keyboardPermissionButton.hidden = self.systemVolume || (!self.keyboardNeedsPermission && !self.keyboardRouteOwned);
    self.keyboardPermissionButton.title = self.keyboardNeedsPermission ? UVL(@"授权…") : UVL(@"重试");
    self.keyboardPermissionButton.accessibilityLabel = self.keyboardPermissionButton.title;
    self.keyboardPermissionButton.toolTip = self.keyboardNeedsPermission ?
        UVL(@"请在系统设置 → 隐私与安全性 → 辅助功能中允许「USB 音量」控制键盘音量键。") : UVL(@"重新监听音量键");
    self.keyboardPermissionButton.accessibilityHelp = self.keyboardPermissionButton.toolTip;
}

- (void)requestKeyboardPermission:(id)sender {
    (void)sender;
    if (self.keyboardPermissionRequested) self.keyboardPermissionRequested();
}

- (void)showAbout {
    [NSApp activateIgnoringOtherApps:YES];
    NSBundle *bundle = NSBundle.mainBundle;
    NSString *version = [bundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"] ?: @"";
    NSString *build = [bundle objectForInfoDictionaryKey:@"CFBundleVersion"] ?: @"";
    NSString *displayVersion = build.length && ![build isEqualToString:version]
        ? [NSString stringWithFormat:@"%@ (%@)", version, build] : version;
    NSDictionary *options = @{
        NSAboutPanelOptionApplicationName:UVL(@"Volo"),
        NSAboutPanelOptionApplicationVersion:[NSString stringWithFormat:UVL(@"版本 %@"), displayVersion],
        NSAboutPanelOptionVersion:@"",
        @"Copyright":[NSString stringWithFormat:@"%@ · %@", UVL(@"Volo"), UVL(@"本机音频控制")],
    };
    [NSApp orderFrontStandardAboutPanelWithOptions:options];
}

- (void)aboutClicked:(id)sender { (void)sender; [self showAbout]; }

- (void)applicationBecameActive:(NSNotification *)notification {
    (void)notification;
    [self refreshPreferences];
}

- (void)defaultsChanged:(NSNotification *)notification {
    (void)notification;
    // Volume drags also write defaults; avoid ServiceManagement IPC on those events.
    if (NSThread.isMainThread) [self refreshSwitchPreferences];
    else dispatch_async(dispatch_get_main_queue(), ^{ [self refreshSwitchPreferences]; });
}

- (void)windowDidBecomeKey:(NSNotification *)notification { (void)notification; [self refreshPreferences]; }

- (BOOL)windowShouldClose:(NSWindow *)sender {
    [self.languagePicker dismissChoices];
    [sender orderOut:nil];
    return NO;
}

- (void)dealloc {
    [NSNotificationCenter.defaultCenter removeObserver:self];
}
@end
