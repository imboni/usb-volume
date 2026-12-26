#import <AppKit/AppKit.h>
#import <QuartzCore/QuartzCore.h>
#import "AudioController.h"
#import "Symbols.h"
#import "MediaKeys.h"
#import "SettingsController.h"
#import "MixerControls.h"
#import "Glass.h"
#import "StatusServer.h"
#import "Localization.h"
#include <math.h>

static NSString *const UVVolumePreference = @"USBVolume.volume";
static NSString *const UVDevicePreference = @"USBVolume.deviceUID";
static NSString *const UVMutePreference = @"USBVolume.muted";
static NSString *const UVFeedbackPreference = @"USBVolume.feedback";
static NSString *const UVAutomaticDetectionPreference = @"USBVolume.autoDetectUSB";
static NSString *const UVShowNotification = @"local.lee.USBVolume.showPopover";

static NSColor *UVMixerWarningColor(void) {
    static NSColor *color;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        color = [NSColor colorWithName:@"USBVolumeMixerWarning" dynamicProvider:^NSColor *(NSAppearance *appearance) {
            BOOL dark = [[appearance bestMatchFromAppearancesWithNames:@[NSAppearanceNameAqua, NSAppearanceNameDarkAqua]] isEqual:NSAppearanceNameDarkAqua];
            return dark ? [NSColor colorWithSRGBRed:1 green:0.80 blue:0.54 alpha:1] :
                          [NSColor colorWithSRGBRed:0.46 green:0.20 blue:0.02 alpha:1];
        }];
    });
    return color;
}

static BOOL UVShouldAnimateInterface(NSEventType type, BOOL reduceMotion) {
    if (reduceMotion) return NO;
    return type == NSEventTypeLeftMouseDown || type == NSEventTypeLeftMouseUp ||
           type == NSEventTypeRightMouseDown || type == NSEventTypeRightMouseUp ||
           type == NSEventTypeOtherMouseDown || type == NSEventTypeOtherMouseUp;
}

// Rows keep their identity while the process list updates, preserving focus and drags.
@interface UVApplicationRow : NSView
@property(nonatomic, copy) NSString *applicationID;
@property(nonatomic) NSImageView *icon;
@property(nonatomic) NSTextField *nameLabel;
@property(nonatomic) NSTextField *valueLabel;
@property(nonatomic) NSTextField *stateLabel;
@property(nonatomic) UVSlider *slider;
@property(nonatomic) NSButton *muteButton;
@end
@implementation UVApplicationRow
- (BOOL)isFlipped { return YES; }
- (instancetype)initWithFrame:(NSRect)frame {
    if ((self = [super initWithFrame:frame])) {
        _icon = [[NSImageView alloc] initWithFrame:NSMakeRect(0, 7, 32, 32)];
        _icon.imageScaling = NSImageScaleProportionallyDown;
        _nameLabel = [NSTextField labelWithString:@""];
        _nameLabel.frame = NSMakeRect(39, 4, 157, 17);
        _nameLabel.font = [NSFont systemFontOfSize:12 weight:NSFontWeightMedium];
        _nameLabel.lineBreakMode = NSLineBreakByTruncatingTail;
        _valueLabel = [NSTextField labelWithString:@""];
        _valueLabel.frame = NSMakeRect(197, 4, 44, 17);
        _valueLabel.font = [NSFont monospacedDigitSystemFontOfSize:11 weight:NSFontWeightRegular];
        _valueLabel.alignment = NSTextAlignmentRight;
        _stateLabel = [NSTextField labelWithString:@""];
        _stateLabel.frame = NSMakeRect(39, 46, 234, 15);
        _stateLabel.font = [NSFont systemFontOfSize:10];
        _stateLabel.textColor = UVGlassSecondaryColor();
        _stateLabel.lineBreakMode = NSLineBreakByTruncatingTail;
        _muteButton = [[UVIconButton alloc] initWithFrame:NSMakeRect(247, 9, 28, 28)];
        _muteButton.title = @"";
        _muteButton.bordered = NO;
        _muteButton.imagePosition = NSImageOnly;
        _slider = [[UVSlider alloc] initWithFrame:NSMakeRect(39, 21, 202, 22)];
        _slider.controlSize = NSControlSizeSmall;
        _slider.minValue = 0;
        _slider.maxValue = 100;
        _slider.continuous = YES;
        _slider.focusRingType = NSFocusRingTypeNone;
        for (NSView *view in @[_icon, _nameLabel, _valueLabel, _stateLabel, _muteButton, _slider]) [self addSubview:view];
    }
    return self;
}
- (void)applyLocalizedLayout {
    self.userInterfaceLayoutDirection = UVIsRightToLeft() ? NSUserInterfaceLayoutDirectionRightToLeft : NSUserInterfaceLayoutDirectionLeftToRight;
    self.icon.frame = UVLocalizedRect(NSMakeRect(0, 7, 32, 32), 276);
    self.nameLabel.frame = UVLocalizedRect(NSMakeRect(39, 4, 157, 17), 276);
    self.valueLabel.frame = UVLocalizedRect(NSMakeRect(197, 4, 44, 17), 276);
    self.stateLabel.frame = UVLocalizedRect(NSMakeRect(39, 46, 234, 15), 276);
    self.muteButton.frame = UVLocalizedRect(NSMakeRect(247, 9, 28, 28), 276);
    self.slider.frame = UVLocalizedRect(NSMakeRect(39, 21, 202, 22), 276);
    // Keep gain direction consistent with keyboard arrows and physical audio controls.
    self.slider.userInterfaceLayoutDirection = NSUserInterfaceLayoutDirectionLeftToRight;
    UVLocalizeTextField(self.nameLabel, NO, YES);
    UVLocalizeTextField(self.valueLabel, YES, YES);
    UVLocalizeTextField(self.stateLabel, NO, NO);
}
- (void)displayVolume:(float)volume muted:(BOOL)muted masterMuted:(BOOL)masterMuted applied:(BOOL)applied {
    self.slider.trackFillColor = muted || masterMuted ? NSColor.tertiaryLabelColor : UVMixerAccentColor();
    self.valueLabel.stringValue = UVPercentString(volume);
    self.valueLabel.textColor = UVGlassSecondaryColor();
    NSString *symbol = !applied ? @"exclamationmark.triangle" : muted || volume == 0 ? @"speaker.slash.fill" : @"speaker.wave.2.fill";
    self.muteButton.image = [[NSImage imageWithSystemSymbolName:symbol accessibilityDescription:nil]
        imageWithSymbolConfiguration:[NSImageSymbolConfiguration configurationWithPointSize:12 weight:NSFontWeightMedium]];
    self.muteButton.state = muted && applied ? NSControlStateValueOn : NSControlStateValueOff;
    self.muteButton.contentTintColor = muted ? UVMixerAccentColor() : UVGlassSecondaryColor();
    self.muteButton.accessibilityLabel = [NSString stringWithFormat:@"%@ · %@", UVIsolateText(self.nameLabel.stringValue), muted ? UVL(@"取消静音") : UVL(@"静音")];
    self.muteButton.toolTip = self.muteButton.accessibilityLabel;
}
@end

@interface UVFlippedView : NSView
@end
@implementation UVFlippedView
- (BOOL)isFlipped { return YES; }
@end

// The selection moves under the two real buttons, preserving their hit areas
// and VoiceOver focus even when a transition is interrupted.
@interface UVModeLens : NSView
@end
@implementation UVModeLens
- (BOOL)isFlipped { return YES; }
- (NSView *)hitTest:(NSPoint)point { return nil; }
- (void)drawRect:(NSRect)dirtyRect {
    UVDrawGlassCapsule(NSInsetRect(self.bounds, 2, 2), 13, YES);
}
@end

@interface UVContentView : UVFrostView
@property(nonatomic) UVModeLens *lens;
- (void)selectTab:(NSButton *)tab animated:(BOOL)animated;
@end
@implementation UVContentView
- (BOOL)isFlipped { return YES; }
- (void)drawRect:(NSRect)dirtyRect {
    [super drawRect:dirtyRect];
    NSRect slot = UVLocalizedRect(NSMakeRect(10, 8, 208, 30), 300);
    NSBezierPath *track = [NSBezierPath bezierPathWithRoundedRect:slot xRadius:15 yRadius:15];
    [[NSColor.blackColor colorWithAlphaComponent:UVIsDark(self.effectiveAppearance) ? 0.21 : 0.065] setFill];
    [track fill];
    [[NSColor.whiteColor colorWithAlphaComponent:0.20] setStroke];
    track.lineWidth = 0.5;
    [track stroke];
}
- (void)selectTab:(NSButton *)tab animated:(BOOL)animated {
    NSRect target = NSInsetRect(tab.frame, -2, -2);
    if (NSEqualRects(target, self.lens.frame)) return;
    if (!animated || NSIsEmptyRect(self.lens.frame)) {
        self.lens.frame = target;
        return;
    }
    [NSAnimationContext runAnimationGroup:^(NSAnimationContext *context) {
        context.duration = 0.19;
        context.timingFunction = [CAMediaTimingFunction functionWithControlPoints:0.20 :0.78 :0.18 :1.0];
        self.lens.animator.frame = target;
    } completionHandler:nil];
}
@end

@interface UVPanel : NSPanel
@property(nonatomic, copy) dispatch_block_t dismissed;
@end
@implementation UVPanel
- (BOOL)canBecomeKeyWindow { return YES; }
- (BOOL)canBecomeMainWindow { return NO; }
- (void)cancelOperation:(id)sender { (void)sender; if (self.dismissed) self.dismissed(); }
@end

@interface UVAppDelegate : NSObject <NSApplicationDelegate, NSWindowDelegate>
@property(nonatomic) UVAudioController *audio;
@property(nonatomic) UVMediaKeys *mediaKeys;
@property(nonatomic) UVSettingsController *settingsController;
@property(nonatomic) UVStatusServer *statusServer;
@property(nonatomic) NSUInteger mediaKeyActionCount;
@property(nonatomic) NSUInteger mediaChangedKeys;
@property(nonatomic) BOOL mediaKeyRouteOwned;
@property(nonatomic) BOOL mediaKeyConfirmed;
@property(nonatomic) NSStatusItem *statusItem;
@property(nonatomic) UVPanel *panel;
@property(nonatomic) BOOL panelWantedVisible;
@property(nonatomic) BOOL panelClosing;
@property(nonatomic) NSUInteger panelAnimationGeneration;
@property(nonatomic) NSTimer *panelFadeTimer;
@property(nonatomic) UVContentView *panelContent;
@property(nonatomic) id localClickMonitor;
@property(nonatomic) id globalClickMonitor;
@property(nonatomic) UVSlider *volumeSlider;
@property(nonatomic) NSButton *muteButton;
@property(nonatomic) NSTextField *errorLabel;
@property(nonatomic) NSButton *retryButton;
@property(nonatomic) NSButton *settingsButton;
@property(nonatomic) UVModeButton *outputTab;
@property(nonatomic) UVModeButton *inputTab;
@property(nonatomic) UVIconButton *systemSettingsButton;
@property(nonatomic) UVChannelView *outputPane;
@property(nonatomic) UVInputPane *inputPane;
@property(nonatomic) NSTextField *applicationsTitle;
@property(nonatomic) BOOL showingInput;
@property(nonatomic) UVPickerButton *outputButton;
@property(nonatomic, copy) NSArray *displayedOutputs;
@property(nonatomic) NSTextField *masterValueLabel;
@property(nonatomic) NSTextField *emptyApplicationsLabel;
@property(nonatomic) NSTextField *mixerHintLabel;
@property(nonatomic) NSButton *resetApplicationsButton;
@property(nonatomic) NSButton *browserVolumeButton;
@property(nonatomic) NSScrollView *applicationsScroll;
@property(nonatomic) UVFlippedView *applicationsContent;
@property(nonatomic) NSMutableDictionary<NSString *, UVApplicationRow *> *applicationRows;
@property(nonatomic, copy) NSString *applicationActionError;
@property(nonatomic, copy) NSString *applicationActionErrorID;
@property(nonatomic) BOOL applicationErrorObservedInBackend;
@property(nonatomic) NSTimer *timer;
@property(nonatomic) NSTimer *feedbackTimer;
@property(nonatomic) NSArray<NSDictionary *> *knownDevices;
@property(nonatomic, copy) NSString *selectedUID;
@property(nonatomic, copy) NSString *rememberedUID;
@property(nonatomic) BOOL controlPaused;
@property(nonatomic) BOOL retrySystemOutput;
@property(nonatomic, copy) NSString *failedOutputUID;
@property(nonatomic, copy) NSString *outputError;
@property(nonatomic, copy) NSString *diagnosticPath;
@property(nonatomic) NSUInteger tick;
@property(nonatomic) NSUInteger feedbackCount;
@property(nonatomic) NSUInteger sliderCommitCount;
@property(nonatomic) NSUInteger volumeActionCount;
@property(nonatomic) BOOL performingStart;
@property(nonatomic) BOOL stateRefreshPending;
@property(nonatomic) BOOL quitting;
@property(nonatomic) BOOL smokeTest;
@property(nonatomic) BOOL showOnLaunch;
@property(nonatomic) NSSet<NSString *> *observedUSBUIDs;
@property(nonatomic) NSDictionary<NSString *, NSNumber *> *observedUSBDeviceIDs;
@property(nonatomic) NSMutableOrderedSet<NSString *> *unofferedDeviceUIDs;
@property(nonatomic, readonly) BOOL automaticDetectionEnabled;
@property(nonatomic, copy) NSString *pendingDeviceUID;
@property(nonatomic) NSNumber *pendingDeviceID;
@property(nonatomic) NSUInteger connectionPromptGeneration;
@property(nonatomic) NSAlert *connectionAlert;
@property(nonatomic) BOOL monitoringDevices;
@property(nonatomic) NSUInteger deviceRefreshGeneration;
@property(nonatomic) NSUInteger startGeneration;
@end

@implementation UVAppDelegate
- (void)applicationDidFinishLaunching:(NSNotification *)notification {
    (void)notification;
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    [defaults registerDefaults:@{UVFeedbackPreference:@YES, UVMutePreference:@NO, UVAutomaticDetectionPreference:@YES}];
    self.audio = [[UVAudioController alloc] init];
    NSNumber *saved = [defaults objectForKey:UVVolumePreference];
    float initialVolume = [saved isKindOfClass:NSNumber.class] ? saved.floatValue : 0.2f;
    self.audio.volume = isfinite(initialVolume) ? fminf(1, fmaxf(0, initialVolume)) : 0.2f;
    self.audio.muted = [defaults boolForKey:UVMutePreference];
    self.selectedUID = [defaults stringForKey:UVDevicePreference];
    self.rememberedUID = self.selectedUID;
    self.observedUSBUIDs = [NSSet set];
    __weak UVAppDelegate *weakSelf = self;
    [self configureMediaKeys];
    [self bindAudioCallbacks];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(languageChanged:) name:UVLanguageDidChangeNotification object:nil];
    [NSWorkspace.sharedWorkspace.notificationCenter addObserver:self selector:@selector(motionPreferenceChanged:)
        name:NSWorkspaceAccessibilityDisplayOptionsDidChangeNotification object:nil];
    [self installMenu];
    [self buildPanel];
    [self updateDeviceMonitoring];
    [self refreshDevices];
    [self updateUI];
    self.statusServer = [[UVStatusServer alloc] init];
    self.statusServer.reportProvider = ^NSDictionary *{ return [weakSelf statusReport]; };
    [self.statusServer start];
    [[NSDistributedNotificationCenter defaultCenter] addObserver:self selector:@selector(reopen:) name:UVShowNotification object:nil];
    self.timer = [NSTimer scheduledTimerWithTimeInterval:0.5 target:self selector:@selector(poll:) userInfo:nil repeats:YES];
    if (self.showOnLaunch) dispatch_async(dispatch_get_main_queue(), ^{ [self showPopover]; });
}

- (void)bindAudioCallbacks {
    __weak UVAppDelegate *weakSelf = self;
    self.audio.stateChanged = ^{ [weakSelf scheduleStateRefresh]; };
    self.audio.devicesChanged = ^{ [weakSelf scheduleDeviceRefresh]; };
}

- (void)configureMediaKeys {
    __weak UVAppDelegate *weakSelf = self;
    self.mediaKeys = [[UVMediaKeys alloc] init];
    // Event-tap callbacks must not wait on Core Audio IPC or redraw the UI.
    self.mediaKeys.shouldHandle = ^BOOL{ return weakSelf.mediaKeyRouteOwned; };
    self.mediaKeys.handler = ^(UVMediaKey key, BOOL fine) { [weakSelf mediaKeyPressed:key fine:fine]; };
    self.mediaKeys.releaseHandler = ^(UVMediaKey key) { [weakSelf mediaKeyReleased:key]; };
}

- (void)scheduleStateRefresh {
    // Route reconciliation may signal multiple changes in a single main-loop
    // turn. Draw the final snapshot once, outside the audio controller's call.
    if (self.stateRefreshPending || self.quitting) return;
    self.stateRefreshPending = YES;
    dispatch_async(dispatch_get_main_queue(), ^{
        self.stateRefreshPending = NO;
        if (self.quitting) return;
        if (!self.audio.running && !self.performingStart) [self refreshDevices];
        [self updateUI];
    });
}

- (void)languageChanged:(NSNotification *)notification {
    (void)notification;
    [self.outputButton dismissChoices];
    [self.inputPane.picker dismissChoices];
    [self installMenu];
    [self updateUI];
}

- (void)applicationDidBecomeActive:(NSNotification *)notification {
    (void)notification;
    UVRefreshLanguage();
}

- (void)installMenu {
    NSMenu *main = [[NSMenu alloc] init];
    NSMenuItem *appItem = [[NSMenuItem alloc] init];
    NSMenu *appMenu = [[NSMenu alloc] initWithTitle:UVL(@"Volo")];
    [appMenu addItem:[self menuItem:UVL(@"关于 USB 音量") action:@selector(showAbout:)]];
    [appMenu addItem:NSMenuItem.separatorItem];
    NSMenuItem *settings = [self menuItem:UVL(@"设置…") action:@selector(showSettings:)];
    settings.keyEquivalent = @",";
    [appMenu addItem:settings];
    [appMenu addItem:NSMenuItem.separatorItem];
    [appMenu addItemWithTitle:UVL(@"退出 USB 音量") action:@selector(terminate:) keyEquivalent:@"q"];
    appItem.submenu = appMenu;
    [main addItem:appItem];
    NSApp.mainMenu = main;
    if (!self.statusItem) self.statusItem = [NSStatusBar.systemStatusBar statusItemWithLength:30];
    self.statusItem.button.image = UVStatusImage(self.audio.muted);
    self.statusItem.button.target = self;
    self.statusItem.button.action = @selector(statusItemClicked:);
    [self.statusItem.button sendActionOn:NSEventMaskLeftMouseUp | NSEventMaskRightMouseUp];
    self.statusItem.button.accessibilityLabel = UVL(@"Volo");
}

- (UVInputController *)makeInputController { return [UVInputController new]; }

- (UVModeButton *)modeButton:(NSString *)symbol identifier:(NSString *)identifier {
    UVModeButton *button = [UVModeButton buttonWithTitle:@"" target:self action:@selector(changeMode:)];
    button.bordered = NO;
    button.image = [[NSImage imageWithSystemSymbolName:symbol accessibilityDescription:nil]
        imageWithSymbolConfiguration:[NSImageSymbolConfiguration configurationWithPointSize:12 weight:NSFontWeightMedium]];
    button.font = [NSFont systemFontOfSize:12 weight:NSFontWeightSemibold];
    button.accessibilityIdentifier = identifier;
    return button;
}

- (void)updateModeControls {
    self.inputPane.hidden = !self.showingInput;
    self.outputPane.hidden = self.showingInput;
    self.outputTab.frame = UVLocalizedRect(NSMakeRect(12, 10, 102, 26), 300);
    self.inputTab.frame = UVLocalizedRect(NSMakeRect(114, 10, 102, 26), 300);
    for (UVModeButton *tab in @[self.outputTab, self.inputTab]) {
        BOOL input = tab == self.inputTab;
        BOOL selected = input == self.showingInput;
        tab.title = input ? UVL(@"输入") : UVL(@"输出");
        tab.accessibilityLabel = tab.title;
        tab.accessibilitySelected = selected;
        tab.state = selected ? NSControlStateValueOn : NSControlStateValueOff;
        tab.imagePosition = UVIsRightToLeft() ? NSImageRight : NSImageLeft;
        tab.contentTintColor = selected ? UVMixerAccentColor() : UVGlassSecondaryColor();
        tab.needsDisplay = YES;
    }
    self.systemSettingsButton.frame = UVLocalizedRect(NSMakeRect(228, 9, 28, 28), 300);
    self.systemSettingsButton.accessibilityLabel = UVL(@"声音设置…");
    self.systemSettingsButton.toolTip = self.systemSettingsButton.accessibilityLabel;
    self.settingsButton.frame = UVLocalizedRect(NSMakeRect(262, 9, 28, 28), 300);
    [self.panelContent selectTab:self.showingInput ? self.inputTab : self.outputTab
                        animated:self.panelWantedVisible && [self shouldAnimateInterface]];
    if (self.showingInput) [self.inputPane updateControls];
}

- (void)changeMode:(NSButton *)sender {
    BOOL input = sender == self.inputTab;
    if (input == self.showingInput || [self trackingAnySlider]) return;
    [self.outputButton dismissChoices];
    [self.inputPane.picker dismissChoices];
    self.showingInput = input;
    if (input) [self.inputPane refreshDevices:YES];
    else if (!self.performingStart) [self refreshDevices];
    [self updateUI];
    UVChannelView *pane = input ? self.inputPane : self.outputPane;
    [self.panel makeFirstResponder:pane.level.enabled ? (NSView *)pane.level : pane.picker];
    if ([self shouldAnimateInterface]) {
        CATransition *fade = [CATransition animation];
        fade.type = kCATransitionFade;
        fade.duration = 0.12;
        [pane.layer addAnimation:fade forKey:@"mode"];
    }
}

- (void)openSoundSettings:(id)sender {
    [self closePanel];
    [NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:@"x-apple.systempreferences:com.apple.Sound-Settings.extension"]];
}

- (void)buildPanel {
    self.panel = [[UVPanel alloc] initWithContentRect:NSMakeRect(0, 0, 216, 40)
                                          styleMask:NSWindowStyleMaskBorderless
                                            backing:NSBackingStoreBuffered defer:NO];
    self.panel.title = UVL(@"Volo");
    self.panel.opaque = NO;
    self.panel.backgroundColor = NSColor.clearColor;
    self.panel.hasShadow = YES;
    self.panel.level = NSStatusWindowLevel;
    self.panel.hidesOnDeactivate = NO; // Explicit dismissal avoids NSPanel auto-restoring after activation.
    self.panel.releasedWhenClosed = NO;
    self.panel.animationBehavior = NSWindowAnimationBehaviorNone;
    self.panel.collectionBehavior = NSWindowCollectionBehaviorCanJoinAllSpaces | NSWindowCollectionBehaviorFullScreenAuxiliary;
    self.panel.delegate = self;
    self.panelContent = [[UVContentView alloc] initWithFrame:self.panel.contentView.bounds radius:23];
    self.panel.contentView = [self.panelContent wrappedInGlass];
    self.panelContent.lens = [[UVModeLens alloc] initWithFrame:NSZeroRect];
    self.panelContent.lens.accessibilityElement = NO;
    [self.panelContent addSubview:self.panelContent.lens];
    self.outputTab = [self modeButton:@"speaker.wave.2.fill" identifier:@"outputTab"];
    self.inputTab = [self modeButton:@"mic.fill" identifier:@"inputTab"];
    self.systemSettingsButton = [UVIconButton buttonWithTitle:@"" target:self action:@selector(openSoundSettings:)];
    self.systemSettingsButton.bordered = NO;
    self.systemSettingsButton.imagePosition = NSImageOnly;
    self.systemSettingsButton.image = [NSImage imageWithSystemSymbolName:@"slider.horizontal.3" accessibilityDescription:nil];
    self.systemSettingsButton.accessibilityIdentifier = @"soundSettingsButton";
    self.systemSettingsButton.contentTintColor = UVGlassSecondaryColor();
    self.outputPane = [[UVChannelView alloc] initWithFrame:NSMakeRect(0, 46, 300, 80)];
    self.inputPane = [[UVInputPane alloc] initWithController:[self makeInputController]];
    self.inputPane.hidden = YES;
    self.volumeSlider = self.outputPane.level;
    self.volumeSlider.doubleValue = self.audio.volume * 100;
    self.volumeSlider.continuous = YES;
    self.volumeSlider.target = self;
    self.volumeSlider.action = @selector(volumeChanged:);
    self.volumeSlider.accessibilityLabel = UVL(@"音量");
    self.volumeSlider.accessibilityIdentifier = @"volumeSlider";
    __weak UVAppDelegate *weakSelf = self;
    self.inputPane.heightChanged = ^{
        if (weakSelf.showingInput && !weakSelf.panelClosing) [weakSelf resizePanel];
    };
    self.volumeSlider.gestureEnded = ^{
        if (weakSelf.volumeSlider.changedDuringGesture) [weakSelf commitSliderGesture];
        [weakSelf sliderGestureEnded];
    };
    self.panel.dismissed = ^{ [weakSelf closePanel]; };
    self.muteButton = self.outputPane.mute;
    self.muteButton.target = self;
    self.muteButton.action = @selector(toggleMute:);
    self.muteButton.accessibilityIdentifier = @"muteButton";
    self.errorLabel = [NSTextField labelWithString:@""];
    self.errorLabel.frame = NSMakeRect(10, 47, 164, 18);
    self.errorLabel.font = [NSFont systemFontOfSize:11];
    self.errorLabel.textColor = UVGlassSecondaryColor();
    self.errorLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    [self.outputPane addSubview:self.errorLabel];
    self.retryButton = [NSButton buttonWithTitle:UVL(@"重试") target:self action:@selector(retry:)];
    self.retryButton.frame = NSMakeRect(186, 41, 44, 28);
#if __MAC_OS_X_VERSION_MAX_ALLOWED >= 260000
    if (@available(macOS 26.0, *)) self.retryButton.bezelStyle = NSBezelStyleGlass;
#endif
    self.retryButton.controlSize = NSControlSizeSmall;
    self.retryButton.accessibilityIdentifier = @"activateDeviceButton";
    [self.outputPane addSubview:self.retryButton];
    self.outputButton = self.outputPane.picker;
    self.outputButton.target = self;
    self.outputButton.action = @selector(showOutputMenu:);
    self.outputButton.accessibilityIdentifier = @"outputDeviceButton";
    self.masterValueLabel = self.outputPane.valueLabel;
    self.applicationsTitle = [NSTextField labelWithString:@""];
    self.applicationsTitle.font = [NSFont systemFontOfSize:11 weight:NSFontWeightSemibold];
    self.applicationsTitle.textColor = UVGlassSecondaryColor();
    self.applicationsTitle.lineBreakMode = NSLineBreakByTruncatingTail;
    self.resetApplicationsButton = [UVIconButton buttonWithTitle:@"" target:self action:@selector(resetApplications:)];
    self.resetApplicationsButton.bordered = NO;
    self.resetApplicationsButton.imagePosition = NSImageOnly;
    self.resetApplicationsButton.image = [NSImage imageWithSystemSymbolName:@"arrow.counterclockwise" accessibilityDescription:nil];
    self.resetApplicationsButton.controlSize = NSControlSizeSmall;
    self.resetApplicationsButton.accessibilityIdentifier = @"resetApplicationsButton";
    self.applicationsScroll = [[NSScrollView alloc] initWithFrame:NSZeroRect];
    self.applicationsScroll.drawsBackground = NO;
    self.applicationsScroll.hasVerticalScroller = YES;
    self.applicationsScroll.autohidesScrollers = YES;
    self.applicationsContent = [[UVFlippedView alloc] initWithFrame:NSZeroRect];
    self.applicationsScroll.documentView = self.applicationsContent;
    self.applicationRows = [NSMutableDictionary dictionary];
    self.emptyApplicationsLabel = [NSTextField wrappingLabelWithString:@""];
    self.emptyApplicationsLabel.font = [NSFont systemFontOfSize:12];
    self.emptyApplicationsLabel.textColor = UVGlassSecondaryColor();
    self.mixerHintLabel = [NSTextField wrappingLabelWithString:@""];
    self.mixerHintLabel.font = [NSFont systemFontOfSize:11];
    self.mixerHintLabel.textColor = UVGlassSecondaryColor();
    self.browserVolumeButton = [UVIconButton buttonWithTitle:@"" target:self action:@selector(showBrowserVolume:)];
    self.browserVolumeButton.bordered = NO;
    self.browserVolumeButton.alignment = NSTextAlignmentLeft;
    self.browserVolumeButton.font = [NSFont systemFontOfSize:12 weight:NSFontWeightMedium];
    self.browserVolumeButton.imagePosition = NSImageOnly;
    self.browserVolumeButton.image = [NSImage imageWithSystemSymbolName:@"globe" accessibilityDescription:nil];
    self.browserVolumeButton.controlSize = NSControlSizeSmall;
    self.browserVolumeButton.accessibilityIdentifier = @"browserVolumeButton";
    self.settingsButton = [UVIconButton buttonWithTitle:@"" target:self action:@selector(showSettings:)];
    self.settingsButton.frame = NSMakeRect(300, 10, 28, 28);
    self.settingsButton.bordered = NO;
    self.settingsButton.imagePosition = NSImageOnly;
    self.settingsButton.image = [NSImage imageWithSystemSymbolName:@"gearshape" accessibilityDescription:nil];
    self.settingsButton.contentTintColor = UVGlassSecondaryColor();
    self.settingsButton.accessibilityIdentifier = @"settingsButton";
    self.emptyApplicationsLabel.alignment = NSTextAlignmentCenter;
    for (NSView *view in @[self.applicationsTitle, self.resetApplicationsButton, self.applicationsScroll,
          self.emptyApplicationsLabel, self.mixerHintLabel, self.browserVolumeButton]) [self.outputPane addSubview:view];
    for (NSView *view in @[self.outputTab, self.inputTab, self.systemSettingsButton, self.settingsButton,
          self.outputPane, self.inputPane]) [self.panelContent addSubview:view];
    self.localClickMonitor = [NSEvent addLocalMonitorForEventsMatchingMask:(NSEventMaskLeftMouseDown | NSEventMaskRightMouseDown) handler:^NSEvent *(NSEvent *event) {
        UVAppDelegate *self = weakSelf;
        if (self.panel.visible && event.window != self.panel && event.window != self.outputButton.listPanel && event.window != self.inputPane.picker.listPanel &&
            event.window != self.statusItem.button.window) [self closePanel];
        return event;
    }];
    self.globalClickMonitor = [NSEvent addGlobalMonitorForEventsMatchingMask:(NSEventMaskLeftMouseDown | NSEventMaskRightMouseDown) handler:^(NSEvent *event) {
        (void)event;
        UVAppDelegate *self = weakSelf;
        if (!self.panelWantedVisible) return;
        NSStatusBarButton *button = self.statusItem.button;
        NSRect statusRect = [button.window convertRectToScreen:[button convertRect:button.bounds toView:nil]];
        NSPoint cursor = NSEvent.mouseLocation;
        if (NSPointInRect(cursor, statusRect) || NSPointInRect(cursor, self.panel.frame)) return;
        [self closePanel];
    }];
}

- (NSDictionary *)deviceForUID:(NSString *)uid instance:(NSNumber *)deviceID {
    for (NSDictionary *device in self.knownDevices) {
        if ([device[@"uid"] isEqual:uid] && (!deviceID || [device[@"id"] isEqual:deviceID])) return device;
    }
    return nil;
}

- (NSDictionary *)selectedDevice {
    return [self deviceForUID:self.selectedUID instance:nil];
}

// A declined prompt must not make a connected speaker impossible to enable
// from the panel. Never guess between multiple unselected USB outputs.
- (NSDictionary *)activationDevice {
    NSDictionary *defaultExternal = nil;
    NSDictionary *onlyUSB = nil;
    NSDictionary *remembered = nil;
    NSUInteger count = 0;
    for (NSDictionary *device in self.knownDevices) {
        if ([device[@"uid"] isEqualToString:self.pendingDeviceUID]) return device;
        if ([device[@"isDefault"] boolValue] && !UVUsesSystemVolume(device) &&
            ![device[@"isBluetooth"] boolValue]) defaultExternal = device;
        if ([device[@"isUSB"] boolValue] && !UVUsesSystemVolume(device)) {
            if ([device[@"uid"] isEqual:self.rememberedUID]) remembered = device;
            onlyUSB = device;
            count++;
        }
    }
    if (self.audio.usesSystemVolume) return remembered ?: (count == 1 ? onlyUSB : nil);
    return [self selectedDevice] ?: defaultExternal ?: (count == 1 ? onlyUSB : nil);
}

- (void)stopKeyboardControl {
    [self.feedbackTimer invalidate];
    self.feedbackTimer = nil;
    self.mediaKeyRouteOwned = NO;
    self.mediaKeys.enabled = NO;
    self.mediaChangedKeys = 0;
    self.mediaKeyConfirmed = NO;
    [self.mediaKeys stop];
}

- (void)refreshDevices {
    NSDictionary *previous = [self selectedDevice];
    self.retrySystemOutput = NO;
    self.knownDevices = [self.audio devices] ?: @[];
    NSDictionary *local = nil;
    NSMutableSet<NSString *> *currentUSB = [NSMutableSet set];
    NSMutableDictionary<NSString *, NSNumber *> *currentIDs = [NSMutableDictionary dictionary];
    for (NSDictionary *device in self.knownDevices) {
        if ([device[@"isDefault"] boolValue]) {
            if (UVUsesSystemVolume(device)) local = device;
            else if ([device[@"isBluetooth"] boolValue]) self.retrySystemOutput = YES;
        }
        if ([device[@"isUSB"] boolValue] && !UVUsesSystemVolume(device) && [device[@"uid"] length]) {
            [currentUSB addObject:device[@"uid"]];
            if (device[@"id"]) currentIDs[device[@"uid"]] = device[@"id"];
        }
    }
    NSMutableSet<NSString *> *arrivals = [currentUSB mutableCopy];
    [arrivals minusSet:self.observedUSBUIDs ?: [NSSet set]];
    for (NSString *uid in currentIDs) {
        NSNumber *previousID = self.observedUSBDeviceIDs[uid];
        if (previousID && ![previousID isEqual:currentIDs[uid]]) [arrivals addObject:uid];
    }
    BOOL selectedReplaced = self.observedUSBDeviceIDs[self.selectedUID ?: @""] &&
        currentIDs[self.selectedUID ?: @""] &&
        ![self.observedUSBDeviceIDs[self.selectedUID] isEqual:currentIDs[self.selectedUID]];
    self.observedUSBUIDs = [currentUSB copy];
    self.observedUSBDeviceIDs = [currentIDs copy];
    if (!self.unofferedDeviceUIDs) self.unofferedDeviceUIDs = [NSMutableOrderedSet orderedSet];
    for (NSString *uid in self.unofferedDeviceUIDs.array) {
        if (![currentUSB containsObject:uid]) [self.unofferedDeviceUIDs removeObject:uid];
    }
    [self.unofferedDeviceUIDs addObjectsFromArray:[[arrivals allObjects] sortedArrayUsingSelector:@selector(compare:)]];
    // Disconnection cleanup is mandatory even when automatic prompting is off.
    // Bluetooth reconnects can keep a UID but replace the HAL instance.
    BOOL profileChanged = previous && [local[@"uid"] isEqual:self.selectedUID] &&
        (![previous[@"id"] isEqual:local[@"id"]] || self.audio.masterOnly != [local[@"masterOnly"] boolValue] ||
         [previous[@"sampleRate"] doubleValue] != [local[@"sampleRate"] doubleValue] ||
         [previous[@"outputChannels"] integerValue] != [local[@"outputChannels"] integerValue]);
    BOOL localChanged = self.audio.usesSystemVolume && (profileChanged ||
        (![local[@"uid"] isEqual:self.selectedUID] && !self.audio.ownsDefaultOutput));
    if ((![self selectedDevice] || selectedReplaced || localChanged) && (self.audio.running || self.performingStart)) {
        self.startGeneration++;
        self.performingStart = NO;
        [self stopKeyboardControl];
        [self.audio stop];
        if (!local || [self trackingAnySlider]) [self closePanel];
    }
    if (self.failedOutputUID && (!self.audio.running || ![self deviceForUID:self.failedOutputUID instance:nil])) {
        self.failedOutputUID = nil;
        self.outputError = nil;
    }
    if (!self.audio.running && !self.performingStart && !self.smokeTest && !self.quitting &&
        !self.controlPaused && ![self trackingAnySlider]) {
        // A health check may already have stopped the old route. Following
        // another device reuses this controller, but never its queued preview.
        [self cancelPendingFeedback];
        if (local && [self.audio followSystemDevice:local]) {
            self.selectedUID = local[@"uid"];
            self.applicationActionError = nil;
            self.applicationActionErrorID = nil;
        } else if (local) {
            self.retrySystemOutput = YES;
        } else if (UVUsesSystemVolume([self selectedDevice]) && !self.audio.lastErrorKey.length) {
            self.selectedUID = self.rememberedUID;
        }
    }
    BOOL mixingExternal = self.audio.running && !self.audio.usesSystemVolume;
    if (self.pendingDeviceUID.length && (![currentUSB containsObject:self.pendingDeviceUID] ||
        (self.pendingDeviceID && ![self.pendingDeviceID isEqual:currentIDs[self.pendingDeviceUID]]) ||
        !self.automaticDetectionEnabled || mixingExternal || self.performingStart)) [self dismissConnectionPrompt];
    if (!self.automaticDetectionEnabled || self.smokeTest || self.quitting || mixingExternal || self.performingStart) {
        [self.unofferedDeviceUIDs removeAllObjects];
        return;
    }
    if (self.pendingDeviceUID.length) return;
    NSString *preferred = self.rememberedUID ?: self.selectedUID;
    NSString *candidateUID = [self.unofferedDeviceUIDs containsObject:preferred ?: @""] ? preferred : self.unofferedDeviceUIDs.firstObject;
    for (NSDictionary *device in self.knownDevices) {
        if ([device[@"uid"] isEqualToString:candidateUID]) {
            self.pendingDeviceUID = candidateUID;
            self.pendingDeviceID = device[@"id"];
            self.connectionPromptGeneration++;
            [self.unofferedDeviceUIDs removeObject:candidateUID];
            [self.audio clearError];
            [self presentConnectionPromptForDevice:device];
            break;
        }
    }
}

- (BOOL)automaticDetectionEnabled {
    NSNumber *value = [NSUserDefaults.standardUserDefaults objectForKey:UVAutomaticDetectionPreference];
    return !value || value.boolValue;
}

- (void)updateDeviceMonitoring {
    BOOL shouldMonitor = self.automaticDetectionEnabled && !self.smokeTest && !self.quitting;
    if (shouldMonitor) self.monitoringDevices = [self.audio startMonitoringDevices];
    else { [self.audio stopMonitoringDevices]; self.monitoringDevices = NO; }
}

- (void)scheduleDeviceRefresh {
    NSUInteger generation = ++self.deviceRefreshGeneration;
    __weak UVAppDelegate *weakSelf = self;
    // HAL emits several notifications while a USB route and its streams settle.
    for (NSNumber *delay in @[@0.25, @1.0]) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay.doubleValue * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            UVAppDelegate *app = weakSelf;
            if (!app || app.quitting || generation != app.deviceRefreshGeneration) return;
            [app refreshDevices];
            [app updateUI];
        });
    }
}

- (void)automaticDetectionChanged {
    self.deviceRefreshGeneration++;
    [self dismissConnectionPrompt];
    [self.unofferedDeviceUIDs removeAllObjects];
    [self updateDeviceMonitoring];
    // Enabling detection also offers an already-connected USB speaker once.
    if (self.automaticDetectionEnabled) self.observedUSBUIDs = [NSSet set];
    [self refreshDevices];
    [self updateUI];
}

- (void)presentConnectionPromptForDevice:(NSDictionary *)device {
    [self closePanel];
    NSAlert *alert = [[NSAlert alloc] init];
    alert.messageText = UVL(@"检测到 USB 音箱");
    alert.informativeText = [NSString stringWithFormat:UVL(@"为「%@」启用音量控制？"), UVIsolateText(device[@"name"] ?: @"")];
    alert.alertStyle = NSAlertStyleInformational;
    alert.showsHelp = NO;
    alert.showsSuppressionButton = NO;
    [alert addButtonWithTitle:UVL(@"启用")];
    [alert addButtonWithTitle:UVL(@"暂不")];
    [alert layout];
    self.connectionAlert = alert;
    alert.buttons[0].target = self;
    alert.buttons[0].action = @selector(enableDetectedDevice:);
    alert.buttons[0].accessibilityIdentifier = @"enableDetectedDeviceButton";
    alert.buttons[1].target = self;
    alert.buttons[1].action = @selector(declineDetectedDevice:);
    alert.buttons[1].keyEquivalent = @"\e";
    alert.buttons[1].accessibilityIdentifier = @"declineDetectedDeviceButton";
    // A modeless alert lets disconnection and preference changes invalidate it.
    alert.window.delegate = self;
    [alert.window center];
    [NSApp activateIgnoringOtherApps:YES];
    [alert.window makeKeyAndOrderFront:nil];
}

- (void)dismissConnectionPrompt {
    [self.connectionAlert.window orderOut:nil];
    self.connectionAlert.window.delegate = nil;
    self.connectionAlert = nil;
    self.pendingDeviceUID = nil;
    self.pendingDeviceID = nil;
    self.connectionPromptGeneration++;
}

- (void)enableDetectedDevice:(id)sender {
    if (sender && sender != self.connectionAlert.buttons.firstObject) return;
    NSString *uid = self.pendingDeviceUID;
    NSUInteger generation = self.connectionPromptGeneration;
    [self refreshDevices];
    if (!uid.length || generation != self.connectionPromptGeneration ||
        ![uid isEqualToString:self.pendingDeviceUID] || !self.automaticDetectionEnabled ||
        self.quitting || (self.audio.running && !self.audio.usesSystemVolume) || self.performingStart) return;
    [self activateDeviceUID:uid];
}

- (void)declineDetectedDevice:(id)sender {
    if (sender && (self.connectionAlert.buttons.count < 2 || sender != self.connectionAlert.buttons[1])) return;
    [self dismissConnectionPrompt];
    [self refreshDevices];
    [self updateUI];
}

- (void)saveSelectedDevice {
    [NSUserDefaults.standardUserDefaults setObject:self.rememberedUID forKey:UVDevicePreference];
}

- (NSString *)shortStatus {
    if (self.performingStart) return UVL(@"正在连接…");
    if (self.audio.running) return self.audio.muted ? UVL(@"已静音") : UVPercentString(self.audio.volume);
    if (self.pendingDeviceUID.length) return UVL(@"音箱已连接，等待启用。");
    if (![self selectedDevice]) {
        if ([self activationDevice]) return UVL(@"音箱已连接，等待启用。");
        if (self.knownDevices.count) return UVL(@"请选择输出设备");
        if (!self.selectedUID.length) return UVL(@"未找到输出设备");
        return UVL(@"音箱未连接");
    }
    NSString *error = self.audio.lastErrorKey;
    if (error.length) {
        if ([error containsString:@"系统音频录制"] && [error containsString:@"允许"])
            return UVL(@"请允许系统音频录制");
        return UVL(@"连接失败，点重试");
    }
    return UVL(@"音量控制已暂停");
}

- (void)updateKeyboardSettings {
    if (!self.settingsController) return;
    [self.settingsController updateKeyboardActive:self.mediaKeys.active
                                  needsPermission:!self.audio.usesSystemVolume && self.mediaKeys.needsPermission
                                      routeOwned:self.mediaKeyRouteOwned
                                       confirmed:self.mediaKeyConfirmed
                                     systemVolume:self.audio.usesSystemVolume];
}

- (void)updateUI {
    if (!self.panel) return;
    BOOL running = self.audio.running;
    // Snapshot ownership once per redraw, not once per application row.
    BOOL ownsOutput = running && self.audio.ownsDefaultOutput;
    BOOL captureKeys = ownsOutput && !self.audio.usesSystemVolume;
    if (!captureKeys && (self.mediaKeyRouteOwned || self.mediaKeys.enabled || self.mediaKeys.active))
        [self stopKeyboardControl];
    self.mediaKeyRouteOwned = captureKeys;
    self.mediaKeys.enabled = captureKeys && !self.smokeTest;
    if (self.settingsController.window.visible) [self updateKeyboardSettings];
    if (self.panelClosing) return;
    BOOL editable = ownsOutput || self.smokeTest;
    if (!self.volumeSlider.trackingGesture) self.volumeSlider.doubleValue = self.audio.volume * 100;
    self.volumeSlider.enabled = editable;
    self.muteButton.enabled = editable;
    self.panel.title = UVL(@"Volo");
    self.volumeSlider.accessibilityLabel = UVL(@"音量");
    self.statusItem.button.accessibilityLabel = UVL(@"Volo");
    self.volumeSlider.toolTip = [NSString stringWithFormat:UVL(@"音量 %@"), UVPercentString(self.audio.volume)];
    self.volumeSlider.needsDisplay = YES;
    BOOL silent = self.audio.muted || self.audio.volume == 0;
    NSString *symbol = silent ? @"speaker.slash.fill" : self.audio.volume < 0.34f ? @"speaker.wave.1.fill" : @"speaker.wave.2.fill";
    NSImage *speaker = [NSImage imageWithSystemSymbolName:symbol accessibilityDescription:nil];
    self.muteButton.image = [speaker imageWithSymbolConfiguration:[NSImageSymbolConfiguration configurationWithPointSize:13 weight:NSFontWeightMedium]];
    self.muteButton.accessibilityLabel = self.audio.muted ? UVL(@"取消静音") : UVL(@"静音");
    self.muteButton.toolTip = self.muteButton.accessibilityLabel;
    NSString *status = [self shortStatus];
    self.statusItem.button.image = UVStatusImage(silent);
    NSDictionary *device = [self activationDevice];
    NSString *deviceName = device[@"name"] ?: UVL(@"Volo");
    NSString *outputName = running ? self.audio.deviceName : deviceName;
    self.statusItem.button.toolTip = [NSString stringWithFormat:UVL(@"%@ · %@\n点击调音量，右键更多选项"), UVIsolateText(outputName), status];
    self.statusItem.button.accessibilityValue = status;
    BOOL needsStatus = (!running || (self.audio.usesSystemVolume && device)) && !self.smokeTest;
    self.errorLabel.hidden = !needsStatus;
    self.retryButton.hidden = !needsStatus;
    self.errorLabel.stringValue = status;
    self.errorLabel.toolTip = self.audio.lastError.length ? self.audio.lastError : status;
    BOOL retrying = (self.audio.lastErrorKey.length && [device[@"uid"] isEqual:self.selectedUID]) ||
        [device[@"uid"] isEqual:self.failedOutputUID];
    if (needsStatus && device && (running || !retrying) && !self.performingStart) {
        self.errorLabel.stringValue = deviceName;
        self.errorLabel.toolTip = deviceName;
    }
    self.retryButton.title = !device ? UVL(@"设备") : retrying ? UVL(@"重试") : UVL(@"启用");
    self.retryButton.toolTip = device ? [NSString stringWithFormat:UVL(@"为「%@」启用音量控制？"), UVIsolateText(deviceName)] : UVL(@"输出设备");
    self.retryButton.accessibilityHelp = self.retryButton.toolTip;
    self.retryButton.enabled = !self.performingStart;
    self.settingsButton.accessibilityLabel = UVL(@"设置…");
    self.settingsButton.toolTip = self.settingsButton.accessibilityLabel;
    NSUserInterfaceLayoutDirection direction = UVIsRightToLeft() ? NSUserInterfaceLayoutDirectionRightToLeft : NSUserInterfaceLayoutDirectionLeftToRight;
    if (self.panelContent.userInterfaceLayoutDirection != direction) {
        self.panelContent.userInterfaceLayoutDirection = direction;
        self.panelContent.needsDisplay = YES;
    }
    self.applicationsContent.userInterfaceLayoutDirection = self.panelContent.userInterfaceLayoutDirection;
    // The scroller stays on the right so a change in language never shifts faders.
    self.applicationsScroll.userInterfaceLayoutDirection = NSUserInterfaceLayoutDirectionLeftToRight;
    self.volumeSlider.userInterfaceLayoutDirection = NSUserInterfaceLayoutDirectionLeftToRight;
    self.outputButton.title = running && outputName.length ? outputName : UVL(@"输出设备");
    self.outputButton.toolTip = running ? outputName : UVL(@"输出设备");
    self.outputButton.accessibilityLabel = UVL(@"输出设备");
    self.outputButton.accessibilityValue = running ? outputName : @"";
    self.outputButton.enabled = !self.performingStart;
    if (self.outputButton.listPanel && (self.performingStart || ![self.displayedOutputs isEqual:self.knownDevices])) {
        [self.outputButton dismissChoices];
    }
    [self updateModeControls];
    [self.outputPane layoutChannel];
    UVLocalizeTextField(self.errorLabel, NO, NO);
    UVLocalizeTextField(self.emptyApplicationsLabel, NO, NO);
    UVLocalizeTextField(self.mixerHintLabel, NO, NO);
    self.masterValueLabel.stringValue = running || self.smokeTest ? UVPercentString(self.audio.volume) : @"—";
    self.masterValueLabel.textColor = self.audio.muted ? UVGlassSecondaryColor() : NSColor.labelColor;
    self.muteButton.state = self.audio.muted ? NSControlStateValueOn : NSControlStateValueOff;
    self.muteButton.contentTintColor = self.audio.muted ? UVMixerAccentColor() : NSColor.labelColor;
    self.volumeSlider.trackFillColor = self.audio.muted ? NSColor.tertiaryLabelColor : UVMixerAccentColor();
    self.volumeSlider.accessibilityHelp = self.audio.muted ? UVL(@"总音量已静音") : UVL(@"所有应用随总音量调整");
    CGFloat retryWidth = MAX(44, self.retryButton.intrinsicContentSize.width);
    self.errorLabel.frame = UVLocalizedRect(NSMakeRect(14, 79, 300 - retryWidth - 36, 18), 300);
    self.retryButton.frame = UVLocalizedRect(NSMakeRect(300 - retryWidth - 12, 74, retryWidth, 26), 300);
    CGFloat sectionTop = needsStatus ? 137 : 107;
    [self updateApplicationRowsAtY:sectionTop ownsOutput:ownsOutput];
    [self writeDiagnostics];
}

- (BOOL)trackingAnySlider {
    if (self.volumeSlider.trackingGesture || self.inputPane.level.trackingGesture) return YES;
    for (UVApplicationRow *row in self.applicationRows.allValues) if (row.slider.trackingGesture) return YES;
    return NO;
}

- (void)sliderGestureEnded {
    // A USB disconnect must not redirect the remainder of a drag to the Mac.
    if (!self.audio.running && !self.performingStart) [self refreshDevices];
    [self updateUI];
}

- (void)updateApplicationRowsAtY:(CGFloat)top ownsOutput:(BOOL)ownsOutput {
    if (self.panelClosing) return;
    // Keep rows fixed during a drag, including if an application exits mid-gesture.
    if ([self trackingAnySlider]) return;
    // The last process snapshot no longer describes the selected output
    // after stopping. Keep saved levels in the controller, not disabled rows.
    NSArray<NSDictionary *> *applications = self.audio.running ? (self.audio.applications ?: @[]) : @[];
    NSMutableSet *ids = [NSMutableSet set];
    CGFloat y = 0;
    for (NSDictionary *application in applications) {
        NSString *identifier = application[@"id"];
        if (!identifier.length) continue;
        [ids addObject:identifier];
        UVApplicationRow *row = self.applicationRows[identifier];
        if (!row) {
            row = [[UVApplicationRow alloc] initWithFrame:NSMakeRect(0, y, 276, 48)];
            row.applicationID = identifier;
            __weak UVAppDelegate *weakSelf = self;
            __weak UVApplicationRow *weakRow = row;
            row.slider.gestureEnded = ^{
                UVApplicationRow *current = weakRow;
                if (current.slider.changedDuringGesture)
                    [weakSelf playFeedbackForApplication:current.applicationID];
                [weakSelf sliderGestureEnded];
            };
            row.slider.target = self;
            row.slider.action = @selector(applicationVolumeChanged:);
            row.slider.accessibilityIdentifier = [@"applicationVolume." stringByAppendingString:identifier];
            row.muteButton.target = self;
            row.muteButton.action = @selector(applicationMuteChanged:);
            row.muteButton.accessibilityIdentifier = [@"applicationMute." stringByAppendingString:identifier];
            NSURL *url = [NSWorkspace.sharedWorkspace URLForApplicationWithBundleIdentifier:application[@"bundleID"] ?: @""];
            row.icon.image = url ? [NSWorkspace.sharedWorkspace iconForFile:url.path] :
                [NSImage imageWithSystemSymbolName:@"app.dashed" accessibilityDescription:nil];
            [self.applicationsContent addSubview:row];
            self.applicationRows[identifier] = row;
        }
        [row applyLocalizedLayout];
        CGFloat rowTop = y;
        BOOL muted = [application[@"muted"] boolValue];
        BOOL active = [application[@"active"] boolValue];
        BOOL enabled = ownsOutput && [application[@"controllable"] boolValue];
        float volume = [application[@"volume"] floatValue];
        row.nameLabel.stringValue = application[@"name"] ?: identifier;
        row.nameLabel.toolTip = row.nameLabel.stringValue;
        row.slider.doubleValue = volume * 100;
        row.slider.enabled = enabled;
        row.muteButton.enabled = enabled;
        row.slider.accessibilityLabel = [NSString stringWithFormat:UVL(@"%@ 音量"), UVIsolateText(row.nameLabel.stringValue)];
        BOOL applied = !application[@"applied"] || [application[@"applied"] boolValue];
        BOOL hasError = [application[@"error"] length] > 0;
        NSString *state = muted ? UVL(@"已静音") : active ? UVL(@"正在播放") : UVL(@"未在播放");
        if (hasError) state = UVL(@"独立控制未生效");
        else if (!enabled) state = active ? UVL(@"未输出到当前设备") : UVL(@"未在播放");
        else if (!applied) state = UVL(@"独立控制未生效");
        BOOL showsIssue = self.audio.running && (hasError || (enabled && !applied));
        row.stateLabel.hidden = !showsIssue;
        row.frame = NSMakeRect(0, rowTop, 276, showsIssue ? 64 : 48);
        y += row.frame.size.height;
        row.stateLabel.stringValue = state;
        row.slider.toolTip = [NSString stringWithFormat:@"%@ · %@", UVIsolateText(row.nameLabel.stringValue), hasError ? application[@"error"] : state];
        row.slider.accessibilityHelp = row.slider.toolTip;
        row.stateLabel.toolTip = hasError ? application[@"error"] : state;
        row.stateLabel.textColor = hasError ? UVMixerWarningColor() : UVGlassSecondaryColor();
        [row displayVolume:volume muted:muted masterMuted:self.audio.muted applied:applied || !showsIssue];
    }
    for (NSString *identifier in self.applicationRows.allKeys) {
        if (![ids containsObject:identifier]) {
            UVApplicationRow *row = self.applicationRows[identifier];
            if (self.panel.firstResponder == row.slider || self.panel.firstResponder == row.muteButton)
                [self.panel makeFirstResponder:self.volumeSlider.enabled ? self.volumeSlider : self.retryButton];
            row.slider.enabled = NO;
            row.muteButton.enabled = NO;
            [row removeFromSuperview];
            [self.applicationRows removeObjectForKey:identifier];
        }
    }
    self.applicationsScroll.accessibilityLabel = UVL(@"应用音量");
    self.resetApplicationsButton.title = @"";
    self.resetApplicationsButton.accessibilityLabel = UVL(@"全部恢复 100%");
    self.resetApplicationsButton.toolTip = self.resetApplicationsButton.accessibilityLabel;
    self.resetApplicationsButton.enabled = ownsOutput && applications.count > 0;
    CGFloat listHeight = !self.audio.running && applications.count == 0 ? 0 : MAX(40, MIN(240, y));
    self.applicationsScroll.hidden = applications.count == 0;
    self.applicationsScroll.frame = NSMakeRect(12, top, 276, listHeight);
    self.applicationsContent.frame = NSMakeRect(0, 0, 276, MAX(listHeight, y));
    self.emptyApplicationsLabel.hidden = applications.count != 0 || !self.audio.running;
    self.emptyApplicationsLabel.stringValue = self.audio.running ? UVL(@"未在播放") : [self shortStatus];
    self.emptyApplicationsLabel.toolTip = self.audio.running ? UVL(@"播放音乐或视频后，应用会显示在这里。") : UVL(@"启用音量控制后，播放音乐或视频以显示应用。");
    if (self.audio.masterOnly) {
        self.emptyApplicationsLabel.stringValue = UVL(@"当前模式仅支持总音量");
        self.emptyApplicationsLabel.toolTip = self.emptyApplicationsLabel.stringValue;
    }
    self.emptyApplicationsLabel.alignment = NSTextAlignmentCenter;
    CGFloat contentHeight = ceil([self.emptyApplicationsLabel.cell cellSizeForBounds:NSMakeRect(0, 0, 264, CGFLOAT_MAX)].height);
    self.emptyApplicationsLabel.frame = NSMakeRect(18, top + MAX(0, (listHeight-contentHeight)/2), 264, contentHeight);
    // Keep a failure associated with its source and clear it after an observed
    // backend failure has recovered, or the source has disappeared.
    if (self.applicationActionErrorID.length) {
        NSDictionary *source = nil;
        for (NSDictionary *application in applications)
            if ([application[@"id"] isEqual:self.applicationActionErrorID]) source = application;
        if ([source[@"error"] length]) self.applicationErrorObservedInBackend = YES;
        else if (!source || self.applicationErrorObservedInBackend) {
            self.applicationActionError = nil;
            self.applicationActionErrorID = nil;
            self.applicationErrorObservedInBackend = NO;
        }
    }
    NSString *errorMessage = self.audio.applicationSafetyError.length ? self.audio.applicationSafetyError : self.applicationActionError;
    if (!errorMessage.length && self.audio.usesSystemVolume && self.audio.lastError.length) errorMessage = self.audio.lastError;
    if (!errorMessage.length) errorMessage = self.outputError;
    self.mixerHintLabel.stringValue = errorMessage ?: @"";
    self.mixerHintLabel.hidden = !errorMessage.length;
    self.mixerHintLabel.textColor = UVMixerWarningColor();
    CGFloat footer = top + listHeight + 6;
    CGFloat hintHeight = errorMessage.length ? MAX(32, [self.mixerHintLabel.cell cellSizeForBounds:NSMakeRect(0, 0, 272, CGFLOAT_MAX)].height) : 0;
    self.mixerHintLabel.frame = NSMakeRect(14, footer, 272, hintHeight);
    self.mixerHintLabel.toolTip = errorMessage;
    footer += hintHeight ? hintHeight + 10 : 0;
    self.applicationsTitle.stringValue = UVL(@"应用音量");
    self.applicationsTitle.toolTip = self.applicationsTitle.stringValue;
    UVLocalizeTextField(self.applicationsTitle, NO, NO);
    self.applicationsTitle.frame = UVLocalizedRect(NSMakeRect(16, top - 23, 194, 17), 300);
    self.browserVolumeButton.title = @"";
    self.browserVolumeButton.accessibilityLabel = UVL(@"网页音量…");
    self.browserVolumeButton.toolTip = self.browserVolumeButton.accessibilityLabel;
    self.browserVolumeButton.frame = UVLocalizedRect(NSMakeRect(229, top - 30, 28, 28), 300);
    self.resetApplicationsButton.frame = UVLocalizedRect(NSMakeRect(261, top - 30, 28, 28), 300);
    self.browserVolumeButton.contentTintColor = UVGlassSecondaryColor();
    self.resetApplicationsButton.contentTintColor = UVGlassSecondaryColor();
    self.outputPane.frame = NSMakeRect(0, 46, 300, footer);
    [self resizePanel];
}

- (void)resizePanel {
    NSView *pane = self.showingInput ? self.inputPane : self.outputPane;
    NSSize wantedSize = NSMakeSize(300, NSMaxY(pane.frame));
    if (!NSEqualSizes(self.panel.contentView.bounds.size, wantedSize)) {
        [self.panel setContentSize:wantedSize];
        [self.panel.contentView layoutSubtreeIfNeeded];
        if (self.panel.visible) [self positionPanel];
    }
}

- (void)applicationVolumeChanged:(UVSlider *)sender {
    [self cancelPendingFeedback];
    if (!self.audio.ownsDefaultOutput) { [self updateUI]; return; }
    UVApplicationRow *row = (UVApplicationRow *)sender.superview;
    NSError *error = nil;
    BOOL changed = [self.audio setApplicationVolume:sender.floatValue / 100 forID:row.applicationID error:&error];
    self.applicationActionError = changed ? nil : error.localizedDescription;
    self.applicationActionErrorID = changed ? nil : row.applicationID;
    self.applicationErrorObservedInBackend = NO;
    if (sender.trackingGesture) sender.changedDuringGesture = changed;
    else if (changed) [self scheduleFeedbackForApplication:row.applicationID];
    if (!changed) {
        for (NSDictionary *application in self.audio.applications) {
            if ([application[@"id"] isEqual:row.applicationID]) {
                sender.doubleValue = [application[@"volume"] floatValue] * 100;
                break;
            }
        }
    }
    if (sender.trackingGesture && changed) {
        [row displayVolume:sender.floatValue / 100 muted:NO masterMuted:self.audio.muted applied:YES];
        return;
    }
    [self updateUI];
}

- (void)applicationMuteChanged:(NSButton *)sender {
    [self cancelPendingFeedback];
    if (!self.audio.ownsDefaultOutput) { [self updateUI]; return; }
    UVApplicationRow *row = (UVApplicationRow *)sender.superview;
    for (NSDictionary *application in self.audio.applications) {
        if (![application[@"id"] isEqual:row.applicationID]) continue;
        NSError *error = nil;
        BOOL changed = [self.audio setApplicationMuted:![application[@"muted"] boolValue] forID:row.applicationID error:&error];
        self.applicationActionError = changed ? nil : error.localizedDescription;
        self.applicationActionErrorID = changed ? nil : row.applicationID;
        self.applicationErrorObservedInBackend = NO;
        break;
    }
    [self updateUI];
}

- (void)resetApplications:(id)sender {
    (void)sender;
    [self cancelPendingFeedback];
    if (!self.audio.ownsDefaultOutput) { [self updateUI]; return; }
    [self.audio resetApplicationVolumes];
    self.applicationActionError = nil;
    self.applicationActionErrorID = nil;
    self.applicationErrorObservedInBackend = NO;
    [self updateUI];
}

- (void)showBrowserVolume:(id)sender {
    (void)sender;
    [self closePanel];
    NSAlert *alert = [[NSAlert alloc] init];
    alert.messageText = UVL(@"单独控制网页音量");
    alert.informativeText = UVL(@"Chrome / Edge 116+：打开扩展管理页，开启开发者模式，选择“加载已解压的扩展程序”，加载下方文件夹。然后在要调节的网页点击扩展图标，启用标签页控制。每个标签页可独立调节，仍受本应用的总音量影响。Safari 暂只支持整个浏览器的音量。");
    [alert addButtonWithTitle:UVL(@"打开扩展文件夹")];
    [alert addButtonWithTitle:UVL(@"关闭")];
    if ([alert runModal] == NSAlertFirstButtonReturn) {
        NSURL *folder = [NSBundle.mainBundle.resourceURL URLByAppendingPathComponent:@"BrowserExtension" isDirectory:YES];
        if (folder && [NSFileManager.defaultManager fileExistsAtPath:folder.path])
            [NSWorkspace.sharedWorkspace openURL:folder];
    }
}

- (void)poll:(NSTimer *)timer {
    (void)timer;
    self.tick++;
    BOOL periodic = self.tick % 4 == 0;
    if (self.showingInput && self.panelWantedVisible && !self.inputPane.level.trackingGesture) {
        [self.inputPane refreshDevices:periodic];
    }
    BOOL refresh = periodic && !self.performingStart &&
        (self.audio.running || (!self.smokeTest && (!self.monitoringDevices || self.retrySystemOutput)));
    NSArray *previousDevices = self.knownDevices;
    if (refresh) [self refreshDevices];
    BOOL native = self.audio.usesSystemVolume;
    BOOL systemChanged = native && !self.volumeSlider.trackingGesture && [self.audio refreshSystemVolume];
    if (periodic && self.audio.running && !native && !self.smokeTest) {
        if (self.mediaKeys.active && self.mediaKeys.needsPermission) [self stopKeyboardControl];
        else if (!self.mediaKeys.active && self.audio.ownsDefaultOutput) {
            self.mediaKeyConfirmed = NO;
            [self.mediaKeys start];
        }
    }
    if (self.panel.visible && !self.volumeSlider.trackingGesture) [self positionPanel];
    // Audio/device observers and actions redraw on changes. Don't re-layout a
    // hidden mixer or run settings layout on every half-second idle tick.
    if (systemChanged || (refresh && ![previousDevices isEqual:self.knownDevices]) ||
        self.mediaKeyRouteOwned != (!native && self.audio.ownsDefaultOutput)) [self updateUI];
    else if (periodic && self.settingsController.window.visible) [self updateKeyboardSettings];
}

- (void)saveVolumeState {
    if (self.audio.usesSystemVolume) return;
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    [defaults setFloat:self.audio.volume forKey:UVVolumePreference];
    if (!self.audio.applicationSafetyError.length)
        [defaults setBool:self.audio.muted forKey:UVMutePreference];
}

- (void)enableMediaKeys:(id)sender {
    (void)sender;
    if (self.audio.usesSystemVolume) return;
    if (self.mediaKeys.needsPermission) [self.mediaKeys requestPermission];
    // A healthy-looking tap does not prove the keyboard reaches us. An
    // explicit retry replaces it without restarting audio or prompting again.
    if (self.audio.ownsDefaultOutput && !self.smokeTest) {
        self.mediaKeyConfirmed = NO;
        self.mediaChangedKeys = 0;
        [self.mediaKeys retry];
    }
    [self updateUI];
}

- (void)prepareSettings {
    if (self.settingsController) { [self updateKeyboardSettings]; return; }
    self.settingsController = [[UVSettingsController alloc] init];
    __weak UVAppDelegate *weakSelf = self;
    self.settingsController.feedbackChanged = ^{
        [weakSelf cancelPendingFeedback];
        [weakSelf writeDiagnostics];
    };
    self.settingsController.keyboardPermissionRequested = ^{ [weakSelf enableMediaKeys:nil]; };
    self.settingsController.automaticDetectionChanged = ^{ [weakSelf automaticDetectionChanged]; };
    [self updateKeyboardSettings];
}

- (void)showSettings:(id)sender {
    (void)sender;
    [self closePanel];
    [self prepareSettings];
    [self.settingsController show];
}

- (void)showAbout:(id)sender {
    (void)sender;
    [self closePanel];
    [self prepareSettings];
    [self.settingsController showAbout];
}

- (void)showVolume:(id)sender {
    (void)sender;
    // Capture the trigger before dispatch; keyboard menu commands stay instant.
    BOOL animated = [self shouldAnimateInterface];
    dispatch_async(dispatch_get_main_queue(), ^{ [self showPopoverAnimated:animated]; });
}

- (void)mediaKeyPressed:(UVMediaKey)key fine:(BOOL)fine {
    if (self.audio.usesSystemVolume || !self.audio.ownsDefaultOutput) return;
    [self cancelPendingFeedback];
    self.mediaKeyActionCount++;
    if (!self.mediaKeyConfirmed) {
        self.mediaKeyConfirmed = YES;
        [self updateKeyboardSettings];
    }
    if (key == UVMediaKeyMute) {
        [self toggleMute:nil];
        return;
    }
    float step = fine ? 1.0f / 64.0f : 1.0f / 16.0f;
    float next = fminf(1, fmaxf(0, self.audio.volume + (key == UVMediaKeyUp ? step : -step)));
    if (fabsf(next - self.audio.volume) > 0.00001f || self.audio.muted) {
        self.mediaChangedKeys |= (1UL << key);
        self.audio.volume = next;
        if (!self.audio.applicationSafetyError.length) self.audio.muted = NO;
        [self saveVolumeState];
        [self updateUI];
    }
}

- (void)mediaKeyReleased:(UVMediaKey)key {
    if (key == UVMediaKeyMute) return;
    NSUInteger bit = 1UL << key;
    if (!(self.mediaChangedKeys & bit)) return;
    self.mediaChangedKeys &= ~bit;
    if (self.audio.ownsDefaultOutput) [self scheduleFeedbackForApplication:nil];
}

- (void)volumeChanged:(id)sender {
    (void)sender;
    [self cancelPendingFeedback];
    if (!self.smokeTest && !self.audio.ownsDefaultOutput) { [self updateUI]; return; }
    self.volumeActionCount++;
    if (self.volumeSlider.trackingGesture) self.volumeSlider.changedDuringGesture = YES;
    self.audio.volume = self.volumeSlider.floatValue / 100;
    if (!self.audio.applicationSafetyError.length && !self.audio.lastErrorKey.length) self.audio.muted = NO;
    [self saveVolumeState];
    if (!self.volumeSlider.trackingGesture) [self scheduleFeedbackForApplication:nil];
    [self updateUI];
}

- (void)cancelPendingFeedback {
    [self.feedbackTimer invalidate];
    self.feedbackTimer = nil;
}

- (void)scheduleFeedbackForApplication:(NSString *)identifier {
    // Wheel, key and accessibility actions can arrive in quick succession.
    // Serialize their previews and never transfer one to a replacement output.
    [self cancelPendingFeedback];
    __weak UVAppDelegate *weakSelf = self;
    __weak UVAudioController *source = self.audio;
    self.feedbackTimer = [NSTimer scheduledTimerWithTimeInterval:0.12 repeats:NO block:^(NSTimer *timer) {
        UVAppDelegate *app = weakSelf;
        if (timer != app.feedbackTimer) return;
        app.feedbackTimer = nil;
        if (app.audio != source) return;
        [app playFeedbackForApplication:identifier];
    }];
}

- (void)commitSliderGesture {
    self.sliderCommitCount++;
    [self playFeedbackForApplication:nil];
    [self writeDiagnostics];
}

- (void)playFeedbackForApplication:(NSString *)identifier {
    if (self.smokeTest || self.quitting || self.performingStart ||
        ![NSUserDefaults.standardUserDefaults boolForKey:UVFeedbackPreference] ||
        ![self.audio playFeedbackForApplication:identifier]) return;
    self.feedbackCount++;
    [self writeDiagnostics];
}

- (void)toggleMute:(id)sender {
    (void)sender;
    if (!self.smokeTest && !self.audio.ownsDefaultOutput) { [self updateUI]; return; }
    [self cancelPendingFeedback];
    if (self.audio.usesSystemVolume) [self.audio refreshSystemVolume];
    self.audio.muted = !self.audio.muted;
    [self saveVolumeState];
    [self updateUI];
}

- (void)startAudioForDevice:(NSDictionary *)device {
    if (self.performingStart || !device || self.quitting) return;
    [self cancelPendingFeedback];
    self.controlPaused = NO;
    self.performingStart = YES;
    self.failedOutputUID = nil;
    self.outputError = nil;
    NSString *uid = device[@"uid"];
    NSNumber *deviceID = device[@"id"];
    NSUInteger generation = ++self.startGeneration;
    [self dismissConnectionPrompt];
    [self updateUI];
    dispatch_async(dispatch_get_main_queue(), ^{
        if (self.quitting || generation != self.startGeneration) return;
        self.knownDevices = [self.audio devices] ?: @[];
        if (![self deviceForUID:uid instance:deviceID]) {
            self.performingStart = NO;
            [self refreshDevices];
            [self updateUI];
            return;
        }
        // Keep attenuated apps on the old device until HAL has started the
        // new one. A slow or denied USB start must not unmute local playback.
        BOOL switching = self.audio.running;
        UVAudioController *next = switching ? [self.audio replacementController] : self.audio;
        NSError *error = nil;
        BOOL started = [next startDeviceUID:uid error:&error];
        if (started) self.selectedUID = uid;
        if (switching && started) {
            [self stopKeyboardControl];
            self.audio.stateChanged = nil;
            self.audio.devicesChanged = nil;
            [self.audio stopMonitoringDevices];
            [self.audio stop];
            self.audio = next;
            [self bindAudioCallbacks];
            [self updateDeviceMonitoring];
        } else if (switching) {
            self.failedOutputUID = uid;
            self.outputError = error.localizedDescription ?: UVL(@"音频启动失败。");
        }
        self.performingStart = NO;
        if (started && !self.audio.usesSystemVolume && self.audio.ownsDefaultOutput && !self.smokeTest)
            [self.mediaKeys start];
        [self updateUI];
    });
}

- (void)retry:(id)sender {
    (void)sender;
    if (self.performingStart || (self.audio.running && !self.audio.usesSystemVolume) || self.quitting) return;
    NSDictionary *offered = [self activationDevice];
    [self refreshDevices];
    NSDictionary *current = [self activationDevice];
    if (!offered && !current) { [self showOutputMenu:nil]; return; }
    // A replacement may have the same UID. Require a fresh click if either
    // the displayed target or its HAL instance changed before activation.
    if (![offered[@"uid"] isEqual:current[@"uid"]] || ![offered[@"id"] isEqual:current[@"id"]]) {
        [self updateUI];
        return;
    }
    [self activateDeviceUID:current[@"uid"]];
}

- (void)chooseDevice:(NSMenuItem *)sender {
    NSString *uid = sender.representedObject;
    if (!uid.length || ([uid isEqualToString:self.selectedUID] && self.audio.running)) return;
    // The menu may stay open while a speaker is unplugged. Validate the
    // requested instance before interrupting playback on the working output.
    [self refreshDevices];
    if (![self deviceForUID:uid instance:sender.tag ? @(sender.tag) : nil]) { [self updateUI]; return; }
    [self activateDeviceUID:uid];
}

- (void)activateDeviceUID:(NSString *)uid {
    NSDictionary *device = [self deviceForUID:uid instance:nil];
    if (self.quitting || !device || (self.audio.running && [self.selectedUID isEqual:uid])) return;
    self.startGeneration++;
    self.performingStart = NO;
    [self dismissConnectionPrompt];
    BOOL local = UVUsesSystemVolume(device);
    if (self.audio.running && !self.audio.usesSystemVolume && !local) {
        [self stopKeyboardControl];
        [self.audio stop];
    }
    self.applicationActionError = nil;
    self.applicationActionErrorID = nil;
    if (!self.audio.running) self.selectedUID = uid;
    if (!local && ![uid isEqual:self.rememberedUID]) {
        self.rememberedUID = uid;
        [self saveSelectedDevice];
    }
    [self startAudioForDevice:device];
}

- (BOOL)confirmRestoringOutputForQuit:(BOOL)quit {
    if (self.audio.usesSystemVolume) {
        BOOL attenuated = NO;
        for (NSDictionary *row in self.audio.applications) {
            if ([row[@"controllable"] boolValue] && ([row[@"muted"] boolValue] ||
                [row[@"volume"] floatValue] < 1)) { attenuated = YES; break; }
        }
        if (!attenuated) return YES;
    }
    NSAlert *alert = [[NSAlert alloc] init];
    alert.messageText = quit ? UVL(@"退出音量控制？") : UVL(@"暂停音量控制？");
    alert.informativeText = UVL(@"音箱将恢复原始音量，请先暂停播放。");
    alert.alertStyle = NSAlertStyleWarning;
    [alert addButtonWithTitle:UVL(@"取消")];
    [alert addButtonWithTitle:quit ? UVL(@"退出") : UVL(@"暂停")];
    [NSApp activateIgnoringOtherApps:YES];
    return [alert runModal] == NSAlertSecondButtonReturn;
}

- (void)toggleAudio:(id)sender {
    (void)sender;
    if (self.audio.running) {
        if (![self confirmRestoringOutputForQuit:NO]) return;
        self.controlPaused = YES;
        self.startGeneration++;
        [self dismissConnectionPrompt];
        [self stopKeyboardControl];
        [self.audio stop];
    } else {
        [self retry:sender];
    }
    [self updateUI];
}

- (NSMenuItem *)menuItem:(NSString *)title action:(SEL)action {
    NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:title action:action keyEquivalent:@""];
    item.target = self;
    return item;
}

- (NSArray<NSMenuItem *> *)outputChoices {
    NSMutableArray *items = [NSMutableArray array];
    for (NSDictionary *device in self.knownDevices) {
        NSMenuItem *item = [self menuItem:device[@"name"] action:@selector(chooseDevice:)];
        item.representedObject = device[@"uid"];
        item.tag = [device[@"id"] integerValue];
        item.state = [device[@"uid"] isEqualToString:self.selectedUID] ? NSControlStateValueOn : NSControlStateValueOff;
        item.enabled = !self.performingStart;
        [items addObject:item];
    }
    if (!items.count) {
        NSMenuItem *empty = [[NSMenuItem alloc] initWithTitle:UVL(@"未找到输出设备") action:nil keyEquivalent:@""];
        empty.enabled = NO;
        [items addObject:empty];
    }
    return items;
}

- (NSMenu *)outputMenu {
    NSMenu *deviceMenu = [[NSMenu alloc] initWithTitle:UVL(@"输出设备")];
    deviceMenu.autoenablesItems = NO;
    for (NSMenuItem *item in [self outputChoices]) [deviceMenu addItem:item];
    return deviceMenu;
}

- (void)showOutputMenu:(id)sender {
    (void)sender;
    if (self.outputButton.listPanel) { [self.outputButton dismissChoices]; return; }
    if (!self.panel.visible) [self showPopover];
    else {
        [self refreshDevices];
        [self updateUI];
    }
    self.displayedOutputs = self.knownDevices;
    NSArray<NSMenuItem *> *items = [self outputChoices];
    [self.knownDevices enumerateObjectsUsingBlock:^(NSDictionary *device, NSUInteger index, BOOL *stop) {
        NSString *symbol = UVDeviceSymbol(device, NO);
        NSString *mode = UVUsesSystemVolume(device) ? UVL(@"系统音量") : UVL(@"软件音量");
        NSMutableArray *details = [NSMutableArray arrayWithObjects:device[@"name"], UVDeviceKind(device), mode, nil];
        if ([device[@"sampleRate"] doubleValue] > 0)
            [details addObject:[NSString stringWithFormat:@"%g kHz", [device[@"sampleRate"] doubleValue] / 1000.0]];
        items[index].toolTip = [details componentsJoinedByString:@" · "];
        items[index].image = [NSImage imageWithSystemSymbolName:symbol accessibilityDescription:nil];
    }];
    [self.outputButton showChoices:items];
}

- (void)showOptionsMenu {
    [self closePanel];
    [self refreshDevices];
    NSMenu *menu = [[NSMenu alloc] initWithTitle:UVL(@"Volo")];
    menu.autoenablesItems = NO;
    NSString *volumeTitle = self.audio.running ? [NSString stringWithFormat:UVL(@"音量 %@%@"), UVPercentString(self.audio.volume), self.audio.muted ? UVL(@" · 已静音") : @""] : [self shortStatus];
    NSMenuItem *status = [self menuItem:volumeTitle action:@selector(showVolume:)];
    status.toolTip = self.audio.lastError;
    [menu addItem:status];
    NSMenuItem *devices = [[NSMenuItem alloc] initWithTitle:UVL(@"输出设备") action:nil keyEquivalent:@""];
    devices.submenu = [self outputMenu];
    [menu addItem:devices];
    [menu addItem:NSMenuItem.separatorItem];
    NSMenuItem *settings = [self menuItem:UVL(@"设置…") action:@selector(showSettings:)];
    settings.keyEquivalent = @",";
    [menu addItem:settings];
    NSMenuItem *control = [self menuItem:self.audio.running ? UVL(@"暂停控制") : UVL(@"启用") action:@selector(toggleAudio:)];
    control.enabled = !self.performingStart && (self.audio.running || [self activationDevice] != nil);
    [menu addItem:control];
    NSMenuItem *quit = [[NSMenuItem alloc] initWithTitle:UVL(@"退出 USB 音量") action:@selector(terminate:) keyEquivalent:@"q"];
    [menu addItem:quit];
    [menu popUpMenuPositioningItem:nil atLocation:NSMakePoint(0, NSHeight(self.statusItem.button.bounds) + 4) inView:self.statusItem.button];
}

- (void)positionPanel {
    // App activation can rearrange menu-bar items; never move beneath a drag.
    if (self.panelClosing || [self trackingAnySlider]) return;
    NSStatusBarButton *button = self.statusItem.button;
    if (!button.window) return;
    NSRect anchor = [button.window convertRectToScreen:[button convertRect:button.bounds toView:nil]];
    NSScreen *screen = button.window.screen ?: NSScreen.mainScreen;
    NSRect visible = screen.visibleFrame;
    NSSize size = self.panel.frame.size;
    CGFloat x = NSMidX(anchor) - size.width / 2;
    x = fmax(NSMinX(visible) + 8, fmin(NSMaxX(visible) - size.width - 8, x));
    CGFloat y = fmin(NSMinY(anchor), NSMaxY(visible)) - size.height - 6;
    [self.panel setFrameOrigin:NSMakePoint(x, y)];
}

- (BOOL)shouldAnimateInterface {
    return UVShouldAnimateInterface(NSApp.currentEvent.type,
        NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion);
}

- (void)setPanelShown:(BOOL)shown { [self setPanelShown:shown animated:[self shouldAnimateInterface]]; }

- (void)setPanelShown:(BOOL)shown animated:(BOOL)animated {
    if (!shown) {
        [self.outputButton dismissChoices];
        [self.inputPane.picker dismissChoices];
    }
    [self.panelFadeTimer invalidate];
    self.panelFadeTimer = nil;
    NSUInteger generation = ++self.panelAnimationGeneration;
    BOOL wasVisible = self.panel.visible;
    self.panelWantedVisible = shown;
    self.panelClosing = !shown && wasVisible;
    if (shown) {
        if (!wasVisible) self.panel.alphaValue = animated ? 0 : 1;
        [self.panel makeKeyAndOrderFront:nil];
    }
    if (!animated || (!shown && !wasVisible)) {
        if (!shown) [self.panel orderOut:nil];
        self.panel.alphaValue = 1;
        self.panelClosing = NO;
        [self writeDiagnostics];
        return;
    }
    // AppKit can skip an occluded window's animator and leave alpha at zero.
    // Use elapsed time so an interrupted fade resumes from the current opacity
    // and always settles on the next tick after a busy main loop.
    CGFloat from = self.panel.alphaValue;
    CFTimeInterval start = CACurrentMediaTime();
    CFTimeInterval duration = shown ? 0.12 : 0.09;
    __weak UVAppDelegate *weakSelf = self;
    self.panelFadeTimer = [NSTimer timerWithTimeInterval:1.0 / 60.0 repeats:YES block:^(NSTimer *timer) {
        UVAppDelegate *app = weakSelf;
        if (!app || app.panelAnimationGeneration != generation) { [timer invalidate]; return; }
        double progress = (CACurrentMediaTime() - start) / duration;
        if (progress < 1) {
            double eased = 1 - pow(1 - progress, 3);
            app.panel.alphaValue = from + ((shown ? 1 : 0) - from) * eased;
            return;
        }
        [timer invalidate];
        app.panelFadeTimer = nil;
        if (!shown) [app.panel orderOut:nil];
        app.panel.alphaValue = 1;
        app.panelClosing = NO;
        [app writeDiagnostics];
    }];
    [NSRunLoop.mainRunLoop addTimer:self.panelFadeTimer forMode:NSRunLoopCommonModes];
}

- (void)motionPreferenceChanged:(NSNotification *)notification {
    (void)notification;
    if (NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion)
        [self setPanelShown:self.panelWantedVisible animated:NO];
}

- (void)showPopover { [self showPopoverAnimated:[self shouldAnimateInterface]]; }

- (void)showPopoverAnimated:(BOOL)animated {
    if (!self.statusItem.button) return;
    if (!self.panelWantedVisible) self.showingInput = NO;
    if (self.panelClosing) [self setPanelShown:YES animated:animated];
    if (!self.performingStart) [self refreshDevices];
    if (self.audio.usesSystemVolume) [self.audio refreshSystemVolume];
    if (self.audio.running && self.audio.ownsDefaultOutput) [self.audio refreshApplications];
    [self updateUI];
    [self positionPanel];
    [NSApp activateIgnoringOtherApps:YES];
    [self setPanelShown:YES animated:animated];
    [self.panel makeFirstResponder:self.volumeSlider];
    self.volumeSlider.focusRingType = NSFocusRingTypeNone;
    // Status-item layout settles after activation, not necessarily in this turn.
    NSUInteger generation = self.panelAnimationGeneration;
    __weak UVAppDelegate *weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        UVAppDelegate *self = weakSelf;
        if (self.panelWantedVisible && self.panel.visible && generation == self.panelAnimationGeneration) { [self positionPanel]; [self writeDiagnostics]; }
    });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.12 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        UVAppDelegate *self = weakSelf;
        if (self.panelWantedVisible && self.panel.visible && generation == self.panelAnimationGeneration) { [self positionPanel]; [self writeDiagnostics]; }
    });
    [self writeDiagnostics];
}

- (void)closePanel {
    if (!self.panel.visible) return;
    BOOL animated = [self shouldAnimateInterface];
    if (self.panelClosing && animated) return;
    [self setPanelShown:NO animated:animated];
}

- (void)statusItemClicked:(id)sender {
    (void)sender;
    if (NSApp.currentEvent.type == NSEventTypeRightMouseUp) [self showOptionsMenu];
    else if (self.panelWantedVisible || (self.panel.visible && !self.panelClosing)) [self closePanel];
    else [self showPopover];
}

- (BOOL)isStatusItemMouseEvent {
    NSEvent *event = NSApp.currentEvent;
    if (event.type != NSEventTypeLeftMouseDown && event.type != NSEventTypeRightMouseDown &&
        event.type != NSEventTypeLeftMouseUp && event.type != NSEventTypeRightMouseUp) return NO;
    NSStatusBarButton *button = self.statusItem.button;
    NSRect rect = [button.window convertRectToScreen:[button convertRect:button.bounds toView:nil]];
    return NSPointInRect(NSEvent.mouseLocation, rect);
}

- (void)windowDidResignKey:(NSNotification *)notification {
    // The status button's mouse-up action owns toggling; don't close on mouse-down.
    if (notification.object == self.panel && ![self isStatusItemMouseEvent]) [self closePanel];
}

- (BOOL)windowShouldClose:(NSWindow *)window {
    if (window == self.connectionAlert.window) {
        [self declineDetectedDevice:nil];
        return NO;
    }
    return YES;
}

- (void)applicationDidResignActive:(NSNotification *)notification {
    (void)notification;
    [self closePanel];
}

- (void)reopen:(NSNotification *)notification { (void)notification; [self showPopover]; }
- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication *)sender { (void)sender; return NO; }
- (BOOL)applicationShouldHandleReopen:(NSApplication *)sender hasVisibleWindows:(BOOL)flag {
    (void)sender; (void)flag;
    [self showPopover];
    return YES;
}

- (NSApplicationTerminateReply)applicationShouldTerminate:(NSApplication *)sender {
    (void)sender;
    if (self.audio.running && !self.quitting && ![self confirmRestoringOutputForQuit:YES]) return NSTerminateCancel;
    self.quitting = YES;
    self.startGeneration++;
    self.deviceRefreshGeneration++;
    [self dismissConnectionPrompt];
    [self.audio stop];
    [self writeDiagnostics];
    return NSTerminateNow;
}

- (void)applicationWillTerminate:(NSNotification *)notification {
    (void)notification;
    [self.timer invalidate];
    [self.panelFadeTimer invalidate];
    [self.feedbackTimer invalidate];
    if (self.localClickMonitor) [NSEvent removeMonitor:self.localClickMonitor];
    if (self.globalClickMonitor) [NSEvent removeMonitor:self.globalClickMonitor];
    [[NSDistributedNotificationCenter defaultCenter] removeObserver:self];
    [NSNotificationCenter.defaultCenter removeObserver:self];
    [NSWorkspace.sharedWorkspace.notificationCenter removeObserver:self];
    self.audio.stateChanged = nil;
    self.audio.devicesChanged = nil;
    [self.audio stopMonitoringDevices];
    [self.mediaKeys stop];
    [self.statusServer stop];
    [self.audio stop];
}

- (NSDictionary *)statusReport {
    NSMutableDictionary *report = [[self.audio diagnostics] mutableCopy] ?: [NSMutableDictionary dictionary];
    report[@"pid"] = @(NSProcessInfo.processInfo.processIdentifier);
    report[@"version"] = [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"] ?: @"development";
    report[@"build"] = [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleVersion"] ?: @"";
    report[@"language"] = UVCurrentLanguage();
    report[@"languageOverride"] = UVLanguageOverride();
    report[@"mediaKeys"] = self.mediaKeys.diagnostics ?: @{};
    NSDictionary *(^rectJSON)(NSRect) = ^NSDictionary *(NSRect rect) {
        return @{@"x":@(rect.origin.x), @"y":@(rect.origin.y), @"width":@(rect.size.width), @"height":@(rect.size.height)};
    };
    NSWindow *sliderWindow = self.volumeSlider.window;
    NSRect sliderScreenRect = sliderWindow ? [sliderWindow convertRectToScreen:[self.volumeSlider convertRect:self.volumeSlider.bounds toView:nil]] : NSZeroRect;
    NSRect knobRect = [self.volumeSlider.cell knobRectFlipped:self.volumeSlider.flipped];
    NSRect knobScreenRect = sliderWindow ? [sliderWindow convertRectToScreen:[self.volumeSlider convertRect:knobRect toView:nil]] : NSZeroRect;
    NSWindow *statusWindow = self.statusItem.button.window;
    NSRect statusScreenRect = statusWindow ? [statusWindow convertRectToScreen:[self.statusItem.button convertRect:self.statusItem.button.bounds toView:nil]] : NSZeroRect;
    NSScreen *screen = sliderWindow.screen ?: statusWindow.screen ?: NSScreen.mainScreen;
    report[@"ui"] = @{
        @"mediaKeysActive":@(self.mediaKeys.active), @"mediaKeysNeedPermission":@(!self.audio.usesSystemVolume && self.mediaKeys.needsPermission),
        @"mediaKeyActionCount":@(self.mediaKeyActionCount),
        @"mediaKeyConfirmed":@(self.mediaKeyConfirmed), @"mediaKeyRouteOwned":@(self.mediaKeyRouteOwned),
        @"automaticDetectionEnabled":@(self.automaticDetectionEnabled),
        @"deviceMonitoringActive":@(self.monitoringDevices),
        @"standby":@(!self.audio.running && !self.performingStart),
        @"connectionPromptVisible":@(self.connectionAlert.window.visible),
        @"settingsVisible":@(self.settingsController.window.visible),
        @"activeTab":self.showingInput ? @"input" : @"output",
        @"mode":@"menu-bar", @"activationPolicy":@(NSApp.activationPolicy),
        @"sliderScreenRect":rectJSON(sliderScreenRect), @"sliderKnobScreenRect":rectJSON(knobScreenRect),
        @"panelScreenRect":rectJSON(self.panel.frame), @"screenFrame":rectJSON(screen.frame),
        @"statusItemScreenRect":rectJSON(statusScreenRect), @"statusIconFrame":rectJSON(statusScreenRect),
        @"selectedUID":self.selectedUID ?: @"", @"selectedDevicePresent":@([self selectedDevice] != nil),
        @"volumePercent":@(self.audio.volume * 100), @"muted":@(self.audio.muted),
        @"running":@(self.audio.running), @"statusItemVisible":@(self.statusItem.visible),
        @"popoverVisible":@(self.panel.visible), @"panelVisible":@(self.panel.visible), @"windowVisible":@(self.panel.visible), @"mainWindowVisible":@NO,
        @"feedbackEnabled":@([NSUserDefaults.standardUserDefaults boolForKey:UVFeedbackPreference]),
        @"feedbackCount":@(self.feedbackCount), @"sliderCommitCount":@(self.sliderCommitCount),
        @"volumeActionCount":@(self.volumeActionCount), @"mouseDownCount":@(self.volumeSlider.mouseDownCount),
        @"trackingSlider":@(self.volumeSlider.trackingGesture),
        @"popoverWidth":@(self.panel.frame.size.width), @"popoverHeight":@(self.panel.frame.size.height)
    };
    return report;
}

- (void)writeDiagnostics {
    if (!self.diagnosticPath.length) return;
    NSDictionary *report = [self statusReport];
    NSData *json = [NSJSONSerialization dataWithJSONObject:report options:NSJSONWritingPrettyPrinted | NSJSONWritingSortedKeys error:nil];
    [json writeToFile:self.diagnosticPath options:NSDataWritingAtomic error:nil];
}
@end

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        NSString *diagnosticPath = nil;
        BOOL smokeTest = NO;
        BOOL showOnLaunch = NO;
        NSAppearanceName appearanceName = nil;
        for (int i = 1; i < argc; i++) {
            NSString *argument = [NSString stringWithUTF8String:argv[i]];
            if ([argument isEqualToString:@"--status"]) return [UVStatusServer printRunningStatus];
            if ([argument isEqualToString:@"--list-inputs"]) {
                UVInputController *input = [UVInputController new];
                [input refresh];
                NSData *json = [NSJSONSerialization dataWithJSONObject:input.devices options:NSJSONWritingPrettyPrinted error:nil];
                fwrite(json.bytes, 1, json.length, stdout);
                fputc('\n', stdout);
                return json ? 0 : 1;
            }
            if ([argument isEqualToString:@"--list-devices"]) {
                UVAudioController *audio = [[UVAudioController alloc] init];
                NSData *json = [NSJSONSerialization dataWithJSONObject:[audio devices] ?: @[] options:NSJSONWritingPrettyPrinted error:nil];
                fwrite(json.bytes, 1, json.length, stdout);
                fputc('\n', stdout);
                return 0;
            }
            if ([argument isEqualToString:@"--diagnostics"] && i + 1 < argc) diagnosticPath = [NSString stringWithUTF8String:argv[++i]];
            if ([argument isEqualToString:@"--smoke-test"]) smokeTest = YES;
            if ([argument isEqualToString:@"--show-popover"]) showOnLaunch = YES;
            if ([argument isEqualToString:@"--appearance"] && i + 1 < argc) {
                NSString *appearance = [NSString stringWithUTF8String:argv[++i]];
                if ([appearance isEqualToString:@"dark"]) appearanceName = NSAppearanceNameDarkAqua;
                else if ([appearance isEqualToString:@"light"]) appearanceName = NSAppearanceNameAqua;
            }
        }
        [NSApplication sharedApplication];
        if (appearanceName) NSApp.appearance = [NSAppearance appearanceNamed:appearanceName];
        NSString *bundleID = NSBundle.mainBundle.bundleIdentifier ?: @"local.lee.USBVolume";
        for (NSRunningApplication *other in [NSRunningApplication runningApplicationsWithBundleIdentifier:bundleID]) {
            if (other.processIdentifier != NSProcessInfo.processInfo.processIdentifier) {
                [[NSDistributedNotificationCenter defaultCenter] postNotificationName:UVShowNotification object:nil userInfo:nil deliverImmediately:YES];
                [other activateWithOptions:0];
                return 0;
            }
        }
        [NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];
        static UVAppDelegate *delegate;
        delegate = [[UVAppDelegate alloc] init];
        delegate.diagnosticPath = diagnosticPath;
        delegate.smokeTest = smokeTest;
        delegate.showOnLaunch = showOnLaunch;
        NSApp.delegate = delegate;
        [NSApp run];
    }
    return 0;
}
