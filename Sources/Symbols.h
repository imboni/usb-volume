#import <AppKit/AppKit.h>

// One silhouette for the app tile and the monochrome menu bar template.
static inline void UVDrawVolo(NSRect rect, NSColor *ink) {
    const CGFloat heights[] = {6, 14, 20, 11, 6};
    CGFloat unit = NSWidth(rect) / 20;
    CGFloat width = (NSWidth(rect) <= 20 ? 2.35 : 2.55) * unit;
    [ink setFill];
    for (int i = 0; i < 5; ++i) {
        CGFloat h = heights[i] * NSHeight(rect) / 20;
        CGFloat x = NSMinX(rect) + (4*i + 2)*unit;
        NSRect bar = NSMakeRect(x - width/2, NSMidY(rect) - h/2, width, h);
        [[NSBezierPath bezierPathWithRoundedRect:bar xRadius:width/2 yRadius:width/2] fill];
    }
}

static inline NSImage *UVMakeStatusImage(BOOL muted) {
    NSImage *image = [NSImage imageWithSize:NSMakeSize(20, 20) flipped:NO drawingHandler:^BOOL(NSRect bounds) {
        [NSGraphicsContext saveGraphicsState];
        CGContextRef context = NSGraphicsContext.currentContext.CGContext;
        CGContextBeginTransparencyLayer(context, NULL);
        UVDrawVolo(NSInsetRect(bounds, 1, 1), NSColor.blackColor);
        if (muted) {
            // Leave a hairline of negative space on both sides of the mute stroke.
            NSBezierPath *slash = [NSBezierPath bezierPath];
            [slash moveToPoint:NSMakePoint(2.5, 17.5)];
            [slash lineToPoint:NSMakePoint(17.5, 2.5)];
            slash.lineCapStyle = NSLineCapStyleRound;
            slash.lineWidth = 4;
            CGContextSetBlendMode(context, kCGBlendModeClear);
            [slash stroke];
            CGContextSetBlendMode(context, kCGBlendModeNormal);
            [NSColor.blackColor setStroke];
            slash.lineWidth = 1.65;
            [slash stroke];
        }
        CGContextEndTransparencyLayer(context);
        [NSGraphicsContext restoreGraphicsState];
        return YES;
    }];
    image.template = YES;
    return image;
}

static inline NSImage *UVStatusImage(BOOL muted) {
    static NSImage *normal, *silent;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        normal = UVMakeStatusImage(NO);
        silent = UVMakeStatusImage(YES);
    });
    return muted ? silent : normal;
}
