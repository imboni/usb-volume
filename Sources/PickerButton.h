#import <AppKit/AppKit.h>

NSColor *UVMixerAccentColor(void);

// Items provide the same identifiers and actions as the status-item menu.
// The picker draws its own trigger, rows and indicator in a non-key child panel.
@interface UVPickerButton : NSButton
@property(nonatomic) BOOL compact;
@property(nonatomic, readonly) NSPanel *listPanel;
@property(nonatomic, readonly) NSRect titleFrame;
@property(nonatomic, readonly) NSRect chevronFrame;
- (void)showChoices:(NSArray<NSMenuItem *> *)items;
- (void)dismissChoices;
@end
