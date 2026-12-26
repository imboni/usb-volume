#import "AudioController.h"
#import "SystemVolume.h"
#import "Localization.h"
#import "VolumeDSP.h"
#import <CoreAudio/CoreAudio.h>
#import <CoreAudio/AudioHardwareTapping.h>
#import <CoreAudio/CATapDescription.h>
#import <unistd.h>
#import <math.h>
#import <os/log.h>
#import <AppKit/AppKit.h>
#import <libproc.h>
#import <libkern/OSByteOrder.h>

static AudioObjectPropertyAddress Address(AudioObjectPropertySelector selector,
                                         AudioObjectPropertyScope scope) {
    return (AudioObjectPropertyAddress){selector, scope, kAudioObjectPropertyElementMain};
}
static OSStatus Read(AudioObjectID object, AudioObjectPropertySelector selector,
                     AudioObjectPropertyScope scope, UInt32 size, void *value) {
    AudioObjectPropertyAddress a = Address(selector, scope);
    UInt32 actual = size;
    OSStatus status = AudioObjectGetPropertyData(object, &a, 0, NULL, &actual, value);
    return status == noErr && actual != size ? kAudioHardwareBadPropertySizeError : status;
}
static NSString *StringProperty(AudioObjectID object, AudioObjectPropertySelector selector) {
    CFStringRef value = NULL;
    if (Read(object, selector, kAudioObjectPropertyScopeGlobal, sizeof(value), &value) != noErr) return @"";
    return CFBridgingRelease(value) ?: @"";
}
// A failed HAL read is not an empty device/process list. Callers deciding
// whether to retire a live route must preserve that distinction.
static NSArray<NSNumber *> *ObjectsIfAvailable(AudioObjectID object, AudioObjectPropertySelector selector,
                                               AudioObjectPropertyScope scope) {
    AudioObjectPropertyAddress a = Address(selector, scope);
    UInt32 size = 0;
    if (AudioObjectGetPropertyDataSize(object, &a, 0, NULL, &size) != noErr) return nil;
    if (!size) return @[];
    if (size % sizeof(AudioObjectID)) return nil;
    NSMutableData *data = [NSMutableData dataWithLength:size];
    if (AudioObjectGetPropertyData(object, &a, 0, NULL, &size, data.mutableBytes) != noErr ||
        size > data.length || size % sizeof(AudioObjectID)) return nil;
    NSMutableArray *result = [NSMutableArray array];
    const AudioObjectID *ids = data.bytes;
    for (UInt32 i = 0; i < size / sizeof(AudioObjectID); i++) [result addObject:@(ids[i])];
    return result;
}
static NSArray<NSNumber *> *Objects(AudioObjectID object, AudioObjectPropertySelector selector,
                                    AudioObjectPropertyScope scope) {
    return ObjectsIfAvailable(object, selector, scope) ?: @[];
}
// An unreadable input configuration must never qualify as playback-only.
static UInt32 ChannelCount(const AudioBufferList *list, UInt32 size) {
    const size_t header = offsetof(AudioBufferList, mBuffers);
    if (!list || size < sizeof(list->mNumberBuffers)) return UINT32_MAX;
    if (!list->mNumberBuffers) return 0;
    if (size < header || list->mNumberBuffers > (size - header) / sizeof(AudioBuffer))
        return UINT32_MAX;
    UInt32 channels = 0;
    for (UInt32 i = 0; i < list->mNumberBuffers; ++i) {
        UInt32 count = list->mBuffers[i].mNumberChannels;
        if (count > UINT32_MAX - channels) return UINT32_MAX;
        channels += count;
    }
    return channels;
}
static UInt32 Channels(AudioObjectID device, AudioObjectPropertyScope scope) {
    AudioObjectPropertyAddress a = Address(kAudioDevicePropertyStreamConfiguration, scope);
    UInt32 size = 0;
    if (AudioObjectGetPropertyDataSize(device, &a, 0, NULL, &size) != noErr) return UINT32_MAX;
    if (!size) return 0;
    NSMutableData *data = [NSMutableData dataWithLength:size];
    if (AudioObjectGetPropertyData(device, &a, 0, NULL, &size, data.mutableBytes) != noErr ||
        size > data.length) return UINT32_MAX;
    return ChannelCount(data.bytes, size);
}
static BOOL HeadphoneOutput(AudioDeviceID device) {
    for (NSNumber *stream in Objects(device, kAudioDevicePropertyStreams, kAudioDevicePropertyScopeOutput)) {
        UInt32 terminal = 0;
        if (Read(stream.unsignedIntValue, kAudioStreamPropertyTerminalType, kAudioObjectPropertyScopeGlobal,
                 sizeof(terminal), &terminal) == noErr && terminal == kAudioStreamTerminalTypeHeadphones) return YES;
    }
    return NO;
}
static BOOL MixerSampleRate(double rate) {
    return isfinite(rate) && rate >= 8000 && rate <= 192000;
}
static BOOL PlaybackOnlyStereo(AudioDeviceID device) {
    return Channels(device, kAudioDevicePropertyScopeOutput) == 2 &&
           Channels(device, kAudioDevicePropertyScopeInput) == 0;
}
static AudioObjectID DefaultDevice(AudioObjectPropertySelector selector) {
    AudioObjectID device = kAudioObjectUnknown;
    if (Read(kAudioObjectSystemObject, selector, kAudioObjectPropertyScopeGlobal, sizeof(device), &device) != noErr)
        return kAudioObjectUnknown;
    return device;
}
static OSStatus SetDefault(AudioObjectPropertySelector selector, AudioObjectID device) {
    AudioObjectPropertyAddress a = Address(selector, kAudioObjectPropertyScopeGlobal);
    return AudioObjectSetPropertyData(kAudioObjectSystemObject, &a, 0, NULL, sizeof(device), &device);
}
static BOOL Alive(AudioObjectID device) {
    UInt32 alive = 0;
    return Read(device, kAudioDevicePropertyDeviceIsAlive, kAudioObjectPropertyScopeGlobal,
                sizeof(alive), &alive) == noErr && alive != 0;
}
static NSError *Failure(NSString *message, OSStatus status) {
    NSString *description = status == noErr ? UVL(message) : [NSString stringWithFormat:UVL(@"%@（错误 %d）"), UVL(message), (int)status];
    return [NSError errorWithDomain:@"local.USBVolume.Audio" code:status ?: -1
                          userInfo:@{NSLocalizedDescriptionKey:description, @"UVMessageKey":message, @"UVStatus":@(status)}];
}
static BOOL FloatFormat(AudioStreamBasicDescription format, double rate) {
    return format.mFormatID == kAudioFormatLinearPCM &&
        (format.mFormatFlags & kAudioFormatFlagIsFloat) &&
        !(format.mFormatFlags & kAudioFormatFlagIsBigEndian) &&
        format.mBitsPerChannel == 32 && format.mFramesPerPacket == 1 &&
        (format.mChannelsPerFrame == 1 || format.mChannelsPerFrame == 2) &&
        format.mBytesPerFrame == ((format.mFormatFlags & kAudioFormatFlagIsNonInterleaved) ? 4 : 4 * format.mChannelsPerFrame) &&
        fabs(format.mSampleRate - rate) < 1.0;
}
static BOOL ValidStreams(AudioObjectID device, AudioObjectPropertyScope scope, double rate) {
    NSArray<NSNumber *> *streams = Objects(device, kAudioDevicePropertyStreams, scope);
    if (streams.count < 1 || streams.count > 2 || Channels(device, scope) != 2) return NO;
    for (NSNumber *stream in streams) {
        AudioStreamBasicDescription format = {0};
        if (Read(stream.unsignedIntValue, kAudioStreamPropertyVirtualFormat, kAudioObjectPropertyScopeGlobal,
                 sizeof(format), &format) != noErr || !FloatFormat(format, rate)) return NO;
    }
    return YES;
}
static OSStatus Render(AudioObjectID device, const AudioTimeStamp *now,
                       const AudioBufferList *input, const AudioTimeStamp *inputTime,
                       AudioBufferList *output, const AudioTimeStamp *outputTime, void *context) {
    VDProcess((VDState *)context, input, output);
    return noErr;
}

static NSString *const UVApplicationPreferences = @"USBVolume.applications";
static NSString *const UVBluetoothApplicationPreferences = @"USBVolume.bluetoothApplications";
static NSString *const UVLocalApplicationPreferences = @"USBVolume.localApplications";

static float ApplicationLevel(id value) {
    if (![value isKindOfClass:NSNumber.class]) return 1;
    float level = [value floatValue];
    return isfinite(level) ? fmaxf(0, fminf(1, level)) : 1;
}

static BOOL ApplicationRequiresSilence(NSDictionary *setting) {
    return [setting[@"muted"] boolValue] || ApplicationLevel(setting[@"volume"]) == 0;
}

// Chromium and Electron place helpers inside the parent .app. Choosing the
// outermost bundle groups those helpers without guessing from bundle prefixes.
static NSBundle *ApplicationBundle(NSURL *url) {
    if (!url) return nil;
    NSURL *candidate = nil;
    while (url.path.length > 1) {
        if ([url.pathExtension caseInsensitiveCompare:@"app"] == NSOrderedSame) candidate = url;
        url = url.URLByDeletingLastPathComponent;
    }
    return candidate ? [NSBundle bundleWithURL:candidate] : nil;
}

static NSDictionary *ApplicationIdentity(pid_t pid, NSString *processBundleID) {
    NSRunningApplication *running = [NSRunningApplication runningApplicationWithProcessIdentifier:pid];
    NSBundle *bundle = ApplicationBundle(running.bundleURL);
    char path[PROC_PIDPATHINFO_MAXSIZE] = {0};
    if (!bundle && proc_pidpath(pid, path, sizeof(path)) > 0)
        bundle = ApplicationBundle([NSURL fileURLWithPath:[NSString stringWithUTF8String:path]]);
    NSString *bundleID = bundle.bundleIdentifier ?: running.bundleIdentifier ?: processBundleID;
    NSString *name = [bundle objectForInfoDictionaryKey:@"CFBundleDisplayName"] ?:
                     [bundle objectForInfoDictionaryKey:@"CFBundleName"] ?: running.localizedName;
    if (!name.length) name = bundle.bundleURL.lastPathComponent.stringByDeletingPathExtension;
    if (!name.length) name = processBundleID.length ? processBundleID : [NSString stringWithFormat:@"PID %d", pid];
    NSString *identifier = bundleID.length ? bundleID : [NSString stringWithFormat:@"pid:%d", pid];
    return @{@"id":identifier, @"bundleID":bundleID ?: @"", @"name":name};
}

// Each non-default application has a device-scoped tap and private playback
// route. Its PCM is attenuated by master * application gain, while the master
// tap excludes precisely these process objects. No Objective-C runs in Render.
@interface UVApplicationRoute : NSObject
@property(nonatomic, copy) NSArray<NSNumber *> *processes;
@property(nonatomic) AudioObjectID tap;
@property(nonatomic) AudioObjectID aggregate;
@property(nonatomic) AudioDeviceIOProcID io;
@property(nonatomic) VDState *dsp;
@property(nonatomic) BOOL attemptedIO;
@property(nonatomic) CATapDescription *tapDescription;
- (BOOL)prepareForProcesses:(NSArray<NSNumber *> *)processes deviceUID:(NSString *)uid
                sampleRate:(double)rate error:(NSError **)error;
- (void)setGain:(float)gain;
- (BOOL)healthyAtRate:(double)rate;
- (BOOL)activateMuting:(NSError **)error;
- (void)stop;
@end

@implementation UVApplicationRoute
- (BOOL)prepareForProcesses:(NSArray<NSNumber *> *)processes deviceUID:(NSString *)uid
                sampleRate:(double)rate error:(NSError **)error {
    self.processes = processes;
    OSStatus status = noErr;
    CATapDescription *description = [[CATapDescription alloc] initWithProcesses:processes andDeviceUID:uid withStream:0];
    description.name = UVL(@"USB 音量 · 本机处理");
    description.privateTap = YES;
    // Preparation must not change the source's existing playback/mute state.
    // The route renders zero until a short, explicit membership handover.
    description.muteBehavior = CATapUnmuted;
    _tapDescription = description;
    status = AudioHardwareCreateProcessTap(description, &_tap);
    if (status != noErr) {
        if (error) *error = Failure(@"无法读取系统音频。请在系统设置 → 隐私与安全性 → 屏幕与系统音频录制中允许「USB 音量」，然后重试。", status);
        [self stop];
        return NO;
    }
    {
        AudioStreamBasicDescription format = {0};
        status = Read(_tap, kAudioTapPropertyFormat, kAudioObjectPropertyScopeGlobal, sizeof(format), &format);
        if (status != noErr || !FloatFormat(format, rate) || format.mChannelsPerFrame != 2) goto fail;
        NSString *tapUID = StringProperty(_tap, kAudioTapPropertyUID);
        if (!tapUID.length) goto fail;
        NSDictionary *composition = @{
            @kAudioAggregateDeviceNameKey:UVL(@"USB 音量 · 私有处理通道"),
            @kAudioAggregateDeviceUIDKey:[@"local.USBVolume.application." stringByAppendingString:NSUUID.UUID.UUIDString],
            @kAudioAggregateDeviceIsPrivateKey:@YES, @kAudioAggregateDeviceIsStackedKey:@NO,
            @kAudioAggregateDeviceMainSubDeviceKey:uid,
            @kAudioAggregateDeviceSubDeviceListKey:@[@{@kAudioSubDeviceUIDKey:uid}],
            @kAudioAggregateDeviceTapListKey:@[@{@kAudioSubTapUIDKey:tapUID, @kAudioSubTapDriftCompensationKey:@YES}],
            @kAudioAggregateDeviceTapAutoStartKey:@NO
        };
        status = AudioHardwareCreateAggregateDevice((__bridge CFDictionaryRef)composition, &_aggregate);
        if (status != noErr) goto fail;
    }
    for (NSUInteger attempt = 0; attempt < 50; attempt++) {
        if ([self healthyAtRate:rate]) break;
        [NSThread sleepForTimeInterval:0.02];
    }
    if (![self healthyAtRate:rate]) goto fail;
    _dsp = VDCreate(rate, 0); // Never double the master route during handover.
    if (!_dsp) goto fail;
    status = AudioDeviceCreateIOProcID(_aggregate, Render, _dsp, &_io);
    if (status != noErr) goto fail;
    _attemptedIO = YES;
    status = AudioDeviceStart(_aggregate, _io);
    if (status != noErr) goto fail;
    return YES;
fail:
    if (error) *error = Failure(@"无法建立音频回放。", status);
    [self stop];
    return NO;
}
- (BOOL)activateMuting:(NSError **)error {
    _tapDescription.muteBehavior = CATapMutedWhenTapped;
    CATapDescription *description = _tapDescription;
    AudioObjectPropertyAddress address = Address(kAudioTapPropertyDescription, kAudioObjectPropertyScopeGlobal);
    OSStatus status = AudioObjectSetPropertyData(_tap, &address, 0, NULL, sizeof(description), &description);
    if (status != noErr && error) *error = Failure(@"无法建立音频回放。", status);
    return status == noErr;
}
- (BOOL)healthyAtRate:(double)rate {
    return Alive(_aggregate) && ValidStreams(_aggregate, kAudioDevicePropertyScopeInput, rate) &&
           ValidStreams(_aggregate, kAudioDevicePropertyScopeOutput, rate);
}
- (void)setGain:(float)gain { VDSetGain(_dsp, gain); }
- (void)stop {
    if (_attemptedIO && _aggregate && _io) AudioDeviceStop(_aggregate, _io);
    if (_aggregate && _io) AudioDeviceDestroyIOProcID(_aggregate, _io);
    _io = NULL; _attemptedIO = NO;
    if (_aggregate) AudioHardwareDestroyAggregateDevice(_aggregate);
    _aggregate = kAudioObjectUnknown;
    if (_tap) AudioHardwareDestroyProcessTap(_tap);
    _tap = kAudioObjectUnknown;
    _tapDescription = nil;
    VDDestroy(_dsp); _dsp = NULL;
}
- (void)dealloc { [self stop]; }
@end

// NSSound takes uncompressed AIFF in memory. Encode the same waveform used by
// the tap once, at 48 kHz, without reading a file or opening an input stream.
static NSData *FeedbackAIFF(void) {
    static NSData *data;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        const uint8_t header[] = {
            'F','O','R','M', 0,0,0,0, 'A','I','F','F',
            'C','O','M','M', 0,0,0,18, 0,1, 0,0,0,0, 0,16,
            0x40,0x0e,0xbb,0x80,0,0,0,0,0,0, // 48000 as extended precision
            'S','S','N','D', 0,0,0,0, 0,0,0,0, 0,0,0,0
        };
        uint32_t frames = VDGenerateFeedback(48000, NULL, 0);
        NSMutableData *pcm = [NSMutableData dataWithLength:frames * sizeof(float)];
        float *samples = pcm.mutableBytes;
        if (!VDGenerateFeedback(48000, samples, frames)) return;
        uint32_t bytes = frames * sizeof(int16_t);
        NSMutableData *file = [NSMutableData dataWithBytes:header length:sizeof(header)];
        [file increaseLengthBy:bytes];
        uint8_t *out = file.mutableBytes;
        OSWriteBigInt32(out, 4, (uint32_t)file.length - 8);
        OSWriteBigInt32(out, 22, frames);
        OSWriteBigInt32(out, 42, bytes + 8);
        for (uint32_t i = 0; i < frames; i++)
            OSWriteBigInt16(out, sizeof(header) + 2*i, (int16_t)lrintf(samples[i] * INT16_MAX));
        data = file;
    });
    return data;
}

@interface UVAudioController ()
- (NSArray<NSDictionary *> *)discoverApplications;
- (NSUserDefaults *)applicationDefaults;
- (UVApplicationRoute *)prepareApplicationRoute:(NSArray<NSNumber *> *)processes error:(NSError **)error;
- (BOOL)setMasterExclusions:(NSArray<NSNumber *> *)processes error:(NSError **)error;
- (BOOL)reconcileApplicationRoutes:(NSError **)error;
@end

@implementation UVAudioController {
    AudioObjectID _device;
    AudioObjectID _tap;
    AudioObjectID _aggregate;
    AudioDeviceIOProcID _io;
    VDState *_dsp;
    NSSound *_feedbackSound;
    NSString *_feedbackApplication;
    NSUInteger _nativeFeedbackCount;
    AudioObjectID _previousOutput;
    AudioObjectID _previousSystemOutput;
    NSString *_previousOutputUID;
    NSString *_previousSystemOutputUID;
    NSString *_selectedUID;
    double _sampleRate;
    NSTimer *_healthTimer;
    BOOL _changedOutput;
    BOOL _changedSystemOutput;
    BOOL _attemptedIO;
    BOOL _startedIO;
    BOOL _running;
    BOOL _usesSystemVolume;
    BOOL _bluetoothOutput;
    NSString *_nativeDevicePreferences;
    BOOL _systemReadFailed;
    float _softwareVolume;
    BOOL _softwareMuted;
    NSString *_softwareSafetyError;
    float _volume;
    BOOL _muted;
    NSString *_deviceName;
    NSString *_lastError;
    OSStatus _lastErrorStatus;
    AudioObjectPropertyListenerBlock _deviceListener;
    AudioObjectID _ownProcess;
    CATapDescription *_masterDescription;
    NSArray<NSDictionary *> *_deviceSnapshot;
    NSArray<NSDictionary *> *_applicationSnapshot;
    NSMutableDictionary<NSString *, NSDictionary *> *_applicationSettings;
    NSMutableDictionary<NSString *, UVApplicationRoute *> *_applicationRoutes;
    NSMutableDictionary<NSString *, NSError *> *_applicationErrors;
    NSArray<NSNumber *> *_masterExclusions;
    BOOL _refreshingApplications;
    NSMutableDictionary<NSString *, NSDictionary *> *_applicationRetries;
    NSDictionary *_routingRetrySnapshot;
    NSTimeInterval _routingRetryDeadline;
    NSUInteger _routingFailures;
    NSString *_applicationSafetyError;
    NSString *_pendingLocalSilence;
}
@synthesize running = _running, volume = _volume, muted = _muted;
@synthesize usesSystemVolume = _usesSystemVolume;
@synthesize deviceName = _deviceName;

- (NSString *)lastErrorKey { return _lastError; }
- (void)clearError { _lastError = @""; _lastErrorStatus = noErr; _systemReadFailed = NO; }
- (NSString *)lastError {
    if (!_lastError.length) return @"";
    return _lastErrorStatus == noErr ? UVL(_lastError) : [NSString stringWithFormat:UVL(@"%@（错误 %d）"), UVL(_lastError), (int)_lastErrorStatus];
}

- (instancetype)init {
    if ((self = [super init])) {
        _volume = 0.2f;
        _deviceName = @"";
        _lastError = @"";
        _applicationSnapshot = @[];
        _applicationRoutes = [NSMutableDictionary dictionary];
        _applicationErrors = [NSMutableDictionary dictionary];
        _applicationRetries = [NSMutableDictionary dictionary];
        [self loadApplicationSettings];
    }
    return self;
}
- (NSString *)applicationPreferenceKey {
    if (_nativeDevicePreferences) return _nativeDevicePreferences;
    if (_bluetoothOutput) return UVBluetoothApplicationPreferences;
    return _usesSystemVolume ? UVLocalApplicationPreferences : UVApplicationPreferences;
}
- (UVAudioController *)replacementController {
    UVAudioController *controller = [UVAudioController new];
    controller->_volume = _usesSystemVolume ? _softwareVolume : _volume;
    controller->_muted = _usesSystemVolume ? _softwareMuted : _muted;
    controller->_applicationSafetyError = _usesSystemVolume ? _softwareSafetyError : _applicationSafetyError;
    return controller;
}
- (void)loadApplicationSettings {
    _applicationSettings = [NSMutableDictionary dictionary];
    NSDictionary *saved = [[self applicationDefaults] dictionaryForKey:self.applicationPreferenceKey];
    for (NSString *identifier in saved) {
        NSDictionary *setting = saved[identifier];
        if (![identifier isKindOfClass:NSString.class] || !identifier.length ||
            [identifier hasPrefix:@"pid:"] || ![setting isKindOfClass:NSDictionary.class]) continue;
        _applicationSettings[identifier] = @{@"volume":@(ApplicationLevel(setting[@"volume"])),
            @"muted":@([setting[@"muted"] isKindOfClass:NSNumber.class] && [setting[@"muted"] boolValue])};
    }
}
- (NSArray<NSDictionary *> *)devices {
    NSArray *current = [self discoverDevices];
    if (current) _deviceSnapshot = [current copy];
    // Keep a live route on a failed scan. Never use cached devices to
    // authorize a new activation, or when HAL confirms the device is gone.
    return current ?: (_running ? _deviceSnapshot : nil) ?: @[];
}
- (NSArray<NSDictionary *> *)discoverDevices {
    NSArray *ids = ObjectsIfAvailable(kAudioObjectSystemObject, kAudioHardwarePropertyDevices,
                                      kAudioObjectPropertyScopeGlobal);
    if (!ids) return nil;
    NSMutableArray *devices = [NSMutableArray array];
    AudioDeviceID currentOutput = DefaultDevice(kAudioHardwarePropertyDefaultOutputDevice);
    for (NSNumber *number in ids) {
        AudioObjectID device = number.unsignedIntValue;
        BOOL current = _running && device == _device;
        // Never open a microphone stream, including on a headset in call mode.
        if (!Alive(device)) {
            if (current) return nil; // checkHealth verifies connection and format independently
            continue;
        }
        UInt32 output = Channels(device, kAudioDevicePropertyScopeOutput);
        UInt32 input = output == 2 ? Channels(device, kAudioDevicePropertyScopeInput) : 0;
        if (current && (output == UINT32_MAX || input == UINT32_MAX)) return nil;
        if (!output || output == UINT32_MAX || input == UINT32_MAX) continue;
        NSString *name = StringProperty(device, kAudioObjectPropertyName);
        NSString *uid = StringProperty(device, kAudioDevicePropertyDeviceUID);
        NSString *manufacturer = StringProperty(device, kAudioObjectPropertyManufacturer);
        UInt32 transport = 0;
        if (!uid.length || Read(device, kAudioDevicePropertyTransportType, kAudioObjectPropertyScopeGlobal,
                                sizeof(transport), &transport) != noErr) {
            if (current) return nil;
            continue;
        }
        if ([manufacturer localizedCaseInsensitiveContainsString:@"Bitgapp"] ||
            [name localizedCaseInsensitiveContainsString:@"eqMac"] ||
            transport == kAudioDeviceTransportTypeAggregate || transport == kAudioDeviceTransportTypeAutoAggregate ||
            transport == kAudioDeviceTransportTypeVirtual) continue;
        BOOL bluetooth = transport == kAudioDeviceTransportTypeBluetooth ||
                         transport == kAudioDeviceTransportTypeBluetoothLE;
        BOOL display = transport == kAudioDeviceTransportTypeHDMI || transport == kAudioDeviceTransportTypeDisplayPort;
        BOOL airPlay = transport == kAudioDeviceTransportTypeAirPlay;
        BOOL native = UVHasSystemVolumeControls(device);
        if (current && _usesSystemVolume && !native) return nil;
        double rate = 0;
        if (Read(device, kAudioDevicePropertyNominalSampleRate, kAudioObjectPropertyScopeGlobal,
                 sizeof(rate), &rate) != noErr || !isfinite(rate) || rate <= 0) {
            if (current) return nil;
            continue;
        }
        // Never build a playback aggregate around a microphone, a surround
        // layout or PCM outside the DSP range. These can still expose a
        // system master. AirPlay retains its own buffering and timing.
        BOOL masterOnly = output != 2 || input != 0 || !MixerSampleRate(rate) || airPlay;
        if (masterOnly && !native) continue;
        [devices addObject:@{@"id":number, @"uid":uid, @"name":name.length ? name : uid,
                            @"isBluetooth":@(bluetooth), @"supportsSystemVolume":@(native),
                            @"masterOnly":@(masterOnly), @"sampleRate":@(rate), @"outputChannels":@(output),
                            @"isHeadphones":@(HeadphoneOutput(device)), @"isDisplay":@(display), @"isAirPlay":@(airPlay),
                            @"isDefault":@(device == currentOutput),
                            @"isBuiltIn":@(transport == kAudioDeviceTransportTypeBuiltIn),
                            @"isUSB":@(transport == kAudioDeviceTransportTypeUSB)}];
    }
    return devices;
}
- (BOOL)startMonitoringDevices {
    if (_deviceListener) return YES;
    __weak UVAudioController *weakSelf = self;
    AudioObjectPropertyListenerBlock listener = ^(UInt32 count, const AudioObjectPropertyAddress *addresses) {
        (void)count; (void)addresses;
        UVAudioController *strongSelf = weakSelf;
        if (strongSelf.devicesChanged) strongSelf.devicesChanged();
    };
    AudioObjectPropertyAddress address = Address(kAudioHardwarePropertyDevices, kAudioObjectPropertyScopeGlobal);
    if (AudioObjectAddPropertyListenerBlock(kAudioObjectSystemObject, &address, dispatch_get_main_queue(), listener) != noErr) return NO;
    AudioObjectPropertyAddress output = Address(kAudioHardwarePropertyDefaultOutputDevice, kAudioObjectPropertyScopeGlobal);
    if (AudioObjectAddPropertyListenerBlock(kAudioObjectSystemObject, &output, dispatch_get_main_queue(), listener) != noErr) {
        AudioObjectRemovePropertyListenerBlock(kAudioObjectSystemObject, &address, dispatch_get_main_queue(), listener);
        return NO;
    }
    _deviceListener = listener;
    return YES;
}
- (void)stopMonitoringDevices {
    if (!_deviceListener) return;
    AudioObjectPropertyAddress address = Address(kAudioHardwarePropertyDevices, kAudioObjectPropertyScopeGlobal);
    AudioObjectRemovePropertyListenerBlock(kAudioObjectSystemObject, &address, dispatch_get_main_queue(), _deviceListener);
    AudioObjectPropertyAddress output = Address(kAudioHardwarePropertyDefaultOutputDevice, kAudioObjectPropertyScopeGlobal);
    AudioObjectRemovePropertyListenerBlock(kAudioObjectSystemObject, &output, dispatch_get_main_queue(), _deviceListener);
    _deviceListener = nil;
}
- (BOOL)refreshSystemVolume {
    if (!_usesSystemVolume || !self.ownsDefaultOutput) return NO;
    float volume;
    BOOL muted;
    if (!UVReadSystemVolume(_device, &volume, &muted)) {
        if (_lastError.length) return NO;
        _systemReadFailed = YES;
        _lastError = @"无法更新系统音量，请重试。";
        return YES;
    }
    if (volume == _volume && muted == _muted && !_systemReadFailed) return NO;
    _volume = volume;
    _muted = muted;
    if (_muted || _volume <= 0) [_feedbackSound stop];
    [self clearError];
    if (!muted && _applicationSafetyError.length)
        [self enforceApplicationMuteSafetyWithRoutes:_applicationRoutes];
    return YES;
}
- (void)setVolume:(float)volume {
    if (_usesSystemVolume) {
        if (!self.ownsDefaultOutput || !UVWriteSystemVolume(_device, volume)) {
            _systemReadFailed = NO;
            _lastError = @"无法更新系统音量，请重试。";
            return;
        }
        [self clearError];
        _volume = volume;
        if (_volume <= 0) [_feedbackSound stop];
        return;
    }
    _volume = isfinite(volume) ? fmaxf(0, fminf(1, volume)) : 0;
    if (_dsp) VDSetGain(_dsp, _muted ? 0 : _volume * _volume);
    [self updateApplicationGains];
}
- (void)setMuted:(BOOL)muted {
    if (_muted == muted) return;
    // Recheck before enabling any DSP. A volume action must not open a
    // one-second gap in the safety mute while a broken route is retrying.
    if (!muted && _running && ![self enforceApplicationMuteSafetyWithRoutes:_applicationRoutes]) return;
    if (_usesSystemVolume) {
        if (!self.ownsDefaultOutput || !UVWriteSystemMute(_device, muted)) {
            _systemReadFailed = NO;
            _lastError = @"无法更新系统音量，请重试。";
            return;
        }
        [self clearError];
    }
    _muted = muted;
    if (muted) [_feedbackSound stop];
    if (!muted) _applicationSafetyError = nil;
    if (_dsp) VDSetGain(_dsp, _muted ? 0 : _volume * _volume);
    [self updateApplicationGains];
}
- (NSUserDefaults *)applicationDefaults { return NSUserDefaults.standardUserDefaults; }

- (NSArray<NSDictionary *> *)discoverApplications {
    NSMutableDictionary<NSString *, NSMutableDictionary *> *groups = [NSMutableDictionary dictionary];
    NSArray *processes = ObjectsIfAvailable(kAudioObjectSystemObject, kAudioHardwarePropertyProcessObjectList,
                                           kAudioObjectPropertyScopeGlobal);
    if (!processes) return nil;
    NSMutableSet *controlledProcesses = [NSMutableSet set];
    for (NSDictionary *source in _applicationSnapshot) [controlledProcesses addObjectsFromArray:source[@"processes"]];
    for (UVApplicationRoute *route in _applicationRoutes.allValues) [controlledProcesses addObjectsFromArray:route.processes];
    for (NSNumber *number in processes) {
        pid_t pid = 0;
        // A process may disappear between enumeration and property reads. Do
        // not publish a partial scan as proof that an existing route is gone.
        // An unreadable unrelated/system process must not block all discovery.
        BOOL controlled = [controlledProcesses containsObject:number];
        if (Read(number.unsignedIntValue, kAudioProcessPropertyPID, kAudioObjectPropertyScopeGlobal,
                 sizeof(pid), &pid) != noErr) {
            if (controlled) return nil;
            continue;
        }
        if (pid <= 0 || pid == getpid()) continue;
        CFStringRef bundleValue = NULL;
        if (Read(number.unsignedIntValue, kAudioProcessPropertyBundleID, kAudioObjectPropertyScopeGlobal,
                 sizeof(bundleValue), &bundleValue) != noErr) {
            if (controlled) return nil;
            continue;
        }
        NSString *bundleID = CFBridgingRelease(bundleValue) ?: @"";
        NSDictionary *identity = ApplicationIdentity(pid, bundleID);
        NSString *identifier = identity[@"id"];
        UInt32 active = 0;
        Read(number.unsignedIntValue, kAudioProcessPropertyIsRunningOutput, kAudioObjectPropertyScopeGlobal, sizeof(active), &active);
        NSArray *devices = ObjectsIfAvailable(number.unsignedIntValue, kAudioProcessPropertyDevices, kAudioDevicePropertyScopeOutput);
        if (!devices) {
            if (controlled) return nil;
            continue;
        }
        if (!active && !devices.count && !_applicationSettings[identifier] && !_applicationRoutes[identifier]) continue;
        NSMutableDictionary *group = groups[identifier];
        if (!group) {
            group = [identity mutableCopy];
            group[@"processes"] = [NSMutableArray array];
            group[@"active"] = @NO;
            groups[identifier] = group;
        }
        if (active) group[@"active"] = @YES;
        if ([devices containsObject:@(_device)]) [group[@"processes"] addObject:number];
    }
    NSMutableArray *snapshot = [NSMutableArray array];
    for (NSMutableDictionary *group in groups.allValues) {
        group[@"processes"] = [group[@"processes"] sortedArrayUsingSelector:@selector(compare:)];
        [snapshot addObject:[group copy]];
    }
    return [snapshot sortedArrayUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        NSComparisonResult order = [a[@"name"] localizedCaseInsensitiveCompare:b[@"name"]];
        return order == NSOrderedSame ? [a[@"id"] compare:b[@"id"]] : order;
    }];
}

- (NSString *)applicationSafetyError { return _applicationSafetyError.length ? UVL(_applicationSafetyError) : @""; }
- (NSArray<NSDictionary *> *)applications {
    NSMutableArray *rows = [NSMutableArray array];
    for (NSDictionary *source in _applicationSnapshot) {
        NSString *identifier = source[@"id"];
        NSDictionary *setting = _applicationSettings[identifier];
        NSMutableDictionary *row = [source mutableCopy];
        [row removeObjectForKey:@"processes"];
        row[@"volume"] = @(ApplicationLevel(setting[@"volume"]));
        row[@"muted"] = @([setting[@"muted"] boolValue]);
        row[@"controllable"] = @(_running && [source[@"processes"] count] > 0);
        row[@"error"] = _applicationErrors[identifier].localizedDescription ?: @"";
        UVApplicationRoute *route = _applicationRoutes[identifier];
        BOOL independent = ApplicationLevel(setting[@"volume"]) < 1 || [setting[@"muted"] boolValue];
        row[@"applied"] = @([row[@"controllable"] boolValue] && !_applicationErrors[identifier] &&
            (!independent || [route.processes isEqual:source[@"processes"]]));
        [rows addObject:row];
    }
    return rows;
}

- (float)gainForApplication:(NSString *)identifier {
    NSDictionary *setting = _applicationSettings[identifier];
    float level = ApplicationLevel(setting[@"volume"]);
    if ([setting[@"muted"] boolValue]) return 0;
    // The system already applies master volume and mute after app playback.
    if (_usesSystemVolume) return _applicationSafetyError.length ? 0 : level * level;
    return _muted ? 0 : _volume * _volume * level * level;
}
- (void)updateApplicationGains {
    for (NSString *identifier in _applicationRoutes)
        [_applicationRoutes[identifier] setGain:[self gainForApplication:identifier]];
}
- (UVApplicationRoute *)prepareApplicationRoute:(NSArray<NSNumber *> *)processes error:(NSError **)error {
    if (!self.ownsDefaultOutput || !PlaybackOnlyStereo(_device)) {
        if (error) *error = Failure(@"音箱的音频格式已改变，请重新启用。", noErr);
        return nil;
    }
    UVApplicationRoute *route = [UVApplicationRoute new];
    return [route prepareForProcesses:processes deviceUID:_selectedUID sampleRate:_sampleRate error:error] ? route : nil;
}
- (BOOL)setMasterExclusions:(NSArray<NSNumber *> *)processes error:(NSError **)error {
    if ([_masterExclusions isEqual:processes]) return YES;
    NSArray *previous = _masterDescription.processes;
    _masterDescription.processes = processes;
    CATapDescription *description = _masterDescription;
    AudioObjectPropertyAddress address = Address(kAudioTapPropertyDescription, kAudioObjectPropertyScopeGlobal);
    OSStatus status = AudioObjectSetPropertyData(_tap, &address, 0, NULL, sizeof(description), &description);
    if (status != noErr) {
        _masterDescription.processes = previous;
        if (error) *error = Failure(@"无法建立音频回放。", status);
        return NO;
    }
    _masterExclusions = [processes copy];
    return YES;
}
- (NSTimeInterval)routingTime { return NSProcessInfo.processInfo.systemUptime; }
- (void)deferApplication:(NSString *)identifier processes:(NSArray *)processes {
    NSDictionary *previous = _applicationRetries[identifier];
    NSUInteger failures = [previous[@"processes"] isEqual:processes] ? [previous[@"failures"] unsignedIntegerValue] + 1 : 1;
    NSTimeInterval delay = fmin(30, pow(2, MIN(failures, (NSUInteger)5)));
    _applicationRetries[identifier] = @{@"processes":processes, @"failures":@(failures),
                                        @"deadline":@([self routingTime] + delay)};
}
// A failed independent mute must never silently turn into an audible master
// route. This safety mute is live state only, not a persisted user preference.
// A later successful repair deliberately leaves the master muted until the user
// explicitly unmutes it. Passing proposed routes checks before any handover.
- (BOOL)enforceApplicationMuteSafetyWithRoutes:(NSDictionary<NSString *, UVApplicationRoute *> *)routes {
    NSMutableArray<NSString *> *unprotected = nil;
    for (NSDictionary *source in _applicationSnapshot) {
        NSString *identifier = source[@"id"];
        if (!ApplicationRequiresSilence(_applicationSettings[identifier]) || ![source[@"processes"] count]) continue;
        // A rejected first mute is rolled back with its original error. It
        // must never silence the entire Mac as a side effect of that attempt.
        if ([_pendingLocalSilence isEqual:identifier] && _applicationErrors[identifier]) continue;
        UVApplicationRoute *route = routes[identifier];
        NSSet *required = [NSSet setWithArray:source[@"processes"]];
        NSSet *covered = [NSSet setWithArray:route.processes ?: @[]];
        if (route && [required isSubsetOfSet:covered] && [route healthyAtRate:_sampleRate]) continue;
        if (!unprotected) unprotected = [NSMutableArray array];
        [unprotected addObject:identifier];
    }
    if (!unprotected.count) {
        // macOS can also unmute from Control Center or a hardware key.
        if (_usesSystemVolume && !_muted && _applicationSafetyError.length) {
            _applicationSafetyError = nil;
            [self updateApplicationGains];
        }
        return YES;
    }
    if (!_usesSystemVolume || _muted || (self.ownsDefaultOutput && UVWriteSystemMute(_device, YES))) {
        _muted = YES;
        _applicationSafetyError = @"应用静音暂时失效，已静音总音量。请重试后手动取消总静音。";
    } else {
        _applicationSafetyError = @"应用静音未生效，请暂停播放并重试。";
    }
    for (NSString *identifier in unprotected)
        _applicationErrors[identifier] = Failure(_applicationSafetyError, noErr);
    VDMuteImmediately(_dsp);
    for (UVApplicationRoute *route in _applicationRoutes.allValues) VDMuteImmediately(route.dsp);
    for (UVApplicationRoute *route in routes.allValues) VDMuteImmediately(route.dsp);
    return NO;
}
- (BOOL)reconcileApplicationRoutes:(NSError **)error {
    if (!_running) return YES;
    NSMutableDictionary<NSString *, NSArray<NSNumber *> *> *desired = [NSMutableDictionary dictionary];
    for (NSDictionary *source in _applicationSnapshot) {
        NSString *identifier = source[@"id"];
        NSDictionary *setting = _applicationSettings[identifier];
        // Software routes stay in place at 100% to avoid changing master
        // membership. Local apps can return directly to the system mixer.
        if ([source[@"processes"] count] && ((!_usesSystemVolume && _applicationRoutes[identifier]) ||
            ApplicationLevel(setting[@"volume"]) < 1 || [setting[@"muted"] boolValue]))
            desired[identifier] = source[@"processes"];
    }
    NSTimeInterval now = [self routingTime];
    if ([_routingRetrySnapshot isEqual:desired] && now < _routingRetryDeadline) {
        [self updateApplicationGains];
        [self enforceApplicationMuteSafetyWithRoutes:_applicationRoutes];
        return NO;
    }
    NSMutableDictionary<NSString *, UVApplicationRoute *> *next = [NSMutableDictionary dictionary];
    NSMutableArray<UVApplicationRoute *> *prepared = [NSMutableArray array];
    NSMutableArray<UVApplicationRoute *> *retired = [NSMutableArray array];
    NSMutableSet<NSString *> *changed = [NSMutableSet set];
    NSMutableSet<NSString *> *failed = [NSMutableSet set];
    NSMutableSet<NSString *> *identifiers = [NSMutableSet setWithArray:_applicationRoutes.allKeys];
    [identifiers addObjectsFromArray:desired.allKeys];
    NSError *problem = nil;
    for (NSString *identifier in [identifiers.allObjects sortedArrayUsingSelector:@selector(compare:)]) {
        UVApplicationRoute *old = _applicationRoutes[identifier];
        BOOL healthy = old && [old healthyAtRate:_sampleRate];
        NSArray *processes = desired[identifier];
        if (healthy && [old.processes isEqual:processes]) {
            next[identifier] = old;
            [_applicationErrors removeObjectForKey:identifier];
            [_applicationRetries removeObjectForKey:identifier];
            continue;
        }
        if (processes) {
            NSDictionary *retry = _applicationRetries[identifier];
            BOOL deferred = [retry[@"processes"] isEqual:processes] && now < [retry[@"deadline"] doubleValue];
            NSError *prepareError = nil;
            UVApplicationRoute *route = deferred ? nil : [self prepareApplicationRoute:processes error:&prepareError];
            if (route) {
                next[identifier] = route;
                [prepared addObject:route];
                [changed addObject:identifier];
            } else {
                if (!deferred) {
                    _applicationErrors[identifier] = prepareError ?: Failure(@"无法建立音频回放。", noErr);
                    [self deferApplication:identifier processes:processes];
                }
                [failed addObject:identifier];
                problem = problem ?: _applicationErrors[identifier];
                // A bad app does not block another app's gain or route update.
                // Keep a healthy old route; otherwise let the master regain
                // the process rather than leaving it captured but silent.
                if (healthy) next[identifier] = old;
            }
        }
        if (old && next[identifier] != old) {
            [retired addObject:old];
            [changed addObject:identifier];
        }
    }
    // Only arm prepared taps once all potentially slow HAL preparation has
    // finished. This confines overlap with the master to the commit itself.
    for (NSString *identifier in [next.allKeys copy]) {
        UVApplicationRoute *route = next[identifier];
        if (![prepared containsObject:route]) continue;
        NSError *armError = nil;
        if ([route activateMuting:&armError]) continue;
        [route stop];
        [prepared removeObject:route];
        [next removeObjectForKey:identifier];
        UVApplicationRoute *old = _applicationRoutes[identifier];
        if (old && [old healthyAtRate:_sampleRate]) {
            next[identifier] = old;
            [retired removeObject:old];
        }
        if (!old || next[identifier] == old) [changed removeObject:identifier];
        _applicationErrors[identifier] = armError ?: Failure(@"无法建立音频回放。", noErr);
        [self deferApplication:identifier processes:desired[identifier]];
        [failed addObject:identifier];
        problem = problem ?: _applicationErrors[identifier];
    }
    if (!changed.count) {
        [self updateApplicationGains];
        [self enforceApplicationMuteSafetyWithRoutes:_applicationRoutes];
        if (error) *error = problem;
        return failed.count == 0;
    }
    NSMutableSet<NSNumber *> *exclusions = [NSMutableSet setWithObject:@(_ownProcess)];
    for (UVApplicationRoute *route in next.allValues) [exclusions addObjectsFromArray:route.processes];
    // Preparing a replacement at zero gain leaves the current route audible.
    // Ramp its old counterpart down before changing the master tap membership.
    for (UVApplicationRoute *route in retired) [route setGain:0];
    if (retired.count) [NSThread sleepForTimeInterval:0.02];
    [self enforceApplicationMuteSafetyWithRoutes:next];
    NSError *masterError = nil;
    if (!_usesSystemVolume && ![self setMasterExclusions:[exclusions.allObjects sortedArrayUsingSelector:@selector(compare:)] error:&masterError]) {
        for (UVApplicationRoute *route in prepared) [route stop];
        [self updateApplicationGains];
        for (NSString *identifier in changed) _applicationErrors[identifier] = masterError;
        [self enforceApplicationMuteSafetyWithRoutes:_applicationRoutes];
        _routingFailures = [_routingRetrySnapshot isEqual:desired] ? _routingFailures + 1 : 1;
        _routingRetrySnapshot = [desired copy];
        _routingRetryDeadline = now + fmin(30, pow(2, MIN(_routingFailures, (NSUInteger)5)));
        if (error) *error = masterError;
        return NO;
    }
    _routingRetrySnapshot = nil;
    _routingRetryDeadline = 0;
    _routingFailures = 0;
    // The master now owns removed processes. No process is released from its
    // old tap before the master can attenuate it again.
    for (UVApplicationRoute *route in retired) [route stop];
    _applicationRoutes = next;
    for (NSString *identifier in changed) {
        if (![failed containsObject:identifier]) {
            [_applicationErrors removeObjectForKey:identifier];
            [_applicationRetries removeObjectForKey:identifier];
        }
    }
    [self updateApplicationGains];
    if (error) *error = problem;
    return failed.count == 0;
}
- (void)refreshApplications {
    if (_refreshingApplications || _masterOnly) return;
    _refreshingApplications = YES;
    NSArray *previous = self.applications;
    BOOL wasMuted = _muted;
    NSString *previousSafetyError = _applicationSafetyError;
    NSArray *discovered = [self discoverApplications];
    if (!discovered) {
        // Keep live channels and their exclusions intact until HAL supplies a
        // complete snapshot. In particular, never release a muted app because
        // an IPC read temporarily failed.
        [self enforceApplicationMuteSafetyWithRoutes:_applicationRoutes];
        _refreshingApplications = NO;
        if ((![previous isEqual:self.applications] || wasMuted != _muted) && self.stateChanged) self.stateChanged();
        return;
    }
    _applicationSnapshot = discovered;
    NSSet *present = [NSSet setWithArray:[_applicationSnapshot valueForKey:@"id"]];
    for (NSString *identifier in _applicationSettings.allKeys) {
        if ([identifier hasPrefix:@"pid:"] && ![present containsObject:identifier])
            [_applicationSettings removeObjectForKey:identifier];
    }
    for (NSString *identifier in _applicationErrors.allKeys)
        if (![present containsObject:identifier]) [_applicationErrors removeObjectForKey:identifier];
    for (NSString *identifier in _applicationRetries.allKeys)
        if (![present containsObject:identifier]) [_applicationRetries removeObjectForKey:identifier];
    [self reconcileApplicationRoutes:nil];
    _refreshingApplications = NO;
    if ((![previous isEqual:self.applications] || wasMuted != _muted || previousSafetyError != _applicationSafetyError) &&
        self.stateChanged) self.stateChanged();
}
- (void)saveApplicationSettings {
    NSMutableDictionary *persistent = [NSMutableDictionary dictionary];
    for (NSString *identifier in _applicationSettings) {
        if (![identifier hasPrefix:@"pid:"]) persistent[identifier] = _applicationSettings[identifier];
    }
    [[self applicationDefaults] setObject:persistent forKey:self.applicationPreferenceKey];
}
- (BOOL)changeApplication:(NSString *)identifier volume:(NSNumber *)volume muted:(NSNumber *)muted error:(NSError **)error {
    NSDictionary *source = nil;
    for (NSDictionary *row in _applicationSnapshot) if ([row[@"id"] isEqual:identifier]) { source = row; break; }
    if (!_running || ![source[@"processes"] count]) {
        if (error) *error = Failure(@"无法建立音频回放。", noErr);
        return NO;
    }
    NSDictionary *previous = _applicationSettings[identifier];
    NSDictionary *setting = @{@"volume":volume ?: @(ApplicationLevel(previous[@"volume"])),
                              @"muted":muted ?: @([previous[@"muted"] boolValue])};
    if ([_feedbackApplication isEqual:identifier] && ApplicationRequiresSilence(setting))
        [_feedbackSound stop];
    // During an ordinary drag, only the target gain changes. Avoid querying
    // every other aggregate and resetting unrelated retry deadlines.
    UVApplicationRoute *route = _applicationRoutes[identifier];
    if (volume && !ApplicationRequiresSilence(previous) && !ApplicationRequiresSilence(setting) &&
        !_applicationErrors[identifier] && [route.processes isEqual:source[@"processes"]] &&
        [route healthyAtRate:_sampleRate]) {
        if ([previous isEqual:setting]) return YES;
        _applicationSettings[identifier] = setting;
        [route setGain:[self gainForApplication:identifier]];
        [self saveApplicationSettings];
        if (self.stateChanged) self.stateChanged();
        return YES;
    }
    // If a previously silent route broke, protect the master before trying
    // to release it. A failed unmute must roll back to silence.
    if (ApplicationRequiresSilence(previous) && !ApplicationRequiresSilence(setting))
        [self enforceApplicationMuteSafetyWithRoutes:_applicationRoutes];
    _applicationSettings[identifier] = setting;
    [_applicationRetries removeObjectForKey:identifier];
    [_applicationErrors removeObjectForKey:identifier];
    _routingRetryDeadline = 0; // An explicit adjustment is also a retry request.
    if (_usesSystemVolume && !ApplicationRequiresSilence(previous) && ApplicationRequiresSilence(setting))
        _pendingLocalSilence = identifier;
    [self reconcileApplicationRoutes:nil];
    _pendingLocalSilence = nil;
    if (_applicationErrors[identifier]) {
        if (error) *error = _applicationErrors[identifier];
        if (previous) _applicationSettings[identifier] = previous;
        else [_applicationSettings removeObjectForKey:identifier];
        [self updateApplicationGains];
        [self enforceApplicationMuteSafetyWithRoutes:_applicationRoutes];
        if (self.stateChanged) self.stateChanged();
        return NO;
    }
    [_applicationErrors removeObjectForKey:identifier];
    [self saveApplicationSettings];
    if (self.stateChanged) self.stateChanged();
    return YES;
}
- (BOOL)setApplicationVolume:(float)volume forID:(NSString *)identifier error:(NSError **)error {
    // Commit slider adjustment and unmute in one transaction. A failed
    // unmute must not leave a new (possibly louder) saved level behind.
    return [self changeApplication:identifier volume:@(isfinite(volume) ? fmaxf(0, fminf(1, volume)) : 0)
                            muted:isfinite(volume) ? @NO : nil error:error];
}
- (BOOL)setApplicationMuted:(BOOL)muted forID:(NSString *)identifier error:(NSError **)error {
    return [self changeApplication:identifier volume:nil muted:@(muted) error:error];
}
- (void)resetApplicationVolumes {
    if (_masterOnly) return; // A call profile must not erase the stereo mix.
    [_applicationSettings removeAllObjects];
    [_applicationErrors removeAllObjects];
    [_applicationRetries removeAllObjects];
    _routingRetrySnapshot = nil;
    _routingRetryDeadline = 0;
    if (_usesSystemVolume) [self reconcileApplicationRoutes:nil];
    [self updateApplicationGains];
    [self saveApplicationSettings];
    if (self.stateChanged) self.stateChanged();
}
- (NSSound *)newFeedbackSound {
    return [[NSSound alloc] initWithData:FeedbackAIFF()];
}
- (BOOL)playFeedbackForApplication:(NSString *)identifier {
    if (!_running || _muted || _volume <= 0 || _lastError.length ||
        _applicationSafetyError.length || !self.ownsDefaultOutput) return NO;
    UVApplicationRoute *route = nil;
    if (identifier) {
        // A debounce timer may outlive the app or an unsuccessful handover.
        NSDictionary *source = nil;
        for (NSDictionary *row in _applicationSnapshot)
            if ([row[@"id"] isEqual:identifier]) { source = row; break; }
        if (![source[@"processes"] count] || _applicationErrors[identifier] ||
            [self gainForApplication:identifier] <= 0) return NO;
        route = _applicationRoutes[identifier];
        if (route && ![route.processes isEqual:source[@"processes"]]) return NO;
        if (!route && ApplicationLevel(_applicationSettings[identifier][@"volume"]) < 1) return NO;
    }
    if (!_usesSystemVolume) {
        // An independent route already applies both the app and master gains.
        VDState *target = route ? route.dsp : _dsp;
        if (!target) return NO;
        VDTriggerFeedback(target);
        return YES;
    }
    // The hardware applies master gain once, downstream. Never use the alerts
    // device or change its volume. Recheck mute rather than trusting a UI poll.
    float level;
    BOOL muted;
    if (!UVReadSystemVolume(_device, &level, &muted) || muted || level <= 0) return NO;
    if (!_feedbackSound) {
        _feedbackSound = [self newFeedbackSound];
        _feedbackSound.playbackDeviceIdentifier = _selectedUID;
    }
    if (!_feedbackSound || !self.ownsDefaultOutput) return NO;
    if (_feedbackSound.playing) [_feedbackSound stop];
    _feedbackSound.volume = identifier ? [self gainForApplication:identifier] : 1;
    if (![_feedbackSound play]) return NO;
    _feedbackApplication = [identifier copy];
    _nativeFeedbackCount++;
    return YES;
}
- (void)beginMonitoringPlayback {
    _running = YES;
    [self refreshApplications];
    if (_dsp) VDSetGain(_dsp, _muted ? 0 : _volume * _volume);
    __weak UVAudioController *weakSelf = self;
    _healthTimer = [NSTimer scheduledTimerWithTimeInterval:1 repeats:YES block:^(NSTimer *timer) {
        [weakSelf checkHealth];
    }];
    if (self.stateChanged) self.stateChanged();
}

- (BOOL)attachSystemDevice:(NSDictionary *)device selectOutput:(BOOL)selectOutput error:(NSError **)error {
    AudioDeviceID target = [device[@"id"] unsignedIntValue];
    NSString *uid = device[@"uid"];
    float volume;
    BOOL muted;
    double rate = 0;
    // The HAL object can disappear between device discovery and activation.
    // Revalidate its identity before reading or selecting an output.
    if (_running || !UVUsesSystemVolume(device) || !target || !uid.length || !Alive(target) ||
        ![StringProperty(target, kAudioDevicePropertyDeviceUID) isEqual:uid] ||
        !UVReadSystemVolume(target, &volume, &muted)) {
        if (error) *error = Failure(@"无法更新系统音量，请重试。", noErr);
        return NO;
    }
    OSStatus status = Read(target, kAudioDevicePropertyNominalSampleRate, kAudioObjectPropertyScopeGlobal,
                           sizeof(rate), &rate);
    if (status != noErr || !isfinite(rate) || rate <= 0) {
        if (error) *error = Failure(@"无法读取音箱采样率。", status);
        return NO;
    }
    AudioDeviceID previous = DefaultDevice(kAudioHardwarePropertyDefaultOutputDevice);
    if (previous != target) {
        if (!selectOutput || !previous) {
            if (error) *error = Failure(@"无法将输出切换到音箱。", noErr);
            return NO;
        }
        // A deliberate switch is a normal system selection. Leave
        // it in place on quit and respect the user's separate alerts output.
        status = SetDefault(kAudioHardwarePropertyDefaultOutputDevice, target);
        if (status != noErr || DefaultDevice(kAudioHardwarePropertyDefaultOutputDevice) != target) {
            if (error) *error = Failure(@"无法将输出切换到音箱。", status);
            return NO;
        }
    }
    [self clearError];
    _device = target;
    _deviceName = device[@"name"];
    _selectedUID = uid;
    _sampleRate = rate;
    _softwareVolume = _volume;
    _softwareMuted = _muted;
    _softwareSafetyError = _applicationSafetyError;
    _volume = volume;
    _muted = muted;
    _applicationSafetyError = nil;
    _usesSystemVolume = YES;
    _bluetoothOutput = [device[@"isBluetooth"] boolValue];
    _masterOnly = [device[@"masterOnly"] boolValue] || !MixerSampleRate(rate) || !PlaybackOnlyStereo(target);
    // Preserve existing speaker, Bluetooth and software presets. New wired
    // headphones and external system-volume outputs get isolated settings.
    if (!_bluetoothOutput && (![device[@"isBuiltIn"] boolValue] || [device[@"isHeadphones"] boolValue]))
        _nativeDevicePreferences = [@"USBVolume.deviceApplications." stringByAppendingString:uid];
    _applicationSnapshot = @[];
    [self loadApplicationSettings];
    // No master capture for local playback. Only adjusted applications need taps.
    [self beginMonitoringPlayback];
    return YES;
}
- (BOOL)followSystemDevice:(NSDictionary *)device {
    return [device[@"isDefault"] boolValue] && [self attachSystemDevice:device selectOutput:NO error:nil];
}
- (BOOL)startDeviceUID:(NSString *)uid error:(NSError **)error {
    [self stop];
    _lastError = @"";
    _lastErrorStatus = noErr;
    NSError *problem = nil;
    OSStatus status = noErr;
    NSDictionary *selection = nil;
    for (NSDictionary *candidate in self.devices) if ([candidate[@"uid"] isEqual:uid]) selection = candidate;
    if (!selection) {
        problem = Failure(@"未找到音箱。请接好 USB 后刷新设备列表。", noErr);
        goto fail;
    }
    _device = [selection[@"id"] unsignedIntValue];
    _deviceName = selection[@"name"];
    _selectedUID = uid;
    _previousOutput = DefaultDevice(kAudioHardwarePropertyDefaultOutputDevice);
    _previousSystemOutput = DefaultDevice(kAudioHardwarePropertyDefaultSystemOutputDevice);
    _previousOutputUID = StringProperty(_previousOutput, kAudioDevicePropertyDeviceUID);
    _previousSystemOutputUID = StringProperty(_previousSystemOutput, kAudioDevicePropertyDeviceUID);
    if ([StringProperty(_previousOutput, kAudioObjectPropertyName) localizedCaseInsensitiveContainsString:@"eqMac"]) {
        problem = Failure(@"eqMac 正在接管系统输出。请先退出 eqMac，再开启 USB 音量。", noErr);
        goto fail;
    }
    if (UVUsesSystemVolume(selection)) {
        if ([self attachSystemDevice:selection selectOutput:YES error:&problem]) return YES;
        goto fail;
    }
    if (!_previousOutput || !Alive(_device) || ![StringProperty(_device, kAudioDevicePropertyDeviceUID) isEqual:uid] ||
        !PlaybackOnlyStereo(_device)) {
        problem = Failure(@"音箱的音频格式已改变，请重新启用。", noErr); goto fail;
    }
    status = Read(_device, kAudioDevicePropertyNominalSampleRate, kAudioObjectPropertyScopeGlobal,
                  sizeof(_sampleRate), &_sampleRate);
    if (status != noErr || !MixerSampleRate(_sampleRate)) {
        _sampleRate = 0;
        problem = Failure(@"无法读取音箱采样率。", status); goto fail;
    }
    {
        pid_t pid = getpid();
        AudioObjectID ownProcess = kAudioObjectUnknown;
        AudioObjectPropertyAddress a = Address(kAudioHardwarePropertyTranslatePIDToProcessObject, kAudioObjectPropertyScopeGlobal);
        UInt32 size = sizeof(ownProcess);
        status = AudioObjectGetPropertyData(kAudioObjectSystemObject, &a, sizeof(pid), &pid, &size, &ownProcess);
        if (status != noErr || ownProcess == kAudioObjectUnknown) {
            problem = Failure(@"无法识别本应用的音频进程，请重新打开应用。", status); goto fail;
        }
        CATapDescription *description = [[CATapDescription alloc] initExcludingProcesses:@[@(ownProcess)]
                                                                          andDeviceUID:uid withStream:0];
        description.name = UVL(@"USB 音量 · 本机处理");
        description.privateTap = YES;
        description.muteBehavior = CATapMutedWhenTapped;
        _ownProcess = ownProcess;
        _masterDescription = description;
        _masterExclusions = @[@(ownProcess)];
        status = AudioHardwareCreateProcessTap(description, &_tap);
        if (status != noErr) {
            problem = Failure(@"无法读取系统音频。请在系统设置 → 隐私与安全性 → 屏幕与系统音频录制中允许「USB 音量」，然后重试。", status);
            goto fail;
        }
        AudioStreamBasicDescription format = {0};
        status = Read(_tap, kAudioTapPropertyFormat, kAudioObjectPropertyScopeGlobal, sizeof(format), &format);
        if (status != noErr || !FloatFormat(format, _sampleRate) || format.mChannelsPerFrame != 2) {
            problem = Failure(@"当前音箱的音频格式暂不支持。请将音箱设为双声道 48 kHz 后重试。", status); goto fail;
        }
        NSString *tapUID = StringProperty(_tap, kAudioTapPropertyUID);
        if (!tapUID.length) { problem = Failure(@"无法创建音频处理通道。", noErr); goto fail; }
        NSDictionary *composition = @{
            @kAudioAggregateDeviceNameKey:UVL(@"USB 音量 · 私有处理通道"),
            @kAudioAggregateDeviceUIDKey:[@"local.USBVolume.aggregate." stringByAppendingString:NSUUID.UUID.UUIDString],
            @kAudioAggregateDeviceIsPrivateKey:@YES,
            @kAudioAggregateDeviceIsStackedKey:@NO,
            @kAudioAggregateDeviceMainSubDeviceKey:uid,
            @kAudioAggregateDeviceSubDeviceListKey:@[@{@kAudioSubDeviceUIDKey:uid}],
            @kAudioAggregateDeviceTapListKey:@[@{@kAudioSubTapUIDKey:tapUID, @kAudioSubTapDriftCompensationKey:@YES}],
            @kAudioAggregateDeviceTapAutoStartKey:@NO
        };
        status = AudioHardwareCreateAggregateDevice((__bridge CFDictionaryRef)composition, &_aggregate);
        if (status != noErr) { problem = Failure(@"无法连接音箱的音频处理通道。", status); goto fail; }
    }
    // HAL publishes an aggregate asynchronously. No audio is muted until IO starts.
    for (NSUInteger attempt = 0; attempt < 50; attempt++) {
        if (Alive(_aggregate) && ValidStreams(_aggregate, kAudioDevicePropertyScopeInput, _sampleRate) &&
            ValidStreams(_aggregate, kAudioDevicePropertyScopeOutput, _sampleRate)) break;
        [NSThread sleepForTimeInterval:0.02];
    }
    if (!Alive(_aggregate) || !ValidStreams(_aggregate, kAudioDevicePropertyScopeInput, _sampleRate) ||
        !ValidStreams(_aggregate, kAudioDevicePropertyScopeOutput, _sampleRate)) {
        problem = Failure(@"音频通道未就绪，或音频格式不受支持。请关闭其他音频处理软件后重试。", noErr); goto fail;
    }
    // Allow saved app mutes and gains to be restored before the master
    // fades in, including when a private aggregate is slow to initialize.
    _dsp = VDCreate(_sampleRate, 0);
    if (!_dsp) { problem = Failure(@"无法创建音量处理器。", noErr); goto fail; }
    status = AudioDeviceCreateIOProcID(_aggregate, Render, _dsp, &_io);
    if (status != noErr) { problem = Failure(@"无法建立音频回放。", status); goto fail; }
    _attemptedIO = YES;
    status = AudioDeviceStart(_aggregate, _io);
    if (status != noErr) {
        problem = Failure(@"音频启动失败。", status); goto fail;
    }
    _startedIO = YES;
    // Preparing taps and aggregates can take time. Revalidate the target and
    // never override an unrelated output selection made in the meantime.
    if (DefaultDevice(kAudioHardwarePropertyDefaultOutputDevice) != _previousOutput ||
        ![StringProperty(_device, kAudioDevicePropertyDeviceUID) isEqual:uid] || !PlaybackOnlyStereo(_device)) {
        problem = Failure(@"无法将输出切换到音箱。", noErr); goto fail;
    }
    if (_previousOutput != _device) {
        status = SetDefault(kAudioHardwarePropertyDefaultOutputDevice, _device);
        if (status != noErr) { problem = Failure(@"无法将输出切换到音箱。", status); goto fail; }
        _changedOutput = YES;
    }
    // Respect a separately configured alerts device.
    if (_previousSystemOutput == _previousOutput && _previousSystemOutput != _device &&
        DefaultDevice(kAudioHardwarePropertyDefaultSystemOutputDevice) == _previousSystemOutput) {
        status = SetDefault(kAudioHardwarePropertyDefaultSystemOutputDevice, _device);
        if (status != noErr) { problem = Failure(@"无法将提示音切换到音箱。", status); goto fail; }
        _changedSystemOutput = YES;
    }
    [self beginMonitoringPlayback];
    return YES;
fail:
    _lastError = problem.userInfo[@"UVMessageKey"] ?: @"音频启动失败。";
    _lastErrorStatus = [problem.userInfo[@"UVStatus"] intValue];
    // Preserve the initiating failure before cleanup, which can itself fail or
    // wait inside HAL. Log only status and our static message key, never audio.
    os_log_error(OS_LOG_DEFAULT,
                 "Audio start failed: status=%{public}d errorStatus=%{public}d messageKey=%{public}@ attemptedIO=%{public}d startedIO=%{public}d",
                 (int)status, (int)_lastErrorStatus, _lastError, (int)_attemptedIO, (int)_startedIO);
    [self stop];
    if (error) *error = problem;
    if (self.stateChanged) self.stateChanged();
    return NO;
}
- (NSString *)healthIssue {
    NSString *issue = nil;
    double rate = 0;
    if (!Alive(_device) || ![StringProperty(_device, kAudioDevicePropertyDeviceUID) isEqual:_selectedUID] ||
        (!_usesSystemVolume && !Alive(_aggregate))) issue = @"音箱已断开。重新连接后，点击启用。";
    else if (DefaultDevice(kAudioHardwarePropertyDefaultOutputDevice) != _device)
        issue = @"系统输出已改变，控制已停止。请关闭 eqMac 等音频处理软件后重新启用。";
    else if (_usesSystemVolume && !UVHasSystemVolumeControls(_device))
        issue = @"无法更新系统音量，请重试。";
    else if ((!_masterOnly && !PlaybackOnlyStereo(_device)) ||
             Read(_device, kAudioDevicePropertyNominalSampleRate, kAudioObjectPropertyScopeGlobal,
                  sizeof(rate), &rate) != noErr || !isfinite(rate) || fabs(rate - _sampleRate) >= 1.0 ||
             (!_usesSystemVolume && (!ValidStreams(_aggregate, kAudioDevicePropertyScopeInput, _sampleRate) ||
             !ValidStreams(_aggregate, kAudioDevicePropertyScopeOutput, _sampleRate))))
        issue = @"音箱的音频格式已改变，请重新启用。";
    return issue;
}
- (void)checkHealth {
    if (!_running) return;
    // Confirm a failed HAL probe before releasing live, attenuated playback.
    NSString *issue = [self healthIssue];
    if (issue) issue = [self healthIssue];
    // A tap can briefly deliver empty buffers while starting or changing sources.
    // The DSP renders silence for those callbacks. They are diagnostic, not a reason
    // to tear down a healthy route and unexpectedly restore unattenuated playback.
    if (issue) {
        BOOL leftLocal = _usesSystemVolume && !self.ownsDefaultOutput;
        [self stop];
        _lastError = leftLocal ? @"" : issue;
        _lastErrorStatus = noErr;
        if (self.stateChanged) self.stateChanged();
    } else [self refreshApplications];
}
- (void)stop {
    [_feedbackSound stop];
    _feedbackSound = nil;
    _feedbackApplication = nil;
    _nativeFeedbackCount = 0;
    [_healthTimer invalidate]; _healthTimer = nil;
    for (UVApplicationRoute *route in _applicationRoutes.allValues) [route stop];
    [_applicationRoutes removeAllObjects];
    [_applicationErrors removeAllObjects];
    [_applicationRetries removeAllObjects];
    _routingRetrySnapshot = nil;
    _routingRetryDeadline = 0;
    _routingFailures = 0;
    _masterDescription = nil;
    _masterExclusions = nil;
    _ownProcess = kAudioObjectUnknown;
    // Restore only routes we changed, and only if the user hasn't chosen another output.
    if (_changedOutput && DefaultDevice(kAudioHardwarePropertyDefaultOutputDevice) == _device &&
        Alive(_previousOutput) && [StringProperty(_previousOutput, kAudioDevicePropertyDeviceUID) isEqual:_previousOutputUID])
        SetDefault(kAudioHardwarePropertyDefaultOutputDevice, _previousOutput);
    if (_changedSystemOutput && DefaultDevice(kAudioHardwarePropertyDefaultSystemOutputDevice) == _device &&
        Alive(_previousSystemOutput) && [StringProperty(_previousSystemOutput, kAudioDevicePropertyDeviceUID) isEqual:_previousSystemOutputUID])
        SetDefault(kAudioHardwarePropertyDefaultSystemOutputDevice, _previousSystemOutput);
    _changedOutput = NO; _changedSystemOutput = NO;
    // A failed start can leave HAL with partially registered stream usage.
    // Balance the attempt before destroying its IOProc, even if start failed.
    if ((_attemptedIO || _startedIO) && _aggregate && _io) {
        OSStatus stopStatus = AudioDeviceStop(_aggregate, _io);
        if (stopStatus != noErr)
            os_log_error(OS_LOG_DEFAULT, "Audio stop cleanup failed: status=%{public}d", (int)stopStatus);
    }
    _attemptedIO = NO; _startedIO = NO;
    if (_aggregate && _io) AudioDeviceDestroyIOProcID(_aggregate, _io);
    _io = NULL;
    if (_aggregate) AudioHardwareDestroyAggregateDevice(_aggregate);
    _aggregate = kAudioObjectUnknown;
    if (_tap) AudioHardwareDestroyProcessTap(_tap);
    _tap = kAudioObjectUnknown;
    if (_dsp) VDDestroy(_dsp);
    _dsp = NULL;
    if (_usesSystemVolume) {
        _usesSystemVolume = NO;
        _bluetoothOutput = NO;
        _nativeDevicePreferences = nil;
        _masterOnly = NO;
        _volume = _softwareVolume;
        _muted = _softwareMuted;
        _applicationSafetyError = _softwareSafetyError;
        _softwareSafetyError = nil;
        _applicationSnapshot = @[];
        [self loadApplicationSettings];
        [self clearError];
    }
    _running = NO;
    if (self.stateChanged) self.stateChanged();
}
- (BOOL)ownsDefaultOutput {
    return _running && _device != kAudioObjectUnknown &&
        DefaultDevice(kAudioHardwarePropertyDefaultOutputDevice) == _device &&
        [StringProperty(_device, kAudioDevicePropertyDeviceUID) isEqual:_selectedUID];
}

- (NSDictionary *)diagnostics {
    VDStats stats = _dsp ? VDGetStats(_dsp) : (VDStats){0};
    NSMutableArray *routes = [NSMutableArray array];
    for (NSString *identifier in [_applicationRoutes.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
        UVApplicationRoute *route = _applicationRoutes[identifier];
        VDStats appStats = VDGetStats(route.dsp);
        [routes addObject:@{@"id":identifier, @"processes":route.processes,
                            @"callbacks":@(appStats.callbacks), @"currentGain":@(appStats.currentGain),
                            @"formatErrors":@(appStats.formatErrors), @"tapID":@(route.tap),
                            @"aggregateID":@(route.aggregate)}];
    }
    return @{@"running":@(_running), @"device":_deviceName ?: @"", @"uid":_selectedUID ?: @"",
             @"usesSystemVolume":@(_usesSystemVolume), @"bluetoothOutput":@(_bluetoothOutput), @"masterOnly":@(_masterOnly),
             @"volume":@(_volume), @"muted":@(_muted), @"sampleRate":@(_sampleRate),
             @"callbacks":@(stats.callbacks), @"frames":@(stats.frames),
             @"inputPeak":@(stats.inputPeak), @"outputPeak":@(stats.outputPeak),
             @"currentGain":@(stats.currentGain), @"formatErrors":@(stats.formatErrors),
             @"feedbackCount":@(_nativeFeedbackCount + stats.feedbackCount), @"feedbackFramesRemaining":@(stats.feedbackFramesRemaining),
             @"error":self.lastError, @"defaultOutput":@(DefaultDevice(kAudioHardwarePropertyDefaultOutputDevice)),
             @"deviceID":@(_device), @"tapID":@(_tap), @"aggregateID":@(_aggregate),
             @"applications":self.applications, @"applicationSafetyError":self.applicationSafetyError, @"applicationRouteCount":@(_applicationRoutes.count),
             @"applicationRoutes":routes};
}
- (void)dealloc { [self stopMonitoringDevices]; [self stop]; }
@end
