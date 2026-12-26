#import "MixerControls.h"
#import "Glass.h"
#import "Localization.h"

NSRect UVLocalizedRect(NSRect rect, CGFloat width) {
    if (UVIsRightToLeft()) rect.origin.x = width - NSMaxX(rect);
    return rect;
}

void UVLocalizeTextField(NSTextField *label, BOOL trailing, BOOL externalText) {
    BOOL rtl = UVIsRightToLeft();
    label.userInterfaceLayoutDirection = rtl ? NSUserInterfaceLayoutDirectionRightToLeft : NSUserInterfaceLayoutDirectionLeftToRight;
    label.alignment = rtl != trailing ? NSTextAlignmentRight : NSTextAlignmentLeft;
    label.cell.baseWritingDirection = externalText ? NSWritingDirectionNatural :
        rtl ? NSWritingDirectionRightToLeft : NSWritingDirectionLeftToRight;
}

// Native tracking and focus, with a restrained rollover surface for compact icons.
@implementation UVIconButton
- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    if (self.hoverArea) [self removeTrackingArea:self.hoverArea];
    self.hoverArea = [[NSTrackingArea alloc] initWithRect:NSZeroRect
        options:NSTrackingMouseEnteredAndExited | NSTrackingActiveInKeyWindow | NSTrackingInVisibleRect
        owner:self userInfo:nil];
    [self addTrackingArea:self.hoverArea];
}
- (void)mouseEntered:(NSEvent *)event { self.hovered = YES; self.needsDisplay = YES; }
- (void)mouseExited:(NSEvent *)event { self.hovered = NO; self.needsDisplay = YES; }
- (void)drawRect:(NSRect)dirtyRect {
    if (self.enabled && (self.hovered || self.cell.highlighted || self.state == NSControlStateValueOn)) {
        NSRect disc = NSInsetRect(self.bounds, 1.5, 1.5);
        if (self.state == NSControlStateValueOn) {
            [[UVMixerAccentColor() colorWithAlphaComponent:self.hovered ? 0.21 : 0.13] setFill];
            [[NSBezierPath bezierPathWithOvalInRect:disc] fill];
        } else {
            UVDrawGlassCapsule(disc, NSHeight(disc)/2, !self.highlighted);
        }
    }
    [super drawRect:dirtyRect];
}
@end

// Keep AppKit hit testing, tracking, value mapping and keyboard accessibility.
// The custom fill ends at the actual knob center, including at 0% and 100%.
@interface UVFaderCell : NSSliderCell
@end
@implementation UVFaderCell
- (void)drawBarInside:(NSRect)rect flipped:(BOOL)flipped {
    BOOL master = self.controlSize != NSControlSizeSmall;
    CGFloat h = master ? 10 : 5;
    NSRect track = NSMakeRect(NSMinX(rect), NSMidY(rect)-h/2, NSWidth(rect), h);
    NSBezierPath *rail = [NSBezierPath bezierPathWithRoundedRect:track xRadius:h/2 yRadius:h/2];
    BOOL dark = UVIsDark(self.controlView.effectiveAppearance);
    BOOL solid = UVPreferSolidSurface();
    CGFloat opacity = solid ? 0.28 : (dark ? 0.18 : 0.12);
    [[NSColor.labelColor colorWithAlphaComponent:opacity] setFill];
    [rail fill];
    CGFloat x = NSMidX([self knobRectFlipped:flipped]);
    NSColor *fill = self.enabled ? [(NSSlider *)self.controlView trackFillColor] : NSColor.tertiaryLabelColor;
    [NSGraphicsContext saveGraphicsState];
    [rail addClip];
    NSRect filled = NSMakeRect(NSMinX(track), NSMinY(track), MAX(0, x - NSMinX(track)), h);
    if (!solid && [fill isEqual:UVMixerAccentColor()]) {
        NSColor *start = dark ? [NSColor colorWithSRGBRed:0.38 green:0.54 blue:1 alpha:1]
                              : [NSColor colorWithSRGBRed:0.16 green:0.32 blue:0.91 alpha:1];
        NSColor *end = dark ? [NSColor colorWithSRGBRed:0.39 green:0.85 blue:1 alpha:1]
                            : [NSColor colorWithSRGBRed:0.02 green:0.62 blue:0.94 alpha:1];
        [[[NSGradient alloc] initWithStartingColor:start endingColor:end] drawInRect:filled angle:0];
    } else {
        [fill setFill];
        NSRectFill(filled);
    }
    if (master && !solid) {
        NSColor *sheen = [NSColor colorWithWhite:1 alpha:0.18];
        [[[NSGradient alloc] initWithStartingColor:sheen endingColor:[sheen colorWithAlphaComponent:0]]
            drawInRect:track angle:flipped ? 90 : -90];
    }
    [NSGraphicsContext restoreGraphicsState];
}
- (void)drawKnob:(NSRect)rect {
    BOOL small = self.controlSize == NSControlSizeSmall;
    CGFloat radius = (small ? 5.5 : 8.5) + (self.highlighted ? 0.75 : 0);
    NSRect frame = NSMakeRect(NSMidX(rect) - radius, NSMidY(rect) - radius, radius*2, radius*2);
    NSBezierPath *thumb = [NSBezierPath bezierPathWithOvalInRect:frame];
    [NSGraphicsContext saveGraphicsState];
    NSShadow *shadow = [NSShadow new];
    shadow.shadowBlurRadius = small ? 2 : 3;
    shadow.shadowOffset = NSMakeSize(0, -0.8);
    shadow.shadowColor = [NSColor colorWithWhite:0 alpha:0.31];
    [shadow set];
    [NSColor.whiteColor setFill];
    [thumb fill];
    [NSGraphicsContext restoreGraphicsState];
    NSColor *base = [NSColor colorWithSRGBRed:0.87 green:0.91 blue:0.97 alpha:1];
    [[[NSGradient alloc] initWithStartingColor:NSColor.whiteColor endingColor:base] drawInBezierPath:thumb angle:75];
    [[NSColor colorWithWhite:0 alpha:0.10] setStroke];
    thumb.lineWidth = 0.5;
    [thumb stroke];
    [NSColor.whiteColor setStroke];
    NSBezierPath *rim = [NSBezierPath bezierPathWithOvalInRect:NSInsetRect(frame, 0.6, 0.6)];
    rim.lineWidth = 0.8;
    [rim stroke];
}
@end

@implementation UVSlider
+ (Class)cellClass { return UVFaderCell.class; }
- (BOOL)becomeFirstResponder {
    self.focusRingType = NSApp.currentEvent.type == NSEventTypeKeyDown ? NSFocusRingTypeDefault : NSFocusRingTypeNone;
    return [super becomeFirstResponder];
}
- (void)mouseDown:(NSEvent *)event {
    if (!self.enabled) return;
    self.mouseDownCount++;
    self.focusRingType = NSFocusRingTypeNone;
    [self.window makeFirstResponder:self];
    self.trackingGesture = YES;
    self.changedDuringGesture = NO;
    // Let the native cell own geometry, hit testing and drag tracking.
    [super mouseDown:event];
    self.trackingGesture = NO;
    if (self.gestureEnded) self.gestureEnded();
}
- (void)setUserValue:(double)value {
    if (!self.enabled) return;
    double clamped = fmax(self.minValue, fmin(self.maxValue, value));
    if (fabs(clamped - self.doubleValue) < 0.0001) return;
    self.doubleValue = clamped;
    [self sendAction:self.action to:self.target];
    self.needsDisplay = YES;
}
- (void)keyDown:(NSEvent *)event {
    self.focusRingType = NSFocusRingTypeDefault;
    NSString *characters = event.charactersIgnoringModifiers;
    if (!characters.length) { [super keyDown:event]; return; }
    unichar key = [characters characterAtIndex:0];
    double step = (event.modifierFlags & NSEventModifierFlagShift) ? 10 : 1;
    BOOL handled = YES;
    switch (key) {
        case NSLeftArrowFunctionKey: case NSDownArrowFunctionKey: [self setUserValue:self.doubleValue - step]; break;
        case NSRightArrowFunctionKey: case NSUpArrowFunctionKey: [self setUserValue:self.doubleValue + step]; break;
        case NSHomeFunctionKey: [self setUserValue:self.minValue]; break;
        case NSEndFunctionKey: [self setUserValue:self.maxValue]; break;
        case 0x1b: [self.window cancelOperation:self]; break;
        default: handled = NO; break;
    }
    self.needsDisplay = YES;
    if (!handled) [super keyDown:event];
}
- (void)scrollWheel:(NSEvent *)event {
    // A vertical gesture in the app list scrolls the list, not a random fader.
    // Option-scroll is an explicit volume adjustment; the master stays scrollable.
    if (self.enclosingScrollView && !(event.modifierFlags & NSEventModifierFlagOption)) {
        [self.enclosingScrollView scrollWheel:event];
        return;
    }
    if (!self.enabled) return;
    CGFloat delta = fabs(event.scrollingDeltaX) > fabs(event.scrollingDeltaY) ? event.scrollingDeltaX : event.scrollingDeltaY;
    [self setUserValue:self.doubleValue + delta * (event.hasPreciseScrollingDeltas ? 0.15 : 1)];
}

@end

@implementation UVModeButton
- (void)drawRect:(NSRect)dirtyRect {
    if (self.highlighted) {
        [[UVMixerAccentColor() colorWithAlphaComponent:0.12] setFill];
        [[NSBezierPath bezierPathWithRoundedRect:self.bounds xRadius:13 yRadius:13] fill];
    }
    NSColor *ink = self.contentTintColor;
    NSMutableParagraphStyle *style = [NSMutableParagraphStyle new];
    style.lineBreakMode = NSLineBreakByTruncatingTail;
    NSDictionary *attrs = @{NSFontAttributeName:self.font, NSForegroundColorAttributeName:ink, NSParagraphStyleAttributeName:style};
    NSSize text = [self.title sizeWithAttributes:attrs];
    text.width = MIN(ceil(text.width), NSWidth(self.bounds) - 30);
    CGFloat start = floor((NSWidth(self.bounds) - text.width - 21) / 2);
    BOOL rtl = UVIsRightToLeft();
    NSImage *icon = [self.image imageWithSymbolConfiguration:[NSImageSymbolConfiguration configurationWithPaletteColors:@[ink]]];
    CGFloat x = start + (rtl ? text.width + 6 : 0);
    NSRect slot = NSMakeRect(x + (15 - icon.size.width) / 2, NSMidY(self.bounds) - icon.size.height / 2, icon.size.width, icon.size.height);
    [icon drawInRect:slot fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1 respectFlipped:YES hints:nil];
    [self.title drawInRect:NSMakeRect(start + (rtl ? 0 : 21), NSMidY(self.bounds) - ceil(text.height)/2,
                                      text.width, ceil(text.height)) withAttributes:attrs];
}
@end

NSString *UVDeviceSymbol(NSDictionary *device, BOOL input) {
    if (input) return [device[@"isBluetooth"] boolValue] ? @"headphones" : @"mic";
    if ([device[@"isBluetooth"] boolValue] || [device[@"isHeadphones"] boolValue]) return @"headphones";
    if ([device[@"isDisplay"] boolValue]) return @"display";
    if ([device[@"isAirPlay"] boolValue]) return @"airplayaudio";
    if ([device[@"isBuiltIn"] boolValue]) return @"laptopcomputer";
    return [device[@"isUSB"] boolValue] ? @"hifispeaker" : @"speaker.wave.2";
}

NSString *UVDeviceKind(NSDictionary *device) {
    if ([device[@"isBluetooth"] boolValue]) return UVL(@"蓝牙");
    if ([device[@"isHeadphones"] boolValue]) return UVL(@"有线");
    if ([device[@"isDisplay"] boolValue]) return UVL(@"显示器");
    if ([device[@"isAirPlay"] boolValue]) return @"AirPlay";
    if ([device[@"isBuiltIn"] boolValue]) return UVL(@"内置");
    return [device[@"isUSB"] boolValue] ? @"USB" : UVL(@"外接");
}

@implementation UVChannelView
- (BOOL)isFlipped { return YES; }
- (instancetype)initWithFrame:(NSRect)frame {
    if ((self = [super initWithFrame:frame])) {
        _picker = [UVPickerButton buttonWithTitle:@"" target:nil action:nil];
        _picker.bordered = NO;
        _picker.compact = YES;
        _picker.font = [NSFont systemFontOfSize:13 weight:NSFontWeightSemibold];
        _valueLabel = [NSTextField labelWithString:@""];
        _valueLabel.font = [NSFont monospacedDigitSystemFontOfSize:16 weight:NSFontWeightSemibold];
        _level = [[UVSlider alloc] initWithFrame:NSZeroRect];
        _level.controlSize = NSControlSizeRegular;
        _level.focusRingType = NSFocusRingTypeNone;
        _level.minValue = 0;
        _level.maxValue = 100;
        _level.continuous = YES;
        _mute = [UVIconButton buttonWithTitle:@"" target:nil action:nil];
        _mute.bordered = NO;
        _mute.imagePosition = NSImageOnly;
        for (NSView *v in @[_picker, _valueLabel, _level, _mute]) [self addSubview:v];
    }
    return self;
}
- (void)drawRect:(NSRect)dirtyRect {
    UVDrawGlassCapsule(NSMakeRect(10, 0, 280, 70), 17, NO);
}
- (void)layoutChannel {
    self.userInterfaceLayoutDirection = UVIsRightToLeft() ? NSUserInterfaceLayoutDirectionRightToLeft : NSUserInterfaceLayoutDirectionLeftToRight;
    self.picker.frame = UVLocalizedRect(NSMakeRect(13, 6, MIN(205, self.picker.intrinsicContentSize.width), 26), 300);
    CGFloat h = ceil(self.valueLabel.font.ascender - self.valueLabel.font.descender);
    self.valueLabel.frame = UVLocalizedRect(NSMakeRect(219, NSMidY(self.picker.frame) - h/2, 60, h), 300);
    UVLocalizeTextField(self.valueLabel, YES, YES);
    self.mute.frame = UVLocalizedRect(NSMakeRect(15, 33, 28, 28), 300);
    self.level.frame = UVLocalizedRect(NSMakeRect(47, 35, 231, 24), 300);
    self.level.userInterfaceLayoutDirection = NSUserInterfaceLayoutDirectionLeftToRight;
    self.level.needsDisplay = YES;
}
@end

@implementation UVInputPane {
    NSDictionary *_displayedInput;
    NSString *_errorKey;
}
- (instancetype)initWithController:(UVInputController *)controller {
    if ((self = [super initWithFrame:NSMakeRect(0, 46, 300, 110)])) {
        _controller = controller;
        self.picker.target = self;
        self.picker.action = @selector(showInputs:);
        self.picker.accessibilityIdentifier = @"inputDeviceButton";
        self.level.target = self;
        self.level.action = @selector(changeGain:);
        self.level.accessibilityIdentifier = @"inputSlider";
        __weak UVInputPane *weakSelf = self;
        self.level.gestureEnded = ^{ [weakSelf refreshDevices:NO]; };
        self.mute.target = self;
        self.mute.action = @selector(toggleMute:);
        self.mute.accessibilityIdentifier = @"inputMuteButton";
        _hint = [NSTextField wrappingLabelWithString:@""];
        _hint.font = [NSFont systemFontOfSize:11];
        _hint.frame = NSMakeRect(15, 78, 270, 32);
        [self addSubview:_hint];
    }
    return self;
}

- (void)refreshDevices:(BOOL)rescan {
    if (self.level.trackingGesture) return;
    NSArray *previous = self.controller.devices;
    if (rescan) [self.controller refresh];
    else [self.controller refreshLevels];
    BOOL replaced = _displayedInput != self.controller.currentDevice && ![_displayedInput isEqual:self.controller.currentDevice];
    if (replaced || ![previous isEqual:self.controller.devices]) {
        [self.picker dismissChoices];
        _errorKey = nil;
    }
    [self updateControls];
}

- (void)updateControls {
    UVInputController *input = self.controller;
    // Keep an entire gesture bound to its original HAL instance.
    if (!self.level.trackingGesture) {
        _displayedInput = input.currentDevice;
        self.level.doubleValue = input.volume * 100;
    }
    self.picker.title = input.currentDevice[@"name"] ?: UVL(@"输入设备");
    self.picker.toolTip = self.picker.title;
    self.picker.accessibilityLabel = UVL(@"输入设备");
    self.picker.accessibilityValue = self.picker.title;
    self.picker.enabled = input.devices.count > 0;
    self.valueLabel.stringValue = input.hasVolume ? UVPercentString(input.volume) : @"—";
    self.valueLabel.textColor = input.muted ? UVGlassSecondaryColor() : NSColor.labelColor;
    self.level.enabled = input.canSetVolume;
    self.level.accessibilityLabel = UVL(@"输入音量");
    self.level.toolTip = input.canSetVolume ? UVL(@"输入音量") : UVL(@"此设备不支持调节输入音量");
    self.level.accessibilityHelp = self.level.toolTip;
    self.level.trackFillColor = input.muted ? NSColor.tertiaryLabelColor : UVMixerAccentColor();
    self.mute.enabled = input.canSetMute;
    self.mute.state = input.muted ? NSControlStateValueOn : NSControlStateValueOff;
    self.mute.contentTintColor = !input.canSetMute ? NSColor.disabledControlTextColor :
        input.muted ? UVMixerAccentColor() : NSColor.labelColor;
    self.mute.image = [NSImage imageWithSystemSymbolName:input.muted ? @"mic.slash.fill" : @"mic.fill" accessibilityDescription:nil];
    self.mute.accessibilityLabel = input.muted ? UVL(@"取消输入静音") : UVL(@"输入静音");
    self.mute.toolTip = input.canSetMute ? self.mute.accessibilityLabel : UVL(@"当前设备不支持静音");
    self.mute.accessibilityHelp = self.mute.toolTip;
    NSString *state = input.canSetVolume ? UVL(@"默认输入") :
        input.canSetMute ? UVL(@"此设备不支持调节输入音量") : UVL(@"仅切换设备");
    if (input.muted) state = UVL(@"已静音");
    self.hint.stringValue = _errorKey ? UVL(_errorKey) : !input.currentDevice ? UVL(@"未找到输入设备") :
        [NSString stringWithFormat:@"%@  ·  %@", UVDeviceKind(input.currentDevice), state];
    self.hint.textColor = _errorKey ? NSColor.systemOrangeColor : UVGlassSecondaryColor();
    self.hint.toolTip = self.hint.stringValue;
    CGFloat hintHeight = ceil([self.hint.cell cellSizeForBounds:NSMakeRect(0, 0, 270, CGFLOAT_MAX)].height);
    self.hint.frame = NSMakeRect(15, 79, 270, hintHeight);
    CGFloat height = NSMaxY(self.hint.frame) + 10;
    if (height != NSHeight(self.frame)) {
        [self setFrameSize:NSMakeSize(300, height)];
        if (self.heightChanged) self.heightChanged();
    }
    UVLocalizeTextField(self.hint, NO, NO);
    [self layoutChannel];
}

- (void)showInputs:(id)sender {
    if (self.picker.listPanel) { [self.picker dismissChoices]; return; }
    [self refreshDevices:YES];
    NSMutableArray *items = [NSMutableArray array];
    for (NSDictionary *device in self.controller.devices) {
        NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:device[@"name"] action:@selector(chooseInput:) keyEquivalent:@""];
        item.representedObject = device;
        item.target = self;
        item.image = [NSImage imageWithSystemSymbolName:UVDeviceSymbol(device, YES) accessibilityDescription:nil];
        item.enabled = [device[@"selectable"] boolValue];
        item.state = [device[@"isDefault"] boolValue] ? NSControlStateValueOn : NSControlStateValueOff;
        [items addObject:item];
    }
    [self.picker showChoices:items];
}
- (void)chooseInput:(NSMenuItem *)sender {
    _errorKey = [self.controller selectDevice:sender.representedObject] ? nil : @"无法切换输入设备";
    [self updateControls];
}
- (void)changeGain:(UVSlider *)sender {
    _errorKey = [self.controller setVolume:sender.floatValue / 100 forDevice:_displayedInput] ? nil : @"无法调节输入音量";
    [self updateControls];
}
- (void)toggleMute:(id)sender {
    _errorKey = [self.controller setMuted:!self.controller.muted forDevice:_displayedInput] ? nil : @"无法调节输入音量";
    [self updateControls];
}
@end
