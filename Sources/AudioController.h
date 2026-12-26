#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN
// HAL capabilities take precedence over transport. Older snapshots only
// flagged the built-in speakers as having a system master.
static inline BOOL UVUsesSystemVolume(NSDictionary * _Nullable device) {
    return [device[@"supportsSystemVolume"] ?: device[@"isBuiltIn"] boolValue];
}

@interface UVAudioController : NSObject
@property(nonatomic, readonly) BOOL running;
@property(nonatomic, readonly) BOOL ownsDefaultOutput;
@property(nonatomic, readonly) BOOL usesSystemVolume;
@property(nonatomic, readonly) BOOL masterOnly;
// Attach only to an already-default system volume output. Never select a device
// on the user's behalf or apply software volume preferences to the hardware.
- (BOOL)followSystemDevice:(NSDictionary *)device;
- (BOOL)refreshSystemVolume;
// Prepare a second output while the current one still enforces its app mix.
- (UVAudioController *)replacementController;
@property(nonatomic, readonly, copy) NSString *deviceName;
@property(nonatomic, readonly, copy) NSString *lastError;
@property(nonatomic, readonly, copy) NSString *lastErrorKey;
@property(nonatomic) float volume;
@property(nonatomic) BOOL muted;
// Application rows contain id, name, bundleID, volume, muted, active,
// controllable, applied and error. Public methods are called on the main thread.
@property(nonatomic, readonly, copy) NSArray<NSDictionary *> *applications;
@property(nonatomic, readonly, copy) NSString *applicationSafetyError;
- (void)refreshApplications;
// A slider gesture changes the level and clears the app mute together.
// A failed route update preserves both values.
- (BOOL)setApplicationVolume:(float)volume forID:(NSString *)identifier error:(NSError **)error;
- (BOOL)setApplicationMuted:(BOOL)muted forID:(NSString *)identifier error:(NSError **)error;
- (void)resetApplicationVolumes;
@property(nonatomic, copy, nullable) dispatch_block_t stateChanged;
@property(nonatomic, copy, nullable) dispatch_block_t devicesChanged;
- (BOOL)startMonitoringDevices;
- (void)stopMonitoringDevices;
- (NSArray<NSDictionary *> *)devices;
- (BOOL)startDeviceUID:(NSString *)uid error:(NSError **)error;
- (void)stop;
- (void)clearError;
// A nil identifier previews the master. Never reroute system alert sounds.
- (BOOL)playFeedbackForApplication:(nullable NSString *)identifier;
- (NSDictionary *)diagnostics;
@end
NS_ASSUME_NONNULL_END
