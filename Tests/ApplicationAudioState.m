// Exercise actual route planning, persistence and PCM gain with a fake HAL.
// No audio hardware, permission prompt or user preferences are accessed.
#import "../Sources/AudioController.m"
#import <AudioToolbox/AudioHardwareService.h>
#include <assert.h>

// The system-volume adapter is linked unchanged. Only these HAL calls are
// replaced, so an unexpected attempt to change the output or alerts fails.
static const AudioDeviceID localDevice = 72;
static AudioDeviceID defaultDevice = 72;
static float hardwareLevel = 0.25f;
static UInt32 hardwareMute = 1;
static unsigned hardwareWrites, outputSelections;
static BOOL rejectWrites, rejectReads, bluetooth;
static UInt32 outputChannels = 2, inputChannels, transport, outputTerminal;
static double hardwareSampleRate = 48000;
static BOOL canSetVolume = YES, canSetMute = YES, rejectLayout, ignoreSelection;
static NSString *hardwareUID;

OSStatus AudioObjectIsPropertySettable(AudioObjectID object, const AudioObjectPropertyAddress *address,
                                       Boolean *writable) {
    assert(object == localDevice && address->mScope == kAudioDevicePropertyScopeOutput);
    *writable = address->mSelector == kAudioDevicePropertyMute ? canSetMute : canSetVolume;
    return noErr;
}
OSStatus AudioObjectGetPropertyDataSize(AudioObjectID object, const AudioObjectPropertyAddress *address,
                                       UInt32 qualifierSize, const void *qualifier, UInt32 *size) {
    switch (address->mSelector) {
        case kAudioHardwarePropertyDevices:
            assert(object == kAudioObjectSystemObject);
            *size = sizeof(AudioDeviceID);
            break;
        case kAudioDevicePropertyStreamConfiguration:
            assert(object == localDevice);
            if (rejectLayout && address->mScope == kAudioDevicePropertyScopeInput) return kAudioHardwareBadDeviceError;
            *size = sizeof(AudioBufferList);
            break;
        case kAudioDevicePropertyStreams:
            assert(object == localDevice && address->mScope == kAudioDevicePropertyScopeOutput);
            *size = sizeof(AudioStreamID);
            break;
        default: abort();
    }
    return noErr;
}
OSStatus AudioObjectGetPropertyData(AudioObjectID object, const AudioObjectPropertyAddress *address,
                                    UInt32 qualifierSize, const void *qualifier, UInt32 *size, void *data) {
    switch (address->mSelector) {
        case kAudioHardwarePropertyDevices:
            *(AudioDeviceID *)data = localDevice;
            return noErr;
        case kAudioDevicePropertyStreamConfiguration: {
            AudioBufferList *list = data;
            list->mNumberBuffers = 1;
            list->mBuffers[0].mNumberChannels = address->mScope == kAudioDevicePropertyScopeOutput ?
                outputChannels : inputChannels;
            return noErr;
        }
        case kAudioDevicePropertyStreams:
            *(AudioStreamID *)data = 45;
            return noErr;
        case kAudioStreamPropertyTerminalType:
            assert(object == 45);
            *(UInt32 *)data = outputTerminal;
            return noErr;
        case kAudioObjectPropertyManufacturer:
            *(CFStringRef *)data = CFBridgingRetain(@"HAL test");
            return noErr;
        case kAudioDevicePropertyTransportType:
            *(UInt32 *)data = transport;
            return noErr;
        case kAudioHardwarePropertyDefaultOutputDevice:
        case kAudioHardwarePropertyDefaultSystemOutputDevice:
            assert(object == kAudioObjectSystemObject);
            *(AudioObjectID *)data = defaultDevice;
            return noErr;
        case kAudioDevicePropertyDeviceUID:
        case kAudioObjectPropertyName:
            *(CFStringRef *)data = CFBridgingRetain(object == localDevice ?
                (hardwareUID ?: (bluetooth ? @"airpods" : @"internal")) : @"other");
            return noErr;
        case kAudioDevicePropertyNominalSampleRate:
            *(double *)data = hardwareSampleRate;
            return noErr;
        case kAudioDevicePropertyDeviceIsAlive:
            *(UInt32 *)data = object == localDevice;
            return noErr;
        case kAudioHardwareServiceDeviceProperty_VirtualMainVolume:
            assert(object == localDevice);
            if (rejectReads) return kAudioHardwareBadDeviceError;
            *(float *)data = hardwareLevel;
            return noErr;
        case kAudioDevicePropertyMute:
            assert(object == localDevice);
            *(UInt32 *)data = hardwareMute;
            return noErr;
        default: abort();
    }
}
OSStatus AudioObjectSetPropertyData(AudioObjectID object, const AudioObjectPropertyAddress *address,
                                    UInt32 qualifierSize, const void *qualifier, UInt32 size, const void *data) {
    if (address->mSelector == kAudioHardwarePropertyDefaultOutputDevice) {
        assert(object == kAudioObjectSystemObject);
        ++outputSelections;
        if (!ignoreSelection) defaultDevice = *(const AudioDeviceID *)data;
        return noErr;
    }
    assert(object == localDevice && defaultDevice == localDevice);
    if (rejectWrites) return kAudioHardwareBadDeviceError;
    ++hardwareWrites;
    if (address->mSelector == kAudioHardwareServiceDeviceProperty_VirtualMainVolume)
        hardwareLevel = *(const float *)data;
    else if (address->mSelector == kAudioDevicePropertyMute) hardwareMute = *(const UInt32 *)data;
    else abort();
    return noErr;
}

@interface UVMemoryDefaults : NSUserDefaults
@property(nonatomic) NSMutableDictionary *values;
@end
@implementation UVMemoryDefaults
- (NSDictionary *)dictionaryForKey:(NSString *)key { return self.values[key]; }
- (void)setObject:(id)object forKey:(NSString *)key { self.values[key] = object; }
@end
static UVMemoryDefaults *testDefaults;
static NSMutableArray<NSString *> *events;

@interface UVFakeApplicationRoute : UVApplicationRoute
@property(nonatomic) BOOL stopped;
@property(nonatomic) BOOL healthy;
@property(nonatomic) BOOL failActivation;
@property(nonatomic) NSUInteger healthChecks;
- (float)renderGain;
- (float)renderFirstSample;
@end
@implementation UVFakeApplicationRoute
- (BOOL)healthyAtRate:(double)rate {
    (void)rate;
    self.healthChecks++;
    return self.healthy && !self.stopped;
}
- (BOOL)activateMuting:(NSError **)error {
    if (self.failActivation && error) *error = Failure(@"无法建立音频回放。", -52);
    return !self.failActivation;
}
- (float)renderGain {
    float samples[2048], output[2048];
    for (NSUInteger i = 0; i < 2048; i++) samples[i] = 1;
    AudioBufferList input = {1, {{2, sizeof(samples), samples}}};
    AudioBufferList result = {1, {{2, sizeof(output), output}}};
    VDProcess(self.dsp, &input, &result);
    return output[2047];
}
- (float)renderFirstSample {
    float input[2] = {1, 1}, output[2];
    AudioBufferList in = {1, {{2, sizeof(input), input}}};
    AudioBufferList out = {1, {{2, sizeof(output), output}}};
    VDProcess(self.dsp, &in, &out);
    return output[0];
}
- (void)stop {
    if (!self.stopped) [events addObject:@"stop"];
    self.stopped = YES;
    [super stop];
}
@end

// The fake player records requests, never opening the user's audio device.
@interface UVFeedbackSpy : NSObject
@property(nonatomic, copy) NSString *playbackDeviceIdentifier;
@property(nonatomic) float volume;
@property(nonatomic, getter=isPlaying) BOOL playing;
@property(nonatomic) NSUInteger plays;
@end
@implementation UVFeedbackSpy
- (BOOL)play { self.plays++; self.playing = YES; return YES; }
- (BOOL)stop { self.playing = NO; return YES; }
@end

@interface UVApplicationTestAudio : UVAudioController
@property(nonatomic) UVFeedbackSpy *player;
@property(nonatomic) NSArray<NSDictionary *> *discovery;
@property(nonatomic) NSArray<NSDictionary *> *deviceScan;
@property(nonatomic) BOOL scanHAL;
@property(nonatomic) NSUInteger failedProbes;
@property(nonatomic) NSMutableArray<UVFakeApplicationRoute *> *created;
@property(nonatomic) NSArray<NSNumber *> *excluded;
@property(nonatomic) BOOL failDiscovery;
@property(nonatomic) BOOL failPrepare;
@property(nonatomic) BOOL failActivation;
@property(nonatomic) BOOL failExclusions;
@property(nonatomic) NSSet<NSNumber *> *failedProcesses;
@property(nonatomic) NSTimeInterval clock;
@end
@implementation UVApplicationTestAudio
- (NSSound *)newFeedbackSound {
    self.player = [UVFeedbackSpy new];
    return (NSSound *)self.player;
}
- (NSUserDefaults *)applicationDefaults { return testDefaults; }
- (NSTimeInterval)routingTime { return self.clock; }
- (NSArray<NSDictionary *> *)discoverDevices { return self.scanHAL ? [super discoverDevices] : self.deviceScan; }
- (NSString *)healthIssue {
    if (self.usesSystemVolume) return [super healthIssue];
    if (!self.failedProbes) return nil;
    self.failedProbes--;
    return @"音箱已断开。重新连接后，点击启用。";
}
- (NSArray<NSDictionary *> *)discoverApplications { return self.failDiscovery ? nil : self.discovery ?: @[]; }
- (UVApplicationRoute *)prepareApplicationRoute:(NSArray<NSNumber *> *)processes error:(NSError **)error {
    [events addObject:@"prepare"];
    if (self.failPrepare || [self.failedProcesses intersectsSet:[NSSet setWithArray:processes]]) {
        if (error) *error = Failure(@"无法建立音频回放。", -50);
        return nil;
    }
    UVFakeApplicationRoute *route = [UVFakeApplicationRoute new];
    route.processes = processes;
    route.healthy = YES;
    route.failActivation = self.failActivation;
    route.dsp = VDCreate(48000, 0);
    [self.created addObject:route];
    return route;
}
- (BOOL)setMasterExclusions:(NSArray<NSNumber *> *)processes error:(NSError **)error {
    [events addObject:@"exclude"];
    if (self.failExclusions) {
        if (error) *error = Failure(@"无法建立音频回放。", -51);
        return NO;
    }
    self.excluded = processes;
    return YES;
}
@end

static NSDictionary *Source(NSString *identifier, NSArray<NSNumber *> *processes) {
    return @{@"id":identifier, @"name":identifier, @"bundleID":identifier,
             @"active":@YES, @"processes":processes};
}
static UVApplicationTestAudio *Audio(void) {
    UVApplicationTestAudio *audio = [UVApplicationTestAudio new];
    audio.created = [NSMutableArray array];
    audio.clock = 100;
    [audio setValue:@YES forKey:@"running"];
    [audio setValue:@999 forKey:@"ownProcess"];
    [audio setValue:@48000 forKey:@"sampleRate"];
    audio.volume = 0.5;
    audio.discovery = @[Source(@"music", @[@10]), Source(@"browser", @[@20, @21])];
    [audio refreshApplications];
    return audio;
}
static void Close(float actual, float expected) { assert(fabsf(actual - expected) < 0.00001f); }

static void TestFeedbackData(void) {
    NSData *data = FeedbackAIFF();
    assert(data.length == 54 + 2 * 3840);
    NSSound *decoded = [[NSSound alloc] initWithData:data]; // decode only, no playback
    assert(decoded && fabs(decoded.duration - 0.08) < 0.001);
    const uint8_t *bytes = data.bytes;
    assert(!memcmp(bytes, "FORM", 4) && !memcmp(bytes + 8, "AIFFCOMM", 8));
    assert(!memcmp(bytes + 38, "SSND", 4));
    assert(OSReadBigInt32(bytes, 4) == data.length - 8);
    assert(OSReadBigInt32(bytes, 22) == 3840);
    assert(OSReadBigInt32(bytes, 42) == data.length - 46);
    float samples[3840];
    assert(VDGenerateFeedback(48000, samples, 3840) == 3840);
    for (NSUInteger i = 0; i < 3840; ++i) {
        int16_t encoded = (int16_t)OSReadBigInt16(bytes, 54 + 2*i);
        assert(encoded == (int16_t)lrintf(samples[i] * INT16_MAX));
    }
    [testDefaults.values removeAllObjects];
    UVApplicationTestAudio *software = Audio();
    [software setValue:@(localDevice) forKey:@"device"];
    [software setValue:@"internal" forKey:@"selectedUID"];
    assert([software setApplicationVolume:0.4 forID:@"music" error:nil]);
    UVFakeApplicationRoute *music = software.created.lastObject;
    Close([music renderGain], 0.04); // master 0.5² × application 0.4²
    assert([software playFeedbackForApplication:@"music"] && !software.player);
    float output[2 * 3840];
    AudioBufferList out = {1, {{2, sizeof(output), output}}};
    VDProcess(music.dsp, NULL, &out);
    for (unsigned i = 0; i < 3840; ++i) Close(output[i * 2], samples[i] * 0.04);
    assert([software setApplicationMuted:YES forID:@"music" error:nil]);
    assert(![software playFeedbackForApplication:@"music"]);
    [software stop];
}

static void TestBluetoothVolume(void) {
    bluetooth = YES;
    defaultDevice = localDevice;
    hardwareLevel = 0.54f;
    hardwareMute = 0;
    unsigned before = hardwareWrites, selections = outputSelections;
    NSDictionary *macMix = @{@"music":@{@"volume":@0.2, @"muted":@YES}};
    testDefaults.values = [@{UVLocalApplicationPreferences:macMix} mutableCopy];
    UVApplicationTestAudio *audio = [UVApplicationTestAudio new];
    audio.created = [NSMutableArray array];
    audio.discovery = @[Source(@"music", @[@10])];
    NSMutableDictionary *headphones = [@{@"name":@"AirPods 4", @"uid":@"airpods", @"id":@(localDevice),
        @"isDefault":@YES, @"isBluetooth":@YES, @"supportsSystemVolume":@YES} mutableCopy];
    audio.deviceScan = @[headphones];
    assert([audio followSystemDevice:headphones] && audio.usesSystemVolume && !audio.masterOnly);
    assert(!audio.muted && !audio.created.count && hardwareWrites == before);
    Close(audio.volume, 0.54);
    assert([audio playFeedbackForApplication:nil]);
    assert([audio.player.playbackDeviceIdentifier isEqual:@"airpods"] && audio.player.volume == 1);
    assert([audio setApplicationVolume:0.6f forID:@"music" error:nil]);
    Close([audio.created.lastObject renderGain], 0.36f);
    assert([audio playFeedbackForApplication:@"music"]);
    Close(audio.player.volume, 0.36f);
    assert(audio.player.plays == 2 && audio.player.playing && hardwareWrites == before);
    audio.volume = 0.4f;
    audio.muted = YES;
    assert(!audio.player.playing && ![audio playFeedbackForApplication:nil]);
    assert(hardwareLevel == 0.4f && hardwareMute && hardwareWrites == before + 2);
    hardwareLevel = 0.5f;
    hardwareMute = 0;
    assert([audio refreshSystemVolume] && !audio.muted);
    Close([audio.created.lastObject renderGain], 0.36f);
    [audio stop];
    assert([testDefaults.values[UVLocalApplicationPreferences] isEqual:macMix]);
    assert(testDefaults.values[UVBluetoothApplicationPreferences][@"music"]);
    headphones[@"masterOnly"] = @YES;
    assert([audio followSystemDevice:headphones] && audio.masterOnly);
    [audio checkHealth];
    assert(!audio.applications.count && audio.created.count == 1);
    assert(![audio setApplicationVolume:0.2f forID:@"music" error:nil]);
    [audio stop];
    headphones[@"masterOnly"] = @NO;
    assert([audio startDeviceUID:@"airpods" error:nil] && !audio.masterOnly);
    assert(audio.created.count == 2 && outputSelections == selections && hardwareWrites == before + 2);
    Close([audio.created.lastObject renderGain], 0.36f);
    [audio stop];
    bluetooth = NO;
}

static void TestLocalVolume(void) {
    NSDictionary *usb = @{@"music":@{@"volume":@0.2, @"muted":@YES}};
    testDefaults.values = [@{UVApplicationPreferences:usb} mutableCopy];
    UVApplicationTestAudio *audio = [UVApplicationTestAudio new];
    audio.volume = 0.37f;
    audio.created = [NSMutableArray array];
    audio.discovery = @[Source(@"music", @[@10]), Source(@"browser", @[@20])];
    NSDictionary *mac = @{@"name":@"Mac speakers", @"uid":@"internal", @"id":@(localDevice),
                          @"isDefault":@YES, @"isBuiltIn":@YES};
    audio.deviceScan = @[mac];
    // Stale discovery and incomplete reads must not change a system output.
    defaultDevice = 91;
    assert(![audio followSystemDevice:mac] && !audio.running);
    defaultDevice = localDevice;
    rejectReads = YES;
    assert(![audio followSystemDevice:mac] && !audio.running);
    rejectReads = NO;
    assert([audio followSystemDevice:mac] && audio.usesSystemVolume && audio.ownsDefaultOutput);
    [audio checkHealth];
    assert(audio.running && audio.muted && !audio.created.count && !hardwareWrites && !outputSelections);
    assert(![audio playFeedbackForApplication:nil] && !audio.player);
    assert([audio.diagnostics[@"tapID"] intValue] == 0 && [audio.diagnostics[@"aggregateID"] intValue] == 0);
    Close(audio.volume, 0.25);
    audio.volume = 0.4f;
    assert(hardwareLevel == 0.4f && hardwareMute);
    audio.muted = NO;
    assert(!hardwareMute && hardwareWrites == 2);
    assert([audio playFeedbackForApplication:nil]);
    assert([audio.player.playbackDeviceIdentifier isEqual:@"internal"] && audio.player.volume == 1);
    assert(![audio playFeedbackForApplication:@"missing"]);
    defaultDevice = 91;
    assert(![audio playFeedbackForApplication:nil]);
    defaultDevice = localDevice;
    hardwareMute = 1;
    assert(![audio playFeedbackForApplication:nil]);
    hardwareMute = 0;
    hardwareLevel = 0;
    assert(![audio playFeedbackForApplication:nil]);
    hardwareLevel = 0.4f;
    rejectReads = YES;
    assert(![audio playFeedbackForApplication:nil]);
    rejectReads = NO;
    assert(audio.player.plays == 1 && hardwareWrites == 2);
    audio.failPrepare = YES;
    NSError *error = nil;
    assert(![audio setApplicationMuted:YES forID:@"browser" error:&error] && error.code == -50);
    assert(![audio setApplicationVolume:0 forID:@"browser" error:&error] && error.code == -50);
    assert(!audio.applicationSafetyError.length && !audio.muted && !hardwareMute && hardwareWrites == 2);
    audio.failPrepare = NO;
    assert([audio setApplicationVolume:0.5 forID:@"music" error:nil]);
    UVFakeApplicationRoute *music = audio.created.lastObject;
    assert(music && !audio.excluded);
    Close([music renderGain], 0.25); // Native master is applied once, after the app DSP.
    hardwareLevel = 0.8f;
    hardwareMute = 1;
    assert([audio refreshSystemVolume] && audio.muted && ![audio refreshSystemVolume]);
    Close(audio.volume, 0.8f);
    assert(hardwareWrites == 2);
    rejectReads = YES;
    assert([audio refreshSystemVolume] && audio.lastError.length);
    assert(![audio refreshSystemVolume] && audio.muted && audio.volume == 0.8f);
    rejectReads = NO;
    assert([audio refreshSystemVolume] && !audio.lastError.length);
    rejectWrites = YES;
    audio.volume = 0.9f;
    audio.muted = NO;
    assert(audio.muted && audio.lastError.length && hardwareMute);
    Close(audio.volume, 0.8f);
    rejectWrites = NO;
    audio.muted = NO;
    assert(!audio.lastError.length && !hardwareMute);
    Close([music renderGain], 0.25);
    assert([audio setApplicationVolume:1 forID:@"browser" error:nil]);
    assert([audio playFeedbackForApplication:@"browser"] && audio.player.playing);
    assert([audio setApplicationMuted:YES forID:@"browser" error:nil]);
    assert(!audio.player.playing && ![audio playFeedbackForApplication:@"browser"]);
    assert([testDefaults.values[UVApplicationPreferences] isEqual:usb]);
    assert([testDefaults.values[UVLocalApplicationPreferences][@"browser"][@"muted"] boolValue]);
    [audio stop];
    assert(!audio.usesSystemVolume && !audio.muted && !hardwareMute && hardwareLevel == 0.8f);
    Close(audio.volume, 0.37f);

    // Only explicit selection can switch from a different default. No
    // secondary alert route or master tap should be created for the Mac.
    defaultDevice = 91;
    assert([audio startDeviceUID:@"internal" error:nil]);
    assert(defaultDevice == localDevice && outputSelections == 1 && hardwareWrites == 3);
    assert(audio.usesSystemVolume && audio.created.count == 4 && !audio.excluded);
    assert([audio.applications[1][@"muted"] boolValue]);
    for (UVFakeApplicationRoute *route in audio.created) route.healthy = NO;
    audio.failPrepare = YES;
    rejectWrites = YES;
    [audio refreshApplications];
    assert(!audio.muted && !hardwareMute && audio.applicationSafetyError.length);
    rejectWrites = NO;
    [audio refreshApplications];
    assert(hardwareMute && audio.muted && audio.applicationSafetyError.length);
    audio.muted = NO;
    assert(hardwareMute);
    [audio resetApplicationVolumes];
    assert([testDefaults.values[UVApplicationPreferences] isEqual:usb]);
    hardwareMute = 0;
    assert([audio refreshSystemVolume] && !audio.muted && !audio.applicationSafetyError.length);
    audio.failPrepare = NO;
    assert([audio setApplicationVolume:0.4f forID:@"music" error:nil]);
    UVFakeApplicationRoute *adjusted = audio.created.lastObject;
    assert([audio setApplicationVolume:1 forID:@"music" error:nil]);
    [audio refreshApplications];
    assert(adjusted.stopped); // direct system playback at 100%
    defaultDevice = 91; // device changed during a drag
    audio.volume = 0.1f;
    audio.muted = YES;
    assert(!audio.ownsDefaultOutput && !hardwareMute && hardwareLevel == 0.8f);
    [audio checkHealth];
    assert(!audio.running && outputSelections == 1 && defaultDevice == 91);
}

static void TestOutputCoverage(void) {
    unsigned writes = hardwareWrites, switches = outputSelections;
    NSDictionary *macMix = @{@"music":@{@"volume":@0.4, @"muted":@YES}};
    testDefaults.values = [@{UVLocalApplicationPreferences:macMix} mutableCopy];
    UVApplicationTestAudio *audio = [UVApplicationTestAudio new];
    audio.scanHAL = YES;
    audio.created = [NSMutableArray array];
    audio.discovery = @[Source(@"music", @[@10])];
    defaultDevice = localDevice;
    hardwareLevel = 0.23f;
    hardwareMute = 0;
    transport = kAudioDeviceTransportTypeBuiltIn;
    outputTerminal = kAudioStreamTerminalTypeHeadphones;
    hardwareUID = @"jack";
    NSDictionary *jack = audio.devices.firstObject;
    assert(UVUsesSystemVolume(jack) && [jack[@"isHeadphones"] boolValue]);
    assert([jack[@"outputChannels"] unsignedIntValue] == 2 && [jack[@"sampleRate"] doubleValue] == 48000);
    assert([audio followSystemDevice:jack] && !audio.masterOnly && !audio.created.count);
    assert([audio setApplicationVolume:0.5f forID:@"music" error:nil]);
    Close([audio.created.lastObject renderGain], 0.25f);
    [audio stop];
    assert([testDefaults.values[UVLocalApplicationPreferences] isEqual:macMix]);

    // The same transport can expose a fixed output, native stereo playback,
    // or a duplex interface. Only the first needs an explicit software master.
    transport = kAudioDeviceTransportTypeUSB;
    hardwareUID = @"dac";
    outputTerminal = kAudioStreamTerminalTypeSpeaker;
    canSetVolume = NO;
    NSDictionary *fixed = audio.devices.firstObject;
    assert([fixed[@"isUSB"] boolValue] && !UVUsesSystemVolume(fixed));
    assert(![audio followSystemDevice:fixed] && !audio.running);
    canSetVolume = YES;
    rejectReads = YES;
    NSDictionary *dac = audio.devices.firstObject;
    assert(UVUsesSystemVolume(dac) && ![dac[@"isHeadphones"] boolValue]);
    assert(![audio followSystemDevice:dac]); // Read failure never enables a software tap.
    rejectReads = NO;
    assert([audio followSystemDevice:dac] && !audio.masterOnly);
    assert(audio.created.count == 1); // Neither speaker nor headphone settings leaked.
    assert([audio setApplicationVolume:0.3f forID:@"music" error:nil]);
    inputChannels = 1;
    [audio checkHealth];
    assert(!audio.running);
    assert([audio followSystemDevice:audio.devices.firstObject] && audio.masterOnly && !audio.applications.count);
    [audio resetApplicationVolumes]; // The stereo preset survives a call.
    [audio stop];
    inputChannels = 0;
    assert([audio followSystemDevice:audio.devices.firstObject] && !audio.masterOnly);
    Close([audio.created.lastObject renderGain], 0.09f);
    hardwareUID = @"replacement";
    audio.volume = 0.97f;
    assert(!audio.ownsDefaultOutput && hardwareLevel == 0.23f);
    [audio checkHealth];
    assert(!audio.running);

    for (NSNumber *count in @[@1, @6]) {
        outputChannels = count.unsignedIntValue;
        assert([audio followSystemDevice:audio.devices.firstObject] && audio.masterOnly);
        [audio stop];
        canSetMute = NO;
        assert(!audio.devices.count);
        canSetMute = YES;
    }
    outputChannels = 0;
    assert(!audio.devices.count);
    outputChannels = 2;
    rejectLayout = YES;
    assert(!audio.devices.count);
    rejectLayout = NO;
    hardwareSampleRate = 384000;
    assert([audio followSystemDevice:audio.devices.firstObject] && audio.masterOnly);
    [audio stop];
    hardwareSampleRate = 48000;
    for (NSNumber *kind in @[@(kAudioDeviceTransportTypeHDMI), @(kAudioDeviceTransportTypeDisplayPort)]) {
        transport = kind.unsignedIntValue;
        assert([audio.devices.firstObject[@"isDisplay"] boolValue] && UVUsesSystemVolume(audio.devices.firstObject));
        canSetMute = NO;
        assert([audio.devices.firstObject[@"isDisplay"] boolValue] && !UVUsesSystemVolume(audio.devices.firstObject));
        canSetMute = YES;
    }
    transport = kAudioDeviceTransportTypeAirPlay;
    assert([audio.devices.firstObject[@"isAirPlay"] boolValue] && [audio.devices.firstObject[@"masterOnly"] boolValue]);
    transport = kAudioDeviceTransportTypeAggregate;
    assert(!audio.devices.count);
    transport = kAudioDeviceTransportTypeVirtual;
    assert(!audio.devices.count && hardwareWrites == writes && outputSelections == switches);

    // A successful HAL call alone does not establish ownership.
    transport = kAudioDeviceTransportTypeUSB;
    defaultDevice = 91;
    ignoreSelection = YES;
    NSError *error = nil;
    assert(![audio startDeviceUID:hardwareUID error:&error] && error && !audio.running);
    assert(defaultDevice == 91 && outputSelections == switches + 1 && hardwareWrites == writes);
    ignoreSelection = NO;
    hardwareUID = nil;
}

int main(void) {
    @autoreleasepool {
        // Truncated or inconsistent HAL buffers must not be read as proof
        // that a device lacks inputs.
        AudioBufferList layout = {1, {{2, 0, NULL}}};
        assert(ChannelCount(&layout, sizeof(layout)) == 2);
        assert(ChannelCount(&layout, 0) == UINT32_MAX);
        assert(ChannelCount(&layout, sizeof(layout) - 1) == UINT32_MAX);
        layout.mNumberBuffers = 2;
        assert(ChannelCount(&layout, sizeof(layout)) == UINT32_MAX);
        layout.mNumberBuffers = 0;
        assert(ChannelCount(&layout, sizeof(UInt32)) == 0);
        // An embedded browser helper resolves to the parent app, while a
        // shared system service with no .app path does not get guessed as Safari.
        NSURL *directory = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString]];
        NSURL *outer = [directory URLByAppendingPathComponent:@"Browser.app"];
        NSURL *inner = [outer URLByAppendingPathComponent:@"Contents/Frameworks/Helper.app"];
        NSFileManager *files = NSFileManager.defaultManager;
        assert([files createDirectoryAtURL:[inner URLByAppendingPathComponent:@"Contents"] withIntermediateDirectories:YES attributes:nil error:nil]);
        assert(([@{@"CFBundleIdentifier":@"test.browser", @"CFBundleName":@"Browser"}
            writeToURL:[outer URLByAppendingPathComponent:@"Contents/Info.plist"] atomically:YES]));
        assert([@{@"CFBundleIdentifier":@"test.browser.helper"}
            writeToURL:[inner URLByAppendingPathComponent:@"Contents/Info.plist"] atomically:YES]);
        assert([ApplicationBundle(inner).bundleIdentifier isEqual:@"test.browser"]);
        assert(!ApplicationBundle([NSURL fileURLWithPath:@"/System/Library/Frameworks/WebKit.framework/XPCServices/WebContent.xpc"]));
        [files removeItemAtURL:directory error:nil];
        testDefaults = [UVMemoryDefaults new]; testDefaults.values = [NSMutableDictionary dictionary];
        events = [NSMutableArray array];
        UVApplicationTestAudio *audio = Audio();
        // Failed scans must not tear down live audio or substitute stale
        // devices for a confirmed disconnect or a new activation.
        NSArray *speakers = @[@{@"uid":@"test-speaker", @"id":@10}];
        audio.deviceScan = speakers;
        assert([audio.devices isEqual:speakers]);
        audio.deviceScan = nil;
        assert([audio.devices isEqual:speakers]);
        audio.deviceScan = @[];
        assert(audio.devices.count == 0);
        audio.deviceScan = speakers;
        assert([audio.devices isEqual:speakers]);
        audio.failedProbes = 1;
        [audio checkHealth];
        assert(audio.running && audio.lastError.length == 0);
        audio.failedProbes = 2;
        [audio checkHealth];
        assert(!audio.running && audio.lastError.length > 0);
        audio.deviceScan = nil;
        assert(audio.devices.count == 0);

        audio = Audio();
        assert(audio.applications.count == 2 && audio.created.count == 0);
        assert([audio.applications[0][@"volume"] floatValue] == 1);
        assert([audio setApplicationVolume:0.5 forID:@"music" error:nil]);
        assert(audio.created.count == 1);
        assert(([events isEqual:@[@"prepare", @"exclude"]]));
        UVFakeApplicationRoute *music = audio.created.lastObject;
        Close([music renderGain], 0.0625); // (master 0.5)^2 * (app 0.5)^2
        assert(([audio.excluded isEqual:@[@10, @999]]));
        assert([audio setApplicationVolume:0.25 forID:@"browser" error:nil]);
        UVFakeApplicationRoute *browser = audio.created.lastObject;
        Close([browser renderGain], 0.015625);
        Close([music renderGain], 0.0625); // another app is unaffected
        audio.volume = 0.8;
        Close([music renderGain], 0.16);
        Close([browser renderGain], 0.04);
        audio.muted = YES;
        Close([music renderGain], 0); Close([browser renderGain], 0);
        audio.muted = NO;
        assert([audio setApplicationMuted:YES forID:@"music" error:nil]);
        Close([music renderGain], 0); Close([browser renderGain], 0.04);
        assert([audio setApplicationMuted:NO forID:@"music" error:nil]);
        Close([music renderGain], 0.16);
        assert([audio setApplicationVolume:NAN forID:@"music" error:nil]);
        Close([music renderGain], 0);
        assert([audio setApplicationVolume:2 forID:@"music" error:nil]);
        Close([music renderGain], 0.64);
        assert(audio.created.count == 2); // slider/100%/mute never rebuild a route
        NSError *error = nil;
        assert(![audio setApplicationVolume:0.1 forID:@"gone" error:&error] && error);
        NSDictionary *saved = testDefaults.values[UVApplicationPreferences];
        assert([saved[@"browser"][@"volume"] floatValue] == 0.25);

        // Process restart replaces the route, including all browser helpers.
        [events removeAllObjects];
        audio.discovery = @[Source(@"music", @[@10]), Source(@"browser", @[@22, @23])];
        [audio refreshApplications];
        assert(([events isEqual:@[@"prepare", @"exclude", @"stop"]]));
        assert(browser.stopped);
        browser = audio.created.lastObject;
        assert(([audio.excluded isEqual:@[@10, @22, @23, @999]]));
        Close([browser renderGain], 0.04);

        // A vanished application returns its process IDs to the master BEFORE
        // its old tap is stopped. Other application settings remain intact.
        [events removeAllObjects];
        audio.discovery = @[Source(@"browser", @[@22, @23])];
        [audio refreshApplications];
        assert(([events isEqual:@[@"exclude", @"stop"]]));
        assert(music.stopped && !browser.stopped);
        assert(([audio.excluded isEqual:@[@22, @23, @999]]));
        [audio resetApplicationVolumes];
        Close([browser renderGain], 0.64);
        assert([testDefaults.values[UVApplicationPreferences] count] == 0);
        [audio stop];
        assert(browser.stopped);
        assert(![audio.applications[0][@"controllable"] boolValue]);

        // Failed preparation and failed master mutation are transactional: no
        // applied state/persistence claims, old sound route stays in place.
        audio = Audio();
        audio.failPrepare = YES;
        assert(![audio setApplicationVolume:0.2 forID:@"music" error:&error]);
        assert([audio.applications[0][@"volume"] floatValue] == 1);
        assert([testDefaults.values[UVApplicationPreferences] count] == 0);
        audio.failPrepare = NO; audio.failActivation = YES;
        [events removeAllObjects];
        assert(![audio setApplicationMuted:YES forID:@"music" error:&error]);
        assert(audio.created.lastObject.stopped);
        assert(![events containsObject:@"exclude"]); // never alter master if mute arming fails
        assert(![audio.applications[0][@"muted"] boolValue]);
        audio.failActivation = NO; audio.failExclusions = YES;
        assert(![audio setApplicationMuted:YES forID:@"music" error:&error]);
        assert(audio.created.lastObject.stopped);
        assert(![audio.applications[0][@"muted"] boolValue]);
        assert(audio.muted && audio.applicationSafetyError.length > 0);
        assert([testDefaults.values[UVApplicationPreferences] count] == 0);
        audio.muted = NO; // Only an explicit user action clears a safety mute.
        audio.failExclusions = NO;
        assert([audio setApplicationVolume:0.3 forID:@"music" error:nil]);
        music = audio.created.lastObject;
        Close([music renderGain], 0.0225);
        audio.failExclusions = YES;
        audio.discovery = @[Source(@"music", @[@11])];
        [audio refreshApplications];
        assert(!music.stopped && audio.created.lastObject.stopped);
        Close([music renderGain], 0.0225);
        assert(([audio.excluded isEqual:@[@10, @999]]));
        audio.failExclusions = NO;
        [audio stop];

        // An app failure cannot prevent another app's process replacement or
        // ordinary volume update. Failed healthy routes remain available, while
        // an unhealthy route falls back to the master after exclusion succeeds.
        [testDefaults.values removeAllObjects];
        audio = Audio();
        assert([audio setApplicationVolume:0.4 forID:@"music" error:nil]);
        music = audio.created.lastObject;
        assert([audio setApplicationVolume:0.6 forID:@"browser" error:nil]);
        browser = audio.created.lastObject;
        audio.failedProcesses = [NSSet setWithObject:@22];
        audio.discovery = @[Source(@"music", @[@11]), Source(@"browser", @[@22])];
        [events removeAllObjects];
        [audio refreshApplications];
        assert(music.stopped && !browser.stopped);
        music = audio.created.lastObject;
        assert(([audio.excluded isEqual:@[@11, @20, @21, @999]]));
        Close([music renderGain], 0.04); Close([browser renderGain], 0.09);
        [events removeAllObjects];
        [audio refreshApplications];
        assert(events.count == 0); // bounded retry, not a blocking prepare each second
        browser.healthy = NO;
        [audio refreshApplications];
        assert(browser.stopped);
        assert(([audio.excluded isEqual:@[@11, @999]])); // failed app is master-controlled
        assert([audio.applications[1][@"error"] length] > 0);
        assert(![audio.applications[1][@"applied"] boolValue] && !audio.muted);
        assert([audio setApplicationVolume:0.7 forID:@"music" error:nil]);
        Close([music renderGain], 0.1225);
        assert([testDefaults.values[UVApplicationPreferences][@"music"][@"volume"] floatValue] == 0.7f);
        [events removeAllObjects]; audio.clock += 3;
        [audio refreshApplications];
        assert(([events isEqual:@[@"prepare"]]));
        [events removeAllObjects];
        [audio refreshApplications]; assert(events.count == 0);
        audio.failedProcesses = nil;
        assert([audio setApplicationVolume:0.5 forID:@"browser" error:nil]); // explicit retry bypasses backoff
        browser = audio.created.lastObject;
        Close([browser renderGain], 0.0625);
        assert([audio.applications[1][@"error"] length] == 0);

        // A failed master exclusion mutation also backs off before allocating
        // replacement aggregates again, retaining old routes during the delay.
        audio.failExclusions = YES;
        audio.discovery = @[Source(@"music", @[@12]), Source(@"browser", @[@22])];
        [audio refreshApplications];
        assert(!music.stopped);
        [events removeAllObjects];
        [audio refreshApplications]; assert(events.count == 0);
        audio.failExclusions = NO; audio.clock += 3;
        [audio refreshApplications]; assert(music.stopped);
        [audio stop];
        testDefaults.values[UVApplicationPreferences] = @{@"music":@{@"volume":@0.3, @"muted":@NO}};

        // Settings follow the stable application identifier across launches.
        audio = Audio();
        assert(audio.created.count == 1);
        Close([audio.created.lastObject renderGain], 0.0225);
        [audio stop];

        // Losing an independent app mute is fail-closed: before the app can
        // return to the master route, all live DSPs are silenced immediately.
        // This safety state is visible, unpersisted, and not automatically
        // undone when the failed route recovers.
        [testDefaults.values removeAllObjects];
        audio = Audio();
        assert([audio setApplicationVolume:0.4 forID:@"music" error:nil]);
        music = audio.created.lastObject;
        Close([music renderGain], 0.04);
        assert([audio setApplicationMuted:YES forID:@"browser" error:nil]);
        browser = audio.created.lastObject;
        assert([audio.applications[1][@"applied"] boolValue]);
        NSDictionary *mutePreference = [testDefaults.values[UVApplicationPreferences] copy];
        browser.healthy = NO;
        audio.failedProcesses = [NSSet setWithObject:@20];
        [audio refreshApplications];
        assert(audio.muted && audio.applicationSafetyError.length > 0);
        assert([audio.applications[1][@"muted"] boolValue]);
        assert(![audio.applications[1][@"applied"] boolValue]);
        assert(browser.stopped);
        assert([mutePreference isEqual:testDefaults.values[UVApplicationPreferences]]);
        assert([music renderFirstSample] == 0); // no normal 10ms gain tail
        // Volume keys and master slider both request an unmute. They must
        // not briefly restore sound before the next health check runs.
        audio.muted = NO;
        assert(audio.muted && audio.applicationSafetyError.length > 0);
        Close([music renderGain], 0);
        audio.failedProcesses = nil; audio.clock += 3;
        [audio refreshApplications];
        browser = audio.created.lastObject;
        assert([audio.applications[1][@"applied"] boolValue]);
        assert(audio.muted && audio.applicationSafetyError.length > 0);
        Close([music renderGain], 0); Close([browser renderGain], 0);
        audio.muted = NO;
        assert(audio.applicationSafetyError.length == 0);
        Close([music renderGain], 0.04); Close([browser renderGain], 0);

        // A healthy old mute covering only some of a browser's new helpers is
        // not sufficient. A failed replacement must silence master too.
        audio.discovery = @[Source(@"music", @[@10]), Source(@"browser", @[@20, @21, @22])];
        audio.failedProcesses = [NSSet setWithObject:@22];
        [audio refreshApplications];
        assert(!browser.stopped && audio.muted);
        assert(![audio.applications[1][@"applied"] boolValue]);
        assert([music renderFirstSample] == 0);
        audio.muted = NO;
        assert(audio.muted);
        [audio stop];

        // A slider at zero needs the same protection as the mute button.
        // Resetting the app clears the broken silence requirement, but does
        // not itself unmute the master.
        [testDefaults.values removeAllObjects];
        audio = Audio();
        assert([audio setApplicationVolume:0.4 forID:@"music" error:nil]);
        music = audio.created.lastObject;
        assert([audio setApplicationVolume:0 forID:@"browser" error:nil]);
        browser = audio.created.lastObject;
        Close([music renderGain], 0.04);
        browser.healthy = NO;
        audio.failPrepare = YES;
        [audio refreshApplications];
        assert(browser.stopped && audio.muted && audio.applicationSafetyError.length);
        audio.muted = NO;
        assert(audio.muted && [music renderFirstSample] == 0);
        [audio resetApplicationVolumes];
        assert(audio.muted);
        audio.muted = NO;
        assert(!audio.muted && !audio.applicationSafetyError.length);
        Close([music renderGain], 0.25);
        [audio stop];

        // An unmute can fail after the old tap broke, before the periodic
        // check has run. Rollback must cover the original silent setting.
        [testDefaults.values removeAllObjects];
        audio = Audio();
        assert([audio setApplicationMuted:YES forID:@"browser" error:nil]);
        browser = audio.created.lastObject;
        browser.healthy = NO;
        audio.failPrepare = YES;
        assert(![audio setApplicationMuted:NO forID:@"browser" error:&error]);
        assert([audio.applications[1][@"muted"] boolValue]);
        assert(audio.muted && audio.applicationSafetyError.length);
        assert(![audio setApplicationVolume:0.7 forID:@"browser" error:&error]);
        assert([audio.applications[1][@"muted"] boolValue]);
        assert([audio.applications[1][@"volume"] floatValue] == 1);
        assert([testDefaults.values[UVApplicationPreferences][@"browser"][@"muted"] boolValue]);
        assert([testDefaults.values[UVApplicationPreferences][@"browser"][@"volume"] floatValue] == 1);
        audio.failPrepare = NO;
        assert([audio setApplicationVolume:0.6 forID:@"browser" error:nil]);
        assert(![audio.applications[1][@"muted"] boolValue]);
        assert(audio.muted && audio.applicationSafetyError.length);
        audio.muted = NO;
        Close([audio.created.lastObject renderGain], 0.09);
        [audio stop];

        // Dragging an existing app slider should not issue HAL reads for
        // every other app, nor bypass an unhealthy target's failure.
        [testDefaults.values removeAllObjects];
        audio = Audio();
        assert([audio setApplicationVolume:0.4 forID:@"music" error:nil]);
        music = audio.created.lastObject;
        assert([audio setApplicationVolume:0.5 forID:@"browser" error:nil]);
        browser = audio.created.lastObject;
        browser.healthChecks = 0;
        for (unsigned i = 1; i <= 100; ++i)
            assert([audio setApplicationVolume:(float)i / 100 forID:@"music" error:nil]);
        assert(browser.healthChecks == 0 && audio.created.count == 2);
        Close([music renderGain], 0.25);
        Close([browser renderGain], 0.0625);
        music.healthy = NO;
        audio.failPrepare = YES;
        assert(![audio setApplicationVolume:0.3 forID:@"music" error:&error]);
        assert([audio.applications[0][@"volume"] floatValue] == 1);
        [audio stop];

        // Master mute remains authoritative through application process
        // replacement and reset. Neither operation may emit audible PCM or
        // unmute master control as a side effect.
        [testDefaults.values removeAllObjects];
        audio = Audio();
        assert([audio setApplicationVolume:0.4 forID:@"music" error:nil]);
        audio.muted = YES;
        music = audio.created.lastObject;
        Close([music renderGain], 0);
        audio.discovery = @[Source(@"music", @[@11])];
        [audio refreshApplications];
        assert(music.stopped && audio.muted);
        music = audio.created.lastObject;
        Close([music renderGain], 0);
        assert([audio setApplicationMuted:YES forID:@"music" error:nil]);
        [audio resetApplicationVolumes];
        assert(audio.muted && audio.volume == 0.5f);
        assert(![audio.applications[0][@"muted"] boolValue]);
        Close([music renderGain], 0);
        audio.muted = NO;
        Close([music renderGain], 0.25);
        [audio stop];

        // A failed/partial HAL scan is not evidence that muted processes have
        // exited. Preserve the last complete snapshot and its live exclusions;
        // a subsequent successful empty scan still cleans up genuine exits.
        [testDefaults.values removeAllObjects];
        audio = Audio();
        assert([audio setApplicationMuted:YES forID:@"music" error:nil]);
        music = audio.created.lastObject;
        NSArray *beforeRows = audio.applications;
        NSArray *beforeExclusions = audio.excluded;
        NSDictionary *beforeSettings = [testDefaults.values[UVApplicationPreferences] copy];
        audio.failDiscovery = YES;
        audio.discovery = @[];
        [events removeAllObjects];
        [audio refreshApplications];
        assert(events.count == 0 && !music.stopped);
        assert([audio.applications isEqual:beforeRows]);
        assert([audio.excluded isEqual:beforeExclusions]);
        assert([testDefaults.values[UVApplicationPreferences] isEqual:beforeSettings]);
        Close([music renderGain], 0);
        // Keeping stale metadata must not suppress the independent safety
        // check when its existing muted route also becomes unhealthy.
        music.healthy = NO;
        [audio refreshApplications];
        assert(audio.muted && audio.applicationSafetyError.length > 0);
        assert(!music.stopped);
        audio.failDiscovery = NO;
        [audio refreshApplications];
        assert(music.stopped && audio.applications.count == 0);
        assert(([audio.excluded isEqual:@[@999]]));
        [audio stop];

        // A registered/active application on another output device has no
        // process objects in this route. It must not accept a misleading saved
        // adjustment, create a tap, or affect the controlled app's PCM.
        [testDefaults.values removeAllObjects];
        audio = Audio();
        assert([audio setApplicationVolume:0.4 forID:@"music" error:nil]);
        music = audio.created.lastObject;
        audio.discovery = @[Source(@"music", @[@10]), Source(@"browser", @[])];
        [audio refreshApplications];
        assert([audio.applications[0][@"controllable"] boolValue]);
        assert(![audio.applications[1][@"controllable"] boolValue]);
        NSUInteger routeCount = audio.created.count;
        NSDictionary *before = [testDefaults.values[UVApplicationPreferences] copy];
        error = nil;
        assert(![audio setApplicationMuted:YES forID:@"browser" error:&error] && error);
        error = nil;
        assert(![audio setApplicationVolume:0.1 forID:@"browser" error:&error] && error);
        assert(audio.created.count == routeCount);
        assert([before isEqual:testDefaults.values[UVApplicationPreferences]]);
        Close([music renderGain], 0.04);
        [audio stop];
        assert(![audio.applications[0][@"controllable"] boolValue]);
        error = nil;
        assert(![audio setApplicationVolume:0.2 forID:@"music" error:&error] && error);
        assert([before isEqual:testDefaults.values[UVApplicationPreferences]]);

        // Corrupted persisted values are sanitized, and nonpersistent PID-only
        // sources never leave stale saved controls for a later reused PID.
        testDefaults.values[UVApplicationPreferences] = @{@"music":@{@"volume":@"bad", @"muted":@[]},
            @"invalid":@42, @"pid:42":@{@"volume":@0.1, @"muted":@YES}};
        audio = Audio();
        assert(audio.created.count == 0 && [audio.applications[0][@"volume"] floatValue] == 1);
        audio.discovery = @[Source(@"pid:42", @[@42])];
        [audio refreshApplications];
        assert(![audio.applications[0][@"muted"] boolValue] && audio.created.count == 0);
        assert([audio setApplicationVolume:0.4 forID:@"pid:42" error:nil]);
        assert(!testDefaults.values[UVApplicationPreferences][@"pid:42"]);
        audio.discovery = @[]; [audio refreshApplications];
        audio.discovery = @[Source(@"pid:42", @[@44])]; [audio refreshApplications];
        assert([audio.applications[0][@"volume"] floatValue] == 1);
        [audio stop];
        TestFeedbackData();
        TestLocalVolume();
        TestBluetoothVolume();
        TestOutputCoverage();
        puts("Application audio: passed (device probes, gain, mute, helpers, restart, rollback, persistence, reset, output isolation, zero-level and mute protection, slider isolation, native volume, Bluetooth, wired headphones, USB DAC, HDMI/DisplayPort, AirPlay, call profiles and route changes).");
    }
    return 0;
}
