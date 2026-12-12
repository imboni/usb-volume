#import "SettingsController.h"
#import "Localization.h"
#import <ServiceManagement/ServiceManagement.h>
#include <math.h>

static NSString *const UVSettingsFeedbackKey = @"USBVolume.feedback";
static NSString *const UVSettingsAutomaticDetectionKey = @"USBVolume.autoDetectUSB";

static NSTextField *UVSettingsLabel(NSString *text, CGFloat size) {
    NSTextField *label = [NSTextField labelWithString:text];
    label.font = [NSFont systemFontOfSize:size];
    label.translatesAutoresizingMaskIntoConstraints = NO;
    return label;
}

@interface UVSettingsController () <NSWindowDelegate>
@property(nonatomic) SMAppService *loginService;
@property(nonatomic) NSTextField *languageLabel;
@property(nonatomic) NSPopUpButton *languagePicker;
@property(nonatomic) NSLayoutConstraint *languagePickerWidth;
@property(nonatomic) NSLayoutConstraint *feedbackTop;
@property(nonatomic) NSArray<NSLayoutConstraint *> *directionalConstraints;
@property(nonatomic) BOOL constraintsRightToLeft;
@property(nonatomic) BOOL showsLoginDetail;
@property(nonatomic) NSTextField *loginLabel;
@property(nonatomic) NSTextField *keyboardLabel;
@property(nonatomic) NSButton *aboutButton;
@property(nonatomic) NSSwitch *loginSwitch;
@property(nonatomic) NSTextField *loginStatusLabel;
@property(nonatomic) NSButton *loginSettingsButton;
@property(nonatomic) NSButton *feedbackCheckbox;
@property(nonatomic) NSButton *automaticDetectionCheckbox;
@property(nonatomic) NSTextField *keyboardStatusLabel;
@property(nonatomic) NSButton *keyboardPermissionButton;
@property(nonatomic) BOOL updatingLogin;
@property(nonatomic) BOOL keyboardActive;
@property(nonatomic) BOOL keyboardNeedsPermission;
@property(nonatomic) BOOL keyboardRouteOwned;
@property(nonatomic) BOOL keyboardConfirmed;
@property(nonatomic, copy) NSString *loginError;
@property(nonatomic) SMAppServiceStatus lastLoginStatus;
@property(nonatomic) BOOL hasLoginStatus;
@end

@implementation UVSettingsController

- (instancetype)init {
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 360, 260)
                                                styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable
                                                  backing:NSBackingStoreBuffered defer:NO];
    if ((self = [super initWithWindow:window])) {
        window.title = UVL(@"设置");
        window.releasedWhenClosed = NO;
        window.delegate = self;
        [window center];
        _loginService = SMAppService.mainAppService;
        _loginError = @"";
        [self buildControls];
        [self applyLocalization];
        NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
        [center addObserver:self selector:@selector(applicationBecameActive:) name:NSApplicationDidBecomeActiveNotification object:NSApp];
        [center addObserver:self selector:@selector(defaultsChanged:) name:NSUserDefaultsDidChangeNotification object:NSUserDefaults.standardUserDefaults];
        [center addObserver:self selector:@selector(languageDidChange:) name:UVLanguageDidChangeNotification object:nil];
    }
    return self;
}

- (void)buildControls {
    NSView *content = self.window.contentView;
    self.languageLabel = UVSettingsLabel(@"", 13);
    self.languagePicker = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
    self.languagePicker.translatesAutoresizingMaskIntoConstraints = NO;
    self.languagePicker.controlSize = NSControlSizeSmall;
    self.languagePicker.font = [NSFont systemFontOfSize:12];
    self.languagePicker.target = self;
    self.languagePicker.action = @selector(languageChanged:);
    self.languagePicker.accessibilityIdentifier = @"languagePicker";
    self.languagePickerWidth = [self.languagePicker.widthAnchor constraintEqualToConstant:176];
    self.loginLabel = UVSettingsLabel(@"", 13);
    self.loginLabel.maximumNumberOfLines = 2;
    self.loginLabel.lineBreakMode = NSLineBreakByWordWrapping;
    self.loginSwitch = [[NSSwitch alloc] initWithFrame:NSZeroRect];
    self.loginSwitch.translatesAutoresizingMaskIntoConstraints = NO;
    self.loginSwitch.target = self;
    self.loginSwitch.action = @selector(loginChanged:);
    self.loginSwitch.accessibilityIdentifier = @"launchAtLoginSwitch";
    self.loginStatusLabel = UVSettingsLabel(@"", 11);
    self.loginStatusLabel.textColor = NSColor.secondaryLabelColor;
    self.loginStatusLabel.maximumNumberOfLines = 2;
    self.loginStatusLabel.lineBreakMode = NSLineBreakByWordWrapping;
    self.loginSettingsButton = [NSButton buttonWithTitle:@"" target:self action:@selector(openLoginSettings:)];
    self.loginSettingsButton.translatesAutoresizingMaskIntoConstraints = NO;
    self.loginSettingsButton.bezelStyle = NSBezelStyleRounded;
    self.loginSettingsButton.controlSize = NSControlSizeSmall;
    self.loginSettingsButton.accessibilityIdentifier = @"loginSettingsButton";
    self.feedbackCheckbox = [NSButton checkboxWithTitle:@"" target:self action:@selector(feedbackChanged:)];
    self.feedbackCheckbox.translatesAutoresizingMaskIntoConstraints = NO;
    self.feedbackCheckbox.accessibilityIdentifier = @"feedbackCheckbox";
    self.automaticDetectionCheckbox = [NSButton checkboxWithTitle:@"" target:self action:@selector(automaticDetectionChanged:)];
    self.automaticDetectionCheckbox.translatesAutoresizingMaskIntoConstraints = NO;
    self.automaticDetectionCheckbox.accessibilityIdentifier = @"automaticDetectionCheckbox";
    self.keyboardLabel = UVSettingsLabel(@"", 13);
    self.keyboardLabel.maximumNumberOfLines = 2;
    self.keyboardLabel.lineBreakMode = NSLineBreakByWordWrapping;
    self.keyboardStatusLabel = UVSettingsLabel(@"", 11);
    self.keyboardStatusLabel.textColor = NSColor.secondaryLabelColor;
    self.keyboardStatusLabel.maximumNumberOfLines = 2;
    self.keyboardStatusLabel.lineBreakMode = NSLineBreakByWordWrapping;
    self.keyboardPermissionButton = [NSButton buttonWithTitle:@"" target:self action:@selector(requestKeyboardPermission:)];
    self.keyboardPermissionButton.translatesAutoresizingMaskIntoConstraints = NO;
    self.keyboardPermissionButton.bezelStyle = NSBezelStyleRounded;
    self.keyboardPermissionButton.controlSize = NSControlSizeSmall;
    self.keyboardPermissionButton.accessibilityIdentifier = @"keyboardPermissionButton";
    self.aboutButton = [NSButton buttonWithTitle:@"" target:self action:@selector(aboutClicked:)];
    self.aboutButton.translatesAutoresizingMaskIntoConstraints = NO;
    self.aboutButton.bezelStyle = NSBezelStyleRounded;
    self.aboutButton.controlSize = NSControlSizeSmall;
    self.aboutButton.accessibilityIdentifier = @"aboutButton";
    for (NSView *view in @[self.languageLabel, self.languagePicker, self.loginLabel, self.loginSwitch,
                          self.loginStatusLabel, self.loginSettingsButton, self.feedbackCheckbox, self.automaticDetectionCheckbox,
                          self.keyboardLabel, self.keyboardStatusLabel, self.keyboardPermissionButton, self.aboutButton]) {
        [content addSubview:view];
    }
    for (NSButton *button in @[self.loginSettingsButton, self.keyboardPermissionButton, self.aboutButton]) {
        [button setContentCompressionResistancePriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationHorizontal];
    }
    self.feedbackTop = [self.feedbackCheckbox.topAnchor constraintEqualToAnchor:self.loginLabel.bottomAnchor constant:24];
    [NSLayoutConstraint activateConstraints:@[
        [self.languageLabel.topAnchor constraintEqualToAnchor:content.topAnchor constant:20],
        [self.languagePicker.centerYAnchor constraintEqualToAnchor:self.languageLabel.centerYAnchor],
        self.languagePickerWidth,
        [self.loginLabel.topAnchor constraintEqualToAnchor:self.languageLabel.bottomAnchor constant:24],
        [self.loginSwitch.centerYAnchor constraintEqualToAnchor:self.loginLabel.centerYAnchor],
        [self.loginStatusLabel.topAnchor constraintEqualToAnchor:self.loginLabel.bottomAnchor constant:8],
        [self.loginSettingsButton.centerYAnchor constraintEqualToAnchor:self.loginStatusLabel.centerYAnchor],
        self.feedbackTop,
        [self.automaticDetectionCheckbox.topAnchor constraintEqualToAnchor:self.feedbackCheckbox.bottomAnchor constant:8],
        [self.keyboardLabel.topAnchor constraintEqualToAnchor:self.automaticDetectionCheckbox.bottomAnchor constant:16],
        [self.keyboardStatusLabel.topAnchor constraintEqualToAnchor:self.keyboardLabel.bottomAnchor constant:4],
        [self.keyboardPermissionButton.centerYAnchor constraintEqualToAnchor:self.keyboardLabel.centerYAnchor],
        [self.aboutButton.bottomAnchor constraintEqualToAnchor:content.bottomAnchor constant:-16],
        [self.aboutButton.topAnchor constraintGreaterThanOrEqualToAnchor:self.keyboardStatusLabel.bottomAnchor constant:12],
    ]];
}

- (void)updateDirectionalConstraints {
    BOOL rtl = UVIsRightToLeft();
    if (self.directionalConstraints && self.constraintsRightToLeft == rtl) return;
    [NSLayoutConstraint deactivateConstraints:self.directionalConstraints ?: @[]];
    NSView *content = self.window.contentView;
    CGFloat sign = rtl ? -1 : 1;
    NSLayoutXAxisAnchor *(^leading)(NSView *) = ^NSLayoutXAxisAnchor *(NSView *view) { return rtl ? view.rightAnchor : view.leftAnchor; };
    NSLayoutXAxisAnchor *(^trailing)(NSView *) = ^NSLayoutXAxisAnchor *(NSView *view) { return rtl ? view.leftAnchor : view.rightAnchor; };
    NSLayoutConstraint *(^before)(NSView *, NSView *, CGFloat) = ^NSLayoutConstraint *(NSView *first, NSView *second, CGFloat gap) {
        return rtl ? [trailing(first) constraintGreaterThanOrEqualToAnchor:leading(second) constant:gap] :
                     [trailing(first) constraintLessThanOrEqualToAnchor:leading(second) constant:-gap];
    };
    // AppKit's existing leading/trailing constraints do not reliably mirror when
    // an in-app language override changes. Recreate only horizontal constraints.
    self.directionalConstraints = @[
        [leading(self.languageLabel) constraintEqualToAnchor:leading(content) constant:16 * sign],
        [trailing(self.languagePicker) constraintEqualToAnchor:trailing(content) constant:-16 * sign],
        before(self.languageLabel, self.languagePicker, 16),
        [leading(self.loginLabel) constraintEqualToAnchor:leading(self.languageLabel)],
        [trailing(self.loginSwitch) constraintEqualToAnchor:trailing(self.languagePicker)],
        before(self.loginLabel, self.loginSwitch, 16),
        [leading(self.loginStatusLabel) constraintEqualToAnchor:leading(self.loginLabel)],
        [trailing(self.loginStatusLabel) constraintEqualToAnchor:leading(self.loginSettingsButton) constant:-8 * sign],
        [trailing(self.loginSettingsButton) constraintEqualToAnchor:trailing(self.loginSwitch)],
        [leading(self.feedbackCheckbox) constraintEqualToAnchor:leading(self.loginLabel)],
        rtl ? [trailing(self.feedbackCheckbox) constraintGreaterThanOrEqualToAnchor:trailing(self.languagePicker)] :
              [trailing(self.feedbackCheckbox) constraintLessThanOrEqualToAnchor:trailing(self.languagePicker)],
        [leading(self.automaticDetectionCheckbox) constraintEqualToAnchor:leading(self.feedbackCheckbox)],
        rtl ? [trailing(self.automaticDetectionCheckbox) constraintGreaterThanOrEqualToAnchor:trailing(self.languagePicker)] :
              [trailing(self.automaticDetectionCheckbox) constraintLessThanOrEqualToAnchor:trailing(self.languagePicker)],
        [leading(self.keyboardLabel) constraintEqualToAnchor:leading(self.loginLabel)],
        before(self.keyboardLabel, self.keyboardPermissionButton, 16),
        [leading(self.keyboardStatusLabel) constraintEqualToAnchor:leading(self.loginLabel)],
        before(self.keyboardStatusLabel, self.keyboardPermissionButton, 12),
        [trailing(self.keyboardPermissionButton) constraintEqualToAnchor:trailing(self.loginSwitch)],
        [trailing(self.aboutButton) constraintEqualToAnchor:trailing(self.loginSwitch)]
    ];
    [NSLayoutConstraint activateConstraints:self.directionalConstraints];
    self.constraintsRightToLeft = rtl;
}

- (void)applyLocalization {
    self.window.title = UVL(@"设置");
    self.languageLabel.stringValue = UVL(@"语言");
    self.languagePicker.accessibilityLabel = UVL(@"语言");
    self.loginLabel.stringValue = UVL(@"登录时自动启动");
    self.loginSwitch.accessibilityLabel = self.loginLabel.stringValue;
    self.loginSettingsButton.title = UVL(@"系统设置…");
    self.feedbackCheckbox.title = UVL(@"调节时播放提示音");
    self.feedbackCheckbox.accessibilityLabel = self.feedbackCheckbox.title;
    self.automaticDetectionCheckbox.title = UVL(@"自动检测 USB 音箱");
    self.automaticDetectionCheckbox.accessibilityLabel = self.automaticDetectionCheckbox.title;
    self.automaticDetectionCheckbox.toolTip = UVL(@"断开后停止控制，连接时询问是否启用。");
    self.automaticDetectionCheckbox.accessibilityHelp = self.automaticDetectionCheckbox.toolTip;
    self.keyboardLabel.stringValue = UVL(@"键盘音量键");
    self.aboutButton.title = UVL(@"关于…");
    [self.languagePicker removeAllItems];
    [self.languagePicker addItemWithTitle:UVL(@"跟随系统")];
    self.languagePicker.lastItem.representedObject = @"";
    NSString *override = UVLanguageOverride() ?: @"";
    NSInteger selected = 0;
    for (NSDictionary *language in UVAvailableLanguages()) {
        NSString *code = language[@"code"];
        if (!code.length) continue;
        [self.languagePicker addItemWithTitle:language[@"nativeName"] ?: code];
        self.languagePicker.lastItem.representedObject = code;
        if ([code isEqualToString:override]) selected = self.languagePicker.numberOfItems - 1;
    }
    [self.languagePicker selectItemAtIndex:selected];
    NSUserInterfaceLayoutDirection direction = UVIsRightToLeft() ? NSUserInterfaceLayoutDirectionRightToLeft : NSUserInterfaceLayoutDirectionLeftToRight;
    NSView *content = self.window.contentView;
    content.userInterfaceLayoutDirection = direction;
    for (NSView *view in content.subviews) {
        view.userInterfaceLayoutDirection = direction;
        if ([view isKindOfClass:NSControl.class]) {
            NSControl *control = (NSControl *)view;
            control.cell.baseWritingDirection = UVIsRightToLeft() ? NSWritingDirectionRightToLeft : NSWritingDirectionLeftToRight;
            if ([control isKindOfClass:NSTextField.class]) control.alignment = NSTextAlignmentNatural;
        }
    }
    [self updateDirectionalConstraints];
    [self refreshPreferences];
    [self refreshKeyboardStatus];
    [self resizeForLocalizedContent];
}

- (void)resizeForLocalizedContent {
    CGFloat popupWidth = 176;
    NSDictionary *popupAttributes = @{NSFontAttributeName:self.languagePicker.font ?: [NSFont systemFontOfSize:12]};
    for (NSMenuItem *item in self.languagePicker.itemArray) {
        popupWidth = MAX(popupWidth, ceil([item.title sizeWithAttributes:popupAttributes].width) + 36);
    }
    // NSPopUpButton includes menu/checkmark/bezel spacing that plain text
    // measurement misses (notably a three-point shortfall for German).
    popupWidth = MAX(popupWidth, ceil(self.languagePicker.intrinsicContentSize.width));
    self.languagePickerWidth.constant = popupWidth;
    CGFloat (^textWidth)(NSTextField *) = ^CGFloat(NSTextField *label) {
        return ceil([label.stringValue sizeWithAttributes:@{NSFontAttributeName:label.font}].width);
    };
    CGFloat width = 360;
    width = MAX(width, textWidth(self.languageLabel) + self.languagePickerWidth.constant + 48);
    width = MAX(width, textWidth(self.loginLabel) + self.loginSwitch.intrinsicContentSize.width + 48);
    width = MAX(width, self.feedbackCheckbox.intrinsicContentSize.width + 32);
    width = MAX(width, self.automaticDetectionCheckbox.intrinsicContentSize.width + 32);
    width = MAX(width, textWidth(self.keyboardLabel) + self.keyboardPermissionButton.intrinsicContentSize.width + 48);
    if (self.showsLoginDetail) {
        width = MAX(width, textWidth(self.loginStatusLabel) + self.loginSettingsButton.intrinsicContentSize.width + 40);
    }
    width = MIN(440, ceil(width));
    self.loginLabel.preferredMaxLayoutWidth = width - self.loginSwitch.intrinsicContentSize.width - 48;
    self.keyboardLabel.preferredMaxLayoutWidth = width - self.keyboardPermissionButton.intrinsicContentSize.width - 48;
    self.keyboardStatusLabel.preferredMaxLayoutWidth = width - self.keyboardPermissionButton.intrinsicContentSize.width - 44;
    self.loginStatusLabel.preferredMaxLayoutWidth = width - self.loginSettingsButton.intrinsicContentSize.width - 40;
    CGFloat extraHeight = 0;
    for (NSTextField *label in @[self.loginLabel, self.keyboardLabel, self.keyboardStatusLabel]) {
        NSDictionary *attributes = @{NSFontAttributeName:label.font};
        CGFloat oneLine = ceil([label.stringValue sizeWithAttributes:attributes].height);
        CGFloat wrapped = ceil([label.stringValue boundingRectWithSize:NSMakeSize(label.preferredMaxLayoutWidth, CGFLOAT_MAX)
                                                               options:NSStringDrawingUsesLineFragmentOrigin | NSStringDrawingUsesFontLeading
                                                            attributes:attributes].size.height);
        extraHeight += MAX(0, wrapped - oneLine);
    }
    NSSize size = NSMakeSize(width, 260 + (self.showsLoginDetail ? 32 : 0) + extraHeight);
    if (!NSEqualSizes(self.window.contentView.bounds.size, size)) {
        NSRect oldFrame = self.window.frame;
        [self.window setContentSize:size];
        NSRect frame = self.window.frame;
        frame.origin.x = NSMidX(oldFrame) - frame.size.width / 2;
        frame.origin.y = NSMaxY(oldFrame) - frame.size.height;
        [self.window setFrame:frame display:self.window.visible];
    }
    self.window.contentView.needsUpdateConstraints = YES;
    [self.window.contentView layoutSubtreeIfNeeded];
}

- (void)languageChanged:(NSPopUpButton *)sender {
    NSString *code = sender.selectedItem.representedObject ?: @"";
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

- (void)refreshPreferences {
    // Reading status never registers a login item or requests authorization.
    SMAppServiceStatus status = self.loginService.status;
    if (self.hasLoginStatus && status != self.lastLoginStatus && !self.updatingLogin) self.loginError = @"";
    self.lastLoginStatus = status;
    self.hasLoginStatus = YES;
    // Pending services are already registered; keep the switch cancellable.
    BOOL registered = status == SMAppServiceStatusEnabled || status == SMAppServiceStatusRequiresApproval;
    self.loginSwitch.state = registered ? NSControlStateValueOn : NSControlStateValueOff;
    self.loginSwitch.enabled = !self.updatingLogin;
    self.loginSettingsButton.hidden = status != SMAppServiceStatusRequiresApproval;
    self.loginSettingsButton.enabled = !self.updatingLogin;
    if (self.updatingLogin) {
        self.loginStatusLabel.stringValue = UVL(@"正在更新…");
        self.loginStatusLabel.toolTip = nil;
    } else if (status == SMAppServiceStatusRequiresApproval) {
        self.loginStatusLabel.stringValue = UVL(@"待系统允许，尚未生效");
        self.loginStatusLabel.toolTip = UVL(@"系统尚未允许登录时启动。");
    } else if (self.loginError.length) {
        self.loginStatusLabel.stringValue = UVL(@"无法更新，请重试");
        self.loginStatusLabel.toolTip = self.loginError;
    } else {
        // A service never registered with the system can also report NotFound.
        // Registration errors are shown only after an actual user request fails.
        self.loginStatusLabel.stringValue = status == SMAppServiceStatusEnabled ? UVL(@"已开启") : UVL(@"未开启");
        self.loginStatusLabel.toolTip = nil;
    }
    self.showsLoginDetail = self.updatingLogin || status == SMAppServiceStatusRequiresApproval || self.loginError.length > 0;
    self.loginStatusLabel.hidden = !self.showsLoginDetail;
    self.loginSwitch.toolTip = self.loginStatusLabel.stringValue;
    self.feedbackTop.constant = self.showsLoginDetail ? 56 : 24;
    [self refreshCheckboxPreferences];
    [self refreshKeyboardStatus];
    [self resizeForLocalizedContent];
}

- (void)refreshCheckboxPreferences {
    NSNumber *feedback = [NSUserDefaults.standardUserDefaults objectForKey:UVSettingsFeedbackKey];
    self.feedbackCheckbox.state = (!feedback || feedback.boolValue) ? NSControlStateValueOn : NSControlStateValueOff;
    NSNumber *automaticDetection = [NSUserDefaults.standardUserDefaults objectForKey:UVSettingsAutomaticDetectionKey];
    self.automaticDetectionCheckbox.state = (!automaticDetection || automaticDetection.boolValue) ? NSControlStateValueOn : NSControlStateValueOff;
}

- (void)loginChanged:(NSSwitch *)sender {
    if (self.updatingLogin) return;
    BOOL shouldEnable = sender.state == NSControlStateValueOn;
    SMAppServiceStatus status = self.loginService.status;
    self.loginError = @"";
    if (shouldEnable && status == SMAppServiceStatusRequiresApproval) {
        [self refreshPreferences];
        [SMAppService openSystemSettingsLoginItems];
        return;
    }
    if ((shouldEnable && status == SMAppServiceStatusEnabled) ||
        (!shouldEnable && status == SMAppServiceStatusNotRegistered)) {
        [self refreshPreferences];
        return;
    }
    self.updatingLogin = YES;
    [self refreshPreferences];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSError *error = nil;
        BOOL success = shouldEnable ? [self.loginService registerAndReturnError:&error]
                                    : [self.loginService unregisterAndReturnError:&error];
        dispatch_async(dispatch_get_main_queue(), ^{
            self.updatingLogin = NO;
            self.loginError = success ? @"" : (error.localizedDescription ?: UVL(@"系统未能更新登录启动设置。"));
            [self refreshPreferences];
        });
    });
}

- (void)openLoginSettings:(id)sender {
    (void)sender;
    [SMAppService openSystemSettingsLoginItems];
}

- (void)feedbackChanged:(NSButton *)sender {
    [NSUserDefaults.standardUserDefaults setBool:sender.state == NSControlStateValueOn forKey:UVSettingsFeedbackKey];
    if (self.feedbackChanged) self.feedbackChanged();
}

- (void)automaticDetectionChanged:(NSButton *)sender {
    [NSUserDefaults.standardUserDefaults setBool:sender.state == NSControlStateValueOn forKey:UVSettingsAutomaticDetectionKey];
    if (self.automaticDetectionChanged) self.automaticDetectionChanged();
}

- (void)updateKeyboardActive:(BOOL)active needsPermission:(BOOL)needsPermission
                  routeOwned:(BOOL)routeOwned confirmed:(BOOL)confirmed {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self updateKeyboardActive:active needsPermission:needsPermission routeOwned:routeOwned confirmed:confirmed];
        });
        return;
    }
    if (self.keyboardActive == active && self.keyboardNeedsPermission == needsPermission &&
        self.keyboardRouteOwned == routeOwned && self.keyboardConfirmed == confirmed) return;
    self.keyboardActive = active;
    self.keyboardNeedsPermission = needsPermission;
    self.keyboardRouteOwned = routeOwned;
    self.keyboardConfirmed = confirmed;
    [self refreshKeyboardStatus];
    [self resizeForLocalizedContent];
}

- (void)refreshKeyboardStatus {
    if (self.keyboardNeedsPermission) self.keyboardStatusLabel.stringValue = UVL(@"需要系统授权");
    else if (!self.keyboardRouteOwned) self.keyboardStatusLabel.stringValue = UVL(@"启用音量控制后可调节");
    else if (!self.keyboardActive) self.keyboardStatusLabel.stringValue = UVL(@"暂未启用");
    else self.keyboardStatusLabel.stringValue = self.keyboardConfirmed ? UVL(@"已收到音量键") : UVL(@"按音量键测试");
    self.keyboardPermissionButton.hidden = !self.keyboardNeedsPermission && !self.keyboardRouteOwned;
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
        NSAboutPanelOptionApplicationName:UVL(@"USB 音量"),
        NSAboutPanelOptionApplicationVersion:[NSString stringWithFormat:UVL(@"版本 %@"), displayVersion],
        NSAboutPanelOptionVersion:@"",
        @"Copyright":[NSString stringWithFormat:@"%@ · %@", UVL(@"USB 音量"), UVL(@"本机音频控制")],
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
    if (NSThread.isMainThread) [self refreshCheckboxPreferences];
    else dispatch_async(dispatch_get_main_queue(), ^{ [self refreshCheckboxPreferences]; });
}

- (void)windowDidBecomeKey:(NSNotification *)notification { (void)notification; [self refreshPreferences]; }

- (BOOL)windowShouldClose:(NSWindow *)sender {
    [sender orderOut:nil];
    return NO;
}

- (void)dealloc {
    [NSNotificationCenter.defaultCenter removeObserver:self];
}
@end
