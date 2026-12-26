#import "PickerButton.h"
#import "Glass.h"
#import "Localization.h"

NSColor *UVMixerAccentColor(void) {
    static NSColor *color;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        color = [NSColor colorWithName:@"USBVolumeMixerAccent" dynamicProvider:^NSColor *(NSAppearance *appearance) {
            BOOL dark = UVIsDark(appearance);
            return dark ? [NSColor colorWithSRGBRed:0.46 green:0.74 blue:1 alpha:1] :
                          [NSColor colorWithSRGBRed:0.075 green:0.32 blue:0.78 alpha:1];
        }];
    });
    return color;
}

static const CGFloat UVRowHeight = 30;
static const CGFloat UVPadding = 5;

static NSRect UVPickerRect(NSRect bounds, CGFloat leading, CGFloat trailing) {
    CGFloat width = MAX(0, NSWidth(bounds) - leading - trailing);
    return NSMakeRect(UVIsRightToLeft() ? trailing : leading, 0, width, NSHeight(bounds));
}

static void UVDrawTitle(NSButton *button, NSRect slot, NSColor *ink) {
    NSMutableParagraphStyle *style = [NSMutableParagraphStyle new];
    style.alignment = UVIsRightToLeft() ? NSTextAlignmentRight : NSTextAlignmentLeft;
    style.lineBreakMode = NSLineBreakByTruncatingTail;
    NSDictionary *attributes = @{NSFontAttributeName:button.font, NSForegroundColorAttributeName:ink,
                                 NSParagraphStyleAttributeName:style};
    CGFloat height = ceil([button.title sizeWithAttributes:attributes].height);
    NSRect text = NSMakeRect(NSMinX(slot), NSMidY(slot) - height / 2, NSWidth(slot), height);
    [button.title drawInRect:text withAttributes:attributes];
}

static void UVStrokeMark(NSPoint a, NSPoint b, NSPoint c, NSColor *ink) {
    NSBezierPath *mark = [NSBezierPath bezierPath];
    [mark moveToPoint:a];
    [mark lineToPoint:b];
    [mark lineToPoint:c];
    mark.lineWidth = 1.6;
    mark.lineCapStyle = NSLineCapStyleRound;
    mark.lineJoinStyle = NSLineJoinStyleRound;
    [ink setStroke];
    [mark stroke];
}

@interface UVPickerList : NSView
@end
@implementation UVPickerList
- (BOOL)isFlipped { return YES; }
@end

@interface UVPickerRow : NSButton
@property(nonatomic) NSMenuItem *item;
@property(nonatomic) BOOL focused;
@property(nonatomic) NSTrackingArea *tracking;
@end

@interface UVPickerButton ()
@property(nonatomic) NSPanel *listPanel;
@property(nonatomic) NSArray<UVPickerRow *> *rows;
@property(nonatomic) UVPickerRow *focusedRow;
@property(nonatomic) id eventMonitor;
- (void)focusRow:(UVPickerRow *)row;
@end

@implementation UVPickerRow
- (BOOL)isFlipped { return YES; }
- (BOOL)acceptsFirstMouse:(NSEvent *)event { return YES; }
// The symbol belongs to the same click target as the label.
- (NSView *)hitTest:(NSPoint)point { return [super hitTest:point] ? self : nil; }
- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    if (self.tracking) [self removeTrackingArea:self.tracking];
    self.tracking = [[NSTrackingArea alloc] initWithRect:NSZeroRect
        options:NSTrackingMouseEnteredAndExited | NSTrackingActiveAlways | NSTrackingInVisibleRect owner:self userInfo:nil];
    [self addTrackingArea:self.tracking];
}
- (void)mouseEntered:(NSEvent *)event { if (self.enabled) [(UVPickerButton *)self.target focusRow:self]; }
- (void)mouseExited:(NSEvent *)event { if (self.focused) [(UVPickerButton *)self.target focusRow:nil]; }
- (void)drawRect:(NSRect)dirtyRect {
    BOOL checked = self.item.state == NSControlStateValueOn;
    BOOL active = self.focused || self.highlighted;
    NSColor *ink = !self.enabled ? NSColor.disabledControlTextColor : checked ? UVMixerAccentColor() : NSColor.labelColor;
    if (active || checked) {
        NSColor *fill = checked ? [ink colorWithAlphaComponent:active ? 0.18 : 0.10] :
            [ink colorWithAlphaComponent:self.highlighted ? 0.13 : 0.07];
        [fill setFill];
        [[NSBezierPath bezierPathWithRoundedRect:NSInsetRect(self.bounds, 0, 1) xRadius:10 yRadius:10] fill];
    }
    UVDrawTitle(self, UVPickerRect(self.bounds, self.item.image ? 34 : 10, 30), ink);
    if (checked) {
        CGFloat x = UVIsRightToLeft() ? 15 : NSWidth(self.bounds) - 15;
        CGFloat y = NSMidY(self.bounds);
        UVStrokeMark(NSMakePoint(x-4, y), NSMakePoint(x-1, y+3), NSMakePoint(x+4, y-3.5), ink);
    }
}
@end

@implementation UVPickerButton
- (BOOL)isFlipped { return YES; }
- (NSSize)intrinsicContentSize {
    CGFloat text = ceil([self.title sizeWithAttributes:@{NSFontAttributeName:self.font}].width);
    return NSMakeSize(text + (self.compact ? 34 : 42), 26);
}
- (NSRect)titleFrame { return UVPickerRect(self.bounds, self.compact ? 9 : 11, self.compact ? 25 : 31); }
- (NSRect)chevronFrame {
    CGFloat edge = self.compact ? 9 : 12;
    return NSMakeRect(UVIsRightToLeft() ? edge : NSWidth(self.bounds) - edge - 8, NSMidY(self.bounds) - 2, 8, 4);
}
- (void)drawRect:(NSRect)dirtyRect {
    BOOL active = self.listPanel != nil || self.highlighted;
    NSColor *accent = UVMixerAccentColor();
    if (!self.compact || active) {
        NSBezierPath *shape = [NSBezierPath bezierPathWithRoundedRect:NSInsetRect(self.bounds, 0.5, 0.5) xRadius:10 yRadius:10];
        if (!self.compact) UVDrawGlassCapsule(self.bounds, 10, YES);
        if (active) {
            [[accent colorWithAlphaComponent:0.12] setFill];
            [shape fill];
        }
    }
    NSColor *ink = !self.enabled ? NSColor.disabledControlTextColor : active ? accent : NSColor.labelColor;
    UVDrawTitle(self, self.titleFrame, ink);
    NSRect mark = self.chevronFrame;
    CGFloat outer = self.listPanel ? NSMaxY(mark) : NSMinY(mark);
    CGFloat inner = self.listPanel ? NSMinY(mark) : NSMaxY(mark);
    UVStrokeMark(NSMakePoint(NSMinX(mark), outer), NSMakePoint(NSMidX(mark), inner), NSMakePoint(NSMaxX(mark), outer),
                 active || !self.enabled ? ink : UVGlassSecondaryColor());
}

- (void)focusRow:(UVPickerRow *)row {
    self.focusedRow.focused = NO;
    self.focusedRow.needsDisplay = YES;
    self.focusedRow = row;
    row.focused = YES;
    row.needsDisplay = YES;
}
- (void)chooseRow:(UVPickerRow *)row {
    if (!row.enabled || ![self.rows containsObject:row]) return;
    NSMenuItem *item = row.item;
    [self dismissChoices];
    if (item.action) [NSApp sendAction:item.action to:item.target from:item];
}
- (void)keyDown:(NSEvent *)event {
    NSString *key = event.charactersIgnoringModifiers;
    unichar c = key.length ? [key characterAtIndex:0] : 0;
    if (self.enabled && (c == NSDownArrowFunctionKey || c == NSUpArrowFunctionKey || c == NSCarriageReturnCharacter)) [self performClick:nil];
    else [super keyDown:event];
}
- (BOOL)handleListEvent:(NSEvent *)event {
    if (event.type == NSEventTypeScrollWheel) return event.window != self.listPanel;
    if (event.type != NSEventTypeKeyDown) {
        if (event.window == self.listPanel) return NO;
        if (event.window == self.window && event.type == NSEventTypeLeftMouseDown &&
            NSPointInRect([self convertPoint:event.locationInWindow fromView:nil], self.bounds)) return NO;
        [self dismissChoices];
        return NO;
    }
    if (event.modifierFlags & NSEventModifierFlagCommand) {
        [self dismissChoices];
        return NO;
    }
    NSString *key = event.charactersIgnoringModifiers;
    unichar c = key.length ? [key characterAtIndex:0] : 0;
    switch (c) {
        case 0x1b: [self dismissChoices]; return YES;
        case NSTabCharacter: case NSBackTabCharacter: [self dismissChoices]; return NO;
        case NSCarriageReturnCharacter: case NSEnterCharacter: case ' ':
            if (self.focusedRow) [self chooseRow:self.focusedRow];
            else [self dismissChoices];
            return YES;
        case NSLeftArrowFunctionKey: case NSRightArrowFunctionKey: return YES;
        case NSHomeFunctionKey: case NSEndFunctionKey:
        case NSDownArrowFunctionKey: case NSUpArrowFunctionKey: {
            BOOL down = c == NSDownArrowFunctionKey || c == NSHomeFunctionKey;
            NSInteger count = self.rows.count;
            NSInteger index = down ? -1 : 0;
            if (c != NSHomeFunctionKey && c != NSEndFunctionKey) {
                if (self.focusedRow) index = [self.rows indexOfObjectIdenticalTo:self.focusedRow];
                else for (NSInteger i = 0; i < count; i++)
                    if (self.rows[i].item.state == NSControlStateValueOn) { index = i; break; }
            }
            for (NSInteger n = 0; n < count; ++n) {
                index = (index + (down ? 1 : -1) + count) % count;
                UVPickerRow *row = self.rows[index];
                if (!row.enabled) continue;
                [row scrollRectToVisible:row.bounds];
                [self focusRow:row];
                break;
            }
            return YES;
        }
        default: return YES; // Do not forward list keystrokes to the volume slider.
    }
}

- (void)showChoices:(NSArray<NSMenuItem *> *)items {
    if (self.listPanel) { [self dismissChoices]; return; }
    if (!self.enabled || !self.window || !items.count) return;
    NSRect anchor = [self.window convertRectToScreen:[self convertRect:self.bounds toView:nil]];
    NSRect screen = self.window.screen.visibleFrame;
    // In the mixer, mirror the trigger's outer inset on the opposite edge.
    CGFloat inset = MIN(NSMinX(anchor) - NSMinX(self.window.frame), NSMaxX(self.window.frame) - NSMaxX(anchor));
    CGFloat width = self.compact ? NSWidth(self.window.frame) - 2 * inset : NSWidth(anchor);
    CGFloat height = MIN(items.count, 7) * UVRowHeight + 2 * UVPadding;
    CGFloat x = UVIsRightToLeft() ? NSMaxX(anchor) - width : NSMinX(anchor);
    CGFloat y = NSMinY(anchor) - height - 4;
    if (!NSIsEmptyRect(screen)) {
        if (y < NSMinY(screen)) y = NSMaxY(anchor) + 4;
        x = MAX(NSMinX(screen), MIN(x, NSMaxX(screen) - width));
        y = MAX(NSMinY(screen), MIN(y, NSMaxY(screen) - height));
    }
    NSPanel *panel = [[NSPanel alloc] initWithContentRect:NSMakeRect(x, y, width, height)
        styleMask:NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel backing:NSBackingStoreBuffered defer:NO];
    panel.releasedWhenClosed = NO;
    panel.level = self.window.level;
    panel.opaque = NO;
    panel.backgroundColor = NSColor.clearColor;
    panel.hasShadow = YES;
    panel.appearance = self.effectiveAppearance;
    panel.animationBehavior = NSWindowAnimationBehaviorNone;
    UVFrostView *surface = [[UVFrostView alloc] initWithFrame:NSMakeRect(0, 0, width, height) radius:15];
    panel.contentView = [surface wrappedInGlass];
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSInsetRect(panel.contentView.bounds, UVPadding, UVPadding)];
    scroll.drawsBackground = NO;
    scroll.hasVerticalScroller = items.count > 7;
    scroll.scrollerStyle = NSScrollerStyleOverlay;
    [surface addSubview:scroll];
    UVPickerList *list = [[UVPickerList alloc] initWithFrame:NSMakeRect(0, 0, scroll.contentSize.width, items.count * UVRowHeight)];
    scroll.documentView = list;
    NSMutableArray *rows = [NSMutableArray array];
    UVPickerRow *selected = nil;
    for (NSMenuItem *item in items) {
        UVPickerRow *row = [UVPickerRow buttonWithTitle:item.title target:self action:@selector(chooseRow:)];
        row.item = item;
        row.bordered = NO;
        row.enabled = item.enabled;
        row.frame = NSMakeRect(0, rows.count * UVRowHeight, NSWidth(list.bounds), UVRowHeight);
        BOOL checked = item.state == NSControlStateValueOn;
        row.font = [NSFont systemFontOfSize:12 weight:checked ? NSFontWeightSemibold : NSFontWeightRegular];
        row.accessibilityLabel = item.title;
        row.accessibilitySelected = checked;
        row.toolTip = item.toolTip ?: item.title;
        row.accessibilityHelp = item.toolTip;
        if (item.image) {
            NSRect icon = NSMakeRect(UVIsRightToLeft() ? NSWidth(row.bounds) - 25 : 9, (UVRowHeight - 16) / 2, 16, 16);
            NSImageView *image = [[NSImageView alloc] initWithFrame:icon];
            image.image = item.image;
            image.contentTintColor = checked ? UVMixerAccentColor() : UVGlassSecondaryColor();
            image.accessibilityElement = NO;
            [row addSubview:image];
        }
        [list addSubview:row];
        [rows addObject:row];
        if (checked && row.enabled) selected = row;
    }
    self.rows = rows;
    if (selected) [selected scrollRectToVisible:selected.bounds];
    self.listPanel = panel;
    self.accessibilityExpanded = YES;
    self.needsDisplay = YES;
    NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
    for (NSString *name in @[NSWindowDidResignKeyNotification, NSWindowWillCloseNotification, NSWindowDidMiniaturizeNotification]) {
        [center addObserver:self selector:@selector(parentDismissed:) name:name object:self.window];
    }
    __weak UVPickerButton *weakSelf = self;
    self.eventMonitor = [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskKeyDown | NSEventMaskScrollWheel | NSEventMaskLeftMouseDown |
        NSEventMaskRightMouseDown | NSEventMaskOtherMouseDown handler:^NSEvent *(NSEvent *event) {
            return [weakSelf handleListEvent:event] ? nil : event;
        }];
    BOOL animate = !NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion;
    panel.alphaValue = animate ? 0 : 1;
    [self.window addChildWindow:panel ordered:NSWindowAbove];
    if (animate) [NSAnimationContext runAnimationGroup:^(NSAnimationContext *context) {
        context.duration = 0.10;
        panel.animator.alphaValue = 1;
    } completionHandler:nil];
}

- (void)parentDismissed:(NSNotification *)notification { [self dismissChoices]; }
- (void)viewWillMoveToWindow:(NSWindow *)newWindow {
    if (newWindow != self.window) [self dismissChoices];
    [super viewWillMoveToWindow:newWindow];
}
- (void)dismissChoices {
    if (!self.listPanel) return;
    [NSNotificationCenter.defaultCenter removeObserver:self name:NSWindowDidResignKeyNotification object:self.window];
    [NSNotificationCenter.defaultCenter removeObserver:self name:NSWindowWillCloseNotification object:self.window];
    [NSNotificationCenter.defaultCenter removeObserver:self name:NSWindowDidMiniaturizeNotification object:self.window];
    if (self.eventMonitor) [NSEvent removeMonitor:self.eventMonitor];
    self.eventMonitor = nil;
    [self.listPanel.parentWindow removeChildWindow:self.listPanel];
    [self.listPanel orderOut:nil];
    self.listPanel = nil;
    self.focusedRow = nil;
    self.rows = nil;
    self.accessibilityExpanded = NO;
    self.needsDisplay = YES;
}
@end
