#import <AppKit/AppKit.h>
#import "PickerButton.h"
#import "InputController.h"

NSRect UVLocalizedRect(NSRect rect, CGFloat width);
void UVLocalizeTextField(NSTextField *label, BOOL trailing, BOOL externalText);

@interface UVIconButton : NSButton
@property(nonatomic) NSTrackingArea *hoverArea;
@property(nonatomic) BOOL hovered;
@end
@interface UVSlider : NSSlider
@property(nonatomic) BOOL trackingGesture;
@property(nonatomic) BOOL changedDuringGesture;
@property(nonatomic) NSUInteger mouseDownCount;
@property(nonatomic, copy) dispatch_block_t gestureEnded;
- (void)setUserValue:(double)value;
@end

@interface UVModeButton : NSButton
@end

@interface UVChannelView : NSView
@property(nonatomic, readonly) UVPickerButton *picker;
@property(nonatomic, readonly) UVSlider *level;
@property(nonatomic, readonly) UVIconButton *mute;
@property(nonatomic, readonly) NSTextField *valueLabel;
- (void)layoutChannel;
@end

@interface UVInputPane : UVChannelView
@property(nonatomic, readonly) UVInputController *controller;
@property(nonatomic, readonly) NSTextField *hint;
@property(nonatomic, copy) dispatch_block_t heightChanged;
- (instancetype)initWithController:(UVInputController *)controller;
- (void)refreshDevices:(BOOL)rescan;
- (void)updateControls;
@end

NSString *UVDeviceSymbol(NSDictionary *device, BOOL input);
NSString *UVDeviceKind(NSDictionary *device);
