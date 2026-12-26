#import <AppKit/AppKit.h>
#import "../Sources/Symbols.h"

static NSColor *RGB(unsigned hex) {
    return [NSColor colorWithSRGBRed:(hex >> 16)/255.0 green:((hex >> 8)&255)/255.0 blue:(hex&255)/255.0 alpha:1];
}

static void DrawIcon(void) {
    NSBezierPath *tile = [NSBezierPath bezierPathWithRoundedRect:NSMakeRect(80, 80, 864, 864) xRadius:194 yRadius:194];
    [NSGraphicsContext saveGraphicsState];
    NSShadow *shadow = [NSShadow new];
    shadow.shadowBlurRadius = 24;
    shadow.shadowOffset = NSMakeSize(0, -12);
    shadow.shadowColor = [NSColor colorWithWhite:0 alpha:0.22];
    [shadow set];
    [RGB(0x18191D) setFill];
    [tile fill];
    [NSGraphicsContext restoreGraphicsState];
    UVDrawVolo(NSMakeRect(242, 242, 540, 540), NSColor.whiteColor);
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        if (argc < 2 || argc > 3) return 1;
        NSInteger n = argc == 3 ? atoi(argv[2]) : 1024;
        if (n < 16 || n > 1024) return 1;
        NSBitmapImageRep *bitmap = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:n pixelsHigh:n bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO colorSpaceName:NSCalibratedRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
        [NSGraphicsContext saveGraphicsState];
        NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithBitmapImageRep:bitmap];
        NSAffineTransform *scale = [NSAffineTransform transform];
        [scale scaleBy:n/1024.0];
        [scale concat];
        DrawIcon();
        [NSGraphicsContext restoreGraphicsState];
        NSData *png = [bitmap representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
        return [png writeToFile:[NSString stringWithUTF8String:argv[1]] atomically:YES] ? 0 : 2;
    }
}
