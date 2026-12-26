#import <AppKit/AppKit.h>

// The window material samples the desktop. Controls above it stay fully opaque.
@interface UVFrostView : NSView
- (instancetype)initWithFrame:(NSRect)frame radius:(CGFloat)radius;
- (NSView *)wrappedInGlass;
@end

BOOL UVIsDark(NSAppearance *appearance);
BOOL UVPreferSolidSurface(void);
NSColor *UVGlassSecondaryColor(void);
void UVDrawGlassCapsule(NSRect frame, CGFloat radius, BOOL raised);
