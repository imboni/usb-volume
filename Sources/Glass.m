#import "Glass.h"
#import <QuartzCore/QuartzCore.h>

BOOL UVIsDark(NSAppearance *appearance) {
    return [[appearance bestMatchFromAppearancesWithNames:@[NSAppearanceNameAqua, NSAppearanceNameDarkAqua]]
        isEqual:NSAppearanceNameDarkAqua];
}

BOOL UVPreferSolidSurface(void) {
    NSWorkspace *workspace = NSWorkspace.sharedWorkspace;
    return workspace.accessibilityDisplayShouldReduceTransparency || workspace.accessibilityDisplayShouldIncreaseContrast;
}

// Small labels and line symbols sit directly over a changing wallpaper.
NSColor *UVGlassSecondaryColor(void) {
    static NSColor *ink;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        ink = [NSColor colorWithName:@"VoloGlassSecondary" dynamicProvider:^NSColor *(NSAppearance *appearance) {
            BOOL dark = UVIsDark(appearance);
            return [NSColor colorWithWhite:dark ? 1.0 : 0.04 alpha:UVPreferSolidSurface() ? 1 : dark ? 0.83 : 0.72];
        }];
    });
    return ink;
}

static NSColor *White(CGFloat opacity) {
    return [NSColor colorWithWhite:1 alpha:opacity];
}

// A narrow highlight along the illuminated edge. A second, softer edge near
// the bottom keeps the contour visible over either a light or a dark window.
static void DrawRim(NSBezierPath *shape, BOOL dark) {
    [NSGraphicsContext saveGraphicsState];
    [shape addClip];
    shape.lineWidth = 1.5;
    [White(dark ? 0.13 : 0.36) setStroke];
    [shape stroke];
    NSGradient *light = [[NSGradient alloc] initWithColors:@[
        White(dark ? 0.60 : 0.94), White(0.02), White(0), White(dark ? 0.16 : 0.44)]];
    CGContextRef context = NSGraphicsContext.currentContext.CGContext;
    CGContextAddPath(context, shape.CGPath);
    CGContextSetLineWidth(context, 1.5);
    CGContextReplacePathWithStrokedPath(context);
    CGContextClip(context);
    [light drawInRect:shape.bounds angle:62];
    [NSGraphicsContext restoreGraphicsState];
}

void UVDrawGlassCapsule(NSRect frame, CGFloat radius, BOOL raised) {
    BOOL dark = UVIsDark(NSAppearance.currentDrawingAppearance);
    NSBezierPath *shape = [NSBezierPath bezierPathWithRoundedRect:NSInsetRect(frame, 0.5, 0.5) xRadius:radius yRadius:radius];
    if (UVPreferSolidSurface()) {
        [(raised ? NSColor.controlBackgroundColor : NSColor.windowBackgroundColor) setFill];
        [shape fill];
        [NSColor.separatorColor setStroke];
        [shape stroke];
        return;
    }
    [NSGraphicsContext saveGraphicsState];
    if (raised) {
        NSShadow *shadow = [NSShadow new];
        shadow.shadowColor = [NSColor colorWithWhite:0 alpha:dark ? 0.25 : 0.13];
        shadow.shadowBlurRadius = 3;
        shadow.shadowOffset = NSMakeSize(0, -1);
        [shadow set];
    }
    NSColor *high = White(raised ? (dark ? 0.20 : 0.91) : (dark ? 0.11 : 0.46));
    NSColor *low = White(raised ? (dark ? 0.09 : 0.53) : (dark ? 0.04 : 0.18));
    [[[NSGradient alloc] initWithStartingColor:high endingColor:low] drawInBezierPath:shape angle:81];
    [NSGraphicsContext restoreGraphicsState];
    DrawRim(shape, dark);
}

@implementation UVFrostView {
    CGFloat _radius;
}
- (instancetype)initWithFrame:(NSRect)frame radius:(CGFloat)radius {
    if ((self = [super initWithFrame:frame])) {
        _radius = radius;
        self.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
        self.wantsLayer = YES;
        [NSWorkspace.sharedWorkspace.notificationCenter addObserver:self selector:@selector(displayOptionsChanged:)
            name:NSWorkspaceAccessibilityDisplayOptionsDidChangeNotification object:nil];
    }
    return self;
}
- (NSView *)wrappedInGlass {
    // Keep a single layer of refraction. Stacking another popover material
    // under the glass removes most of the desktop colour.
#if __MAC_OS_X_VERSION_MAX_ALLOWED >= 260000
    if (@available(macOS 26.0, *)) {
        NSGlassEffectView *glass = [[NSGlassEffectView alloc] initWithFrame:self.bounds];
        glass.cornerRadius = _radius;
        glass.style = NSGlassEffectViewStyleRegular;
        glass.contentView = self;
        // A borderless window owns its shadow. Clip the material's outer
        // shading so it cannot end abruptly at the rectangular window bounds.
        glass.wantsLayer = YES;
        glass.layer.cornerCurve = kCACornerCurveContinuous;
        glass.layer.cornerRadius = _radius;
        glass.layer.masksToBounds = YES;
        return glass;
    }
#endif
    NSVisualEffectView *frost = [[NSVisualEffectView alloc] initWithFrame:self.bounds];
    frost.blendingMode = NSVisualEffectBlendingModeBehindWindow;
    frost.material = NSVisualEffectMaterialPopover;
    frost.state = NSVisualEffectStateActive;
    CGFloat radius = _radius;
    CGFloat side = radius * 2 + 2;
    NSImage *mask = [NSImage imageWithSize:NSMakeSize(side, side) flipped:NO drawingHandler:^BOOL(NSRect bounds) {
        [NSColor.blackColor setFill];
        [[NSBezierPath bezierPathWithRoundedRect:bounds xRadius:radius yRadius:radius] fill];
        return YES;
    }];
    mask.capInsets = NSEdgeInsetsMake(radius, radius, radius, radius);
    mask.resizingMode = NSImageResizingModeStretch;
    frost.maskImage = mask;
    [frost addSubview:self];
    return frost;
}
static void InvalidateSurface(NSView *view) {
    view.needsDisplay = YES;
    for (NSView *child in view.subviews) InvalidateSurface(child);
}
- (void)displayOptionsChanged:(NSNotification *)notification {
    InvalidateSurface(self);
}
- (void)drawRect:(NSRect)dirtyRect {
    NSBezierPath *base = [NSBezierPath bezierPathWithRoundedRect:self.bounds xRadius:_radius yRadius:_radius];
    if (UVPreferSolidSurface()) {
        [NSColor.windowBackgroundColor setFill];
        [base fill];
        [NSColor.separatorColor setStroke];
        [base stroke];
        return;
    }
    BOOL dark = UVIsDark(self.effectiveAppearance);
    NSGradient *wash = [[NSGradient alloc] initWithColors:dark ?
        @[[NSColor colorWithWhite:0.11 alpha:0.43], [NSColor colorWithWhite:0.04 alpha:0.54]] :
        @[White(0.46), White(0.32), White(0.39)]];
    [wash drawInBezierPath:base angle:self.flipped ? 48 : -48];
}
@end
