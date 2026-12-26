#import <AppKit/AppKit.h>

// Test target only. Call on the main thread with an already-visible fixture.
// Completion runs on the main thread, including when capture is unavailable.
void UVStartGlassPreview(NSWindow *panel, NSString *path, void (^completion)(BOOL success));
