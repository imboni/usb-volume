#import "GlassPreview.h"
#import "../Sources/Glass.h"
#import <ScreenCaptureKit/ScreenCaptureKit.h>

// Opaque test artwork extends beyond every edge of the panel. The thin arcs
// cross the edge so the blur and the transparency can be judged separately.
@interface UVGlassWallpaper : NSView
@end

static NSColor *RGB(unsigned color) {
    return [NSColor colorWithSRGBRed:(color >> 16) / 255.0 green:((color >> 8) & 255) / 255.0
                               blue:(color & 255) / 255.0 alpha:1];
}

@implementation UVGlassWallpaper
- (BOOL)isOpaque { return YES; }
- (void)drawRect:(NSRect)dirtyRect {
    BOOL dark = UVIsDark(self.effectiveAppearance);
    CGFloat w = NSWidth(self.bounds), h = NSHeight(self.bounds);
    [[[NSGradient alloc] initWithColors:dark ?
        @[RGB(0x311356), RGB(0x6653d1), RGB(0x151943)] : @[RGB(0x4f4989), RGB(0x9b91eb), RGB(0xc8e6ff)]]
        drawInRect:self.bounds angle:127];
    NSBezierPath *lagoon = [NSBezierPath bezierPathWithOvalInRect:NSMakeRect(-0.62*w, -0.66*h, 1.55*w, 1.48*h)];
    [[[NSGradient alloc] initWithColors:dark ?
        @[RGB(0x172662), RGB(0x017799), RGB(0x53e7d0)] : @[RGB(0x39409c), RGB(0x5379de), RGB(0x94e6ee)]]
        drawInBezierPath:lagoon angle:147];
    NSBezierPath *sunrise = [NSBezierPath bezierPathWithOvalInRect:NSMakeRect(0.48*w, 0.29*h, 1.15*w, 1.12*h)];
    [[[NSGradient alloc] initWithColors:dark ?
        @[RGB(0x8884f9), RGB(0x6234ae), RGB(0x261143)] : @[RGB(0xffd5b5), RGB(0xf19daa), RGB(0xaa81db)]]
        drawInBezierPath:sunrise angle:40];
    [[NSColor.whiteColor colorWithAlphaComponent:0.45] setStroke];
    for (NSInteger i = 1; i <= 3; ++i) {
        NSBezierPath *line = [NSBezierPath bezierPathWithOvalInRect:NSInsetRect(sunrise.bounds, -6*i, -6*i)];
        line.lineWidth = 0.75;
        [line stroke];
    }
}
@end

static void CaptureFixture(SCShareableContent *content, NSWindow *panel, NSWindow *backdrop,
                           void (^finish)(NSData *)) {
    // IDs originate in this fixture. Never use a display, desktop, app-wide
    // filter or a capture rectangle alone as a fallback.
    SCWindow *front = nil, *back = nil;
    SCDisplay *screen = nil;
    CGDirectDisplayID displayID = [panel.screen.deviceDescription[@"NSScreenNumber"] unsignedIntValue];
    for (SCDisplay *display in content.displays)
        if (display.displayID == displayID) screen = display;
    for (SCWindow *window in content.windows) {
        if (!window.isOnScreen) continue;
        if (window.windowID == panel.windowNumber) front = window;
        if (window.windowID == backdrop.windowNumber) back = window;
    }
    if (!screen || !front || !back || front == back || !CGRectContainsRect(screen.frame, back.frame) ||
        !CGRectContainsRect(back.frame, front.frame)) {
        fprintf(stderr, "Glass preview requires both fixture windows on the same display.\n");
        finish(nil);
        return;
    }
    SCContentFilter *filter = [[SCContentFilter alloc] initWithDisplay:screen includingWindows:@[back, front]];
    filter.includeMenuBar = NO;
    SCStreamConfiguration *config = [SCStreamConfiguration new];
    config.showsCursor = NO;
    config.includeChildWindows = NO;
    config.capturesAudio = NO;
    config.sourceRect = CGRectOffset(back.frame, -CGRectGetMinX(screen.frame), -CGRectGetMinY(screen.frame));
    config.width = lround(CGRectGetWidth(back.frame) * panel.backingScaleFactor);
    config.height = lround(CGRectGetHeight(back.frame) * panel.backingScaleFactor);
    config.colorSpaceName = kCGColorSpaceSRGB;
    [SCScreenshotManager captureImageWithFilter:filter configuration:config completionHandler:^(CGImageRef image, NSError *error) {
        NSData *data = nil;
        if (image && !error && CGImageGetWidth(image) == config.width && CGImageGetHeight(image) == config.height) {
            NSBitmapImageRep *bitmap = [[NSBitmapImageRep alloc] initWithCGImage:image];
            data = [bitmap representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            if (error) fprintf(stderr, "Glass preview: %s\n", error.localizedDescription.UTF8String);
            finish(data);
        });
    }];
}

void UVStartGlassPreview(NSWindow *panel, NSString *path, void (^completion)(BOOL)) {
    if (@available(macOS 14.4, *)) {
        if (!panel.visible || !path.length || !panel.screen) { completion(NO); return; }
        NSWindow *backdrop = [[NSWindow alloc] initWithContentRect:NSInsetRect(panel.frame, -48, -48)
            styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:NO];
        backdrop.opaque = YES;
        backdrop.ignoresMouseEvents = YES;
        backdrop.level = panel.level;
        backdrop.hasShadow = NO;
        backdrop.animationBehavior = NSWindowAnimationBehaviorNone;
        backdrop.contentView = [[UVGlassWallpaper alloc] initWithFrame:backdrop.contentView.bounds];
        [backdrop orderWindow:NSWindowBelow relativeTo:panel.windowNumber];
        [backdrop display];
        [panel display];
        __block BOOL finished = NO;
        void (^finish)(NSData *) = ^(NSData *data) {
            if (finished) return;
            finished = YES;
            [backdrop orderOut:nil];
            completion([data writeToFile:path atomically:YES]);
        };
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 6 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
            if (!finished) { fprintf(stderr, "Glass preview timeout.\n"); finish(nil); }
        });
        // Let the compositor resolve the effect against the new wallpaper.
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 250 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
            [SCShareableContent getCurrentProcessShareableContentWithCompletionHandler:^(SCShareableContent *content, NSError *error) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    if (finished) return;
                    if (error) { fprintf(stderr, "Glass preview: %s\n", error.localizedDescription.UTF8String); finish(nil); return; }
                    CaptureFixture(content, panel, backdrop, finish);
                });
            }];
        });
    } else completion(NO);
}
