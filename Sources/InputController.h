#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

// Main-thread HAL property access only. No input stream is created or started.
@interface UVInputController : NSObject
// id (HAL instance), uid, name, isDefault, selectable, isBuiltIn, isUSB,
// isBluetooth, isVirtual. The current device may have read-only controls.
@property(nonatomic, readonly, copy) NSArray<NSDictionary *> *devices;
@property(nonatomic, readonly, nullable, copy) NSDictionary *currentDevice;
@property(nonatomic, readonly) float volume;
@property(nonatomic, readonly) BOOL muted;
@property(nonatomic, readonly) BOOL hasVolume;
@property(nonatomic, readonly) BOOL hasMute;
@property(nonatomic, readonly) BOOL canSetVolume;
@property(nonatomic, readonly) BOOL canSetMute;

// Return YES when the displayed state changed. Poll levels while visible.
- (BOOL)refresh;
- (BOOL)refreshLevels;

// Pass the device snapshot from the control that initiated the action.
// YES means HAL accepted the write. Read the refreshed state for its value.
// Gain and hardware mute are independent, including when gain is zero.
- (BOOL)selectDevice:(NSDictionary *)device;
- (BOOL)setVolume:(float)volume forDevice:(NSDictionary *)device;
- (BOOL)setMuted:(BOOL)muted forDevice:(NSDictionary *)device;
@end

NS_ASSUME_NONNULL_END
