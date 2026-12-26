#import "InputController.h"
#import <CoreAudio/CoreAudio.h>
#import <AudioToolbox/AudioHardwareService.h>
#include <math.h>

typedef AudioObjectPropertyAddress UVAddress;

static const UVAddress UVDefaultInput = {
    kAudioHardwarePropertyDefaultInputDevice, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain
};

static UVAddress Global(AudioObjectPropertySelector selector) {
    return (UVAddress){selector, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain};
}

static UVAddress Input(AudioObjectPropertySelector selector) {
    return (UVAddress){selector, kAudioDevicePropertyScopeInput, kAudioObjectPropertyElementMain};
}

static BOOL Read(AudioObjectID object, UVAddress address, UInt32 size, void *data) {
    UInt32 actual = size;
    return object && AudioObjectGetPropertyData(object, &address, 0, NULL, &actual, data) == noErr && actual == size;
}

static NSData *ReadList(AudioObjectID object, UVAddress address) {
    UInt32 size = 0;
    if (AudioObjectGetPropertyDataSize(object, &address, 0, NULL, &size) != noErr || !size || size > 1024 * 1024)
        return nil;
    NSMutableData *data = [NSMutableData dataWithLength:size];
    if (AudioObjectGetPropertyData(object, &address, 0, NULL, &size, data.mutableBytes) != noErr ||
        size > data.length) return nil;
    data.length = size;
    return data;
}

static UInt32 Number(AudioObjectID object, UVAddress address) {
    UInt32 value = 0;
    return Read(object, address, sizeof(value), &value) ? value : 0;
}

static NSString *String(AudioDeviceID device, AudioObjectPropertySelector selector) {
    CFStringRef string = NULL;
    BOOL ok = Read(device, Global(selector), sizeof(string), &string);
    NSString *result = CFBridgingRelease(string);
    return ok && [result isKindOfClass:NSString.class] ? result : nil;
}

static BOOL Writable(AudioObjectID object, UVAddress address) {
    Boolean writable = false;
    return AudioObjectIsPropertySettable(object, &address, &writable) == noErr && writable;
}

static UInt32 InputChannels(AudioDeviceID device) {
    NSData *data = ReadList(device, Input(kAudioDevicePropertyStreamConfiguration));
    const AudioBufferList *list = data.bytes;
    const size_t header = offsetof(AudioBufferList, mBuffers);
    if (data.length < header || list->mNumberBuffers > (data.length - header) / sizeof(AudioBuffer)) return 0;
    UInt32 channels = 0;
    for (UInt32 i = 0; i < list->mNumberBuffers; ++i) {
        UInt32 count = list->mBuffers[i].mNumberChannels;
        if (count > UINT32_MAX - channels) return 0;
        channels += count;
    }
    return channels;
}

static BOOL SameDevice(NSDictionary *device, AudioDeviceID identifier) {
    return identifier && [device[@"id"] isEqual:@(identifier)] &&
        Number(identifier, Global(kAudioDevicePropertyDeviceIsAlive)) == 1 &&
        [device[@"uid"] isEqual:String(identifier, kAudioDevicePropertyDeviceUID)];
}

static NSArray<NSDictionary *> *InputDevices(AudioDeviceID selected) {
    NSData *data = ReadList(kAudioObjectSystemObject, Global(kAudioHardwarePropertyDevices));
    if (data.length % sizeof(AudioDeviceID)) return @[];
    const AudioDeviceID *ids = data.bytes;
    BOOL writable = Writable(kAudioObjectSystemObject, UVDefaultInput);
    NSMutableArray *devices = [NSMutableArray array];
    for (NSUInteger i = 0; i < data.length / sizeof(AudioDeviceID); ++i) {
        AudioDeviceID device = ids[i];
        if (Number(device, Global(kAudioDevicePropertyDeviceIsAlive)) != 1 || !InputChannels(device)) continue;
        NSString *uid = String(device, kAudioDevicePropertyDeviceUID);
        // The mixer's private process taps also advertise input streams.
        if (!uid.length || [uid hasPrefix:@"local.USBVolume."] || Number(device, Global(kAudioDevicePropertyIsHidden)))
            continue;
        NSString *name = String(device, kAudioObjectPropertyName);
        if (!name.length) continue;
        UInt32 transport = Number(device, Global(kAudioDevicePropertyTransportType));
        BOOL eligible = Number(device, Input(kAudioDevicePropertyDeviceCanBeDefaultDevice)) == 1;
        if (!eligible && device != selected) continue;
        BOOL bluetooth = transport == kAudioDeviceTransportTypeBluetooth || transport == kAudioDeviceTransportTypeBluetoothLE;
        BOOL software = transport == kAudioDeviceTransportTypeVirtual || transport == kAudioDeviceTransportTypeAggregate;
        [devices addObject:@{@"id":@(device), @"uid":uid, @"name":name, @"isDefault":@(device == selected),
                            @"selectable":@(eligible && writable), @"isBuiltIn":@(transport == kAudioDeviceTransportTypeBuiltIn),
                            @"isUSB":@(transport == kAudioDeviceTransportTypeUSB), @"isBluetooth":@(bluetooth),
                            @"isVirtual":@(software)}];
    }
    return devices;
}

typedef struct {
    float volume;
    BOOL muted;
    UVAddress volumeControl, muteControl; // zero selector when unreadable
    BOOL canSetVolume, canSetMute;
} InputLevels;

static BOOL ValidLevel(float value) { return isfinite(value) && value >= 0 && value <= 1; }

static InputLevels ReadLevels(AudioDeviceID device) {
    InputLevels levels = {0};
    UInt32 channels = InputChannels(device);
    if (!channels) return levels;
    // A channel control represents the entire microphone only in mono.
    // Never claim to mute a stereo interface by muting its first channel.
    UVAddress gain[] = {
        Input(kAudioDevicePropertyVolumeScalar),
        Input(kAudioHardwareServiceDeviceProperty_VirtualMainVolume),
        {kAudioDevicePropertyVolumeScalar, kAudioDevicePropertyScopeInput, 1}
    };
    for (int i = 0; i < (channels == 1 ? 3 : 2); ++i) {
        Float32 value = 0;
        if (!Read(device, gain[i], sizeof(value), &value) || !ValidLevel(value)) continue;
        levels.volumeControl = gain[i];
        levels.volume = value;
        levels.canSetVolume = Writable(device, gain[i]);
        break;
    }
    UVAddress mute = Input(kAudioDevicePropertyMute);
    for (UInt32 element = 0; element < (channels == 1 ? 2u : 1u); ++element) {
        mute.mElement = element;
        UInt32 value = 0;
        if (!Read(device, mute, sizeof(value), &value) || value > 1) continue;
        levels.muteControl = mute;
        levels.muted = value == 1;
        levels.canSetMute = Writable(device, mute);
        break;
    }
    return levels;
}

@implementation UVInputController {
    InputLevels _levels;
}

- (instancetype)init {
    if ((self = [super init])) _devices = @[];
    return self;
}

- (BOOL)hasVolume { return _levels.volumeControl.mSelector != 0; }
- (BOOL)hasMute { return _levels.muteControl.mSelector != 0; }
- (float)volume { return _levels.volume; }
- (BOOL)muted { return _levels.muted; }
- (BOOL)canSetVolume { return _levels.canSetVolume; }
- (BOOL)canSetMute { return _levels.canSetMute; }

- (BOOL)updateLevels:(InputLevels)next {
    BOOL changed = next.volume != _levels.volume || next.muted != _levels.muted ||
        next.volumeControl.mSelector != _levels.volumeControl.mSelector ||
        next.muteControl.mSelector != _levels.muteControl.mSelector ||
        next.canSetVolume != _levels.canSetVolume || next.canSetMute != _levels.canSetMute;
    _levels = next;
    return changed;
}

- (BOOL)refresh {
    AudioDeviceID selected = Number(kAudioObjectSystemObject, UVDefaultInput);
    NSArray *devices = InputDevices(selected);
    NSDictionary *current = nil;
    for (NSDictionary *device in devices) {
        if ([device[@"isDefault"] boolValue]) { current = device; break; }
    }
    InputLevels next = current ? ReadLevels(selected) : (InputLevels){0};
    // A switch or unplug can race a scan. Do not publish an old control as the new device's.
    if (Number(kAudioObjectSystemObject, UVDefaultInput) != selected || (current && !SameDevice(current, selected))) {
        devices = @[];
        current = nil;
        next = (InputLevels){0};
    }
    BOOL changed = ![_devices isEqual:devices];
    _devices = [devices copy];
    _currentDevice = current;
    return [self updateLevels:next] || changed;
}

- (BOOL)refreshLevels {
    AudioDeviceID selected = Number(kAudioObjectSystemObject, UVDefaultInput);
    if (!selected && !_currentDevice) return NO;
    if (!SameDevice(_currentDevice, selected)) return [self refresh];
    InputLevels next = ReadLevels(selected);
    if (Number(kAudioObjectSystemObject, UVDefaultInput) != selected) return [self refresh];
    return [self updateLevels:next];
}

- (BOOL)selectDevice:(NSDictionary *)device {
    AudioDeviceID identifier = [device[@"id"] unsignedIntValue];
    BOOL accepted = NO;
    if ([device[@"selectable"] boolValue] && [_devices containsObject:device] && InputChannels(identifier) &&
        Number(identifier, Input(kAudioDevicePropertyDeviceCanBeDefaultDevice)) == 1 &&
        Writable(kAudioObjectSystemObject, UVDefaultInput) && SameDevice(device, identifier)) {
        accepted = Number(kAudioObjectSystemObject, UVDefaultInput) == identifier ||
            AudioObjectSetPropertyData(kAudioObjectSystemObject, &UVDefaultInput, 0, NULL,
                                       sizeof(identifier), &identifier) == noErr;
    }
    [self refresh];
    return accepted;
}

- (BOOL)writeValue:(const void *)value size:(UInt32)size mute:(BOOL)mute forDevice:(NSDictionary *)device {
    AudioDeviceID identifier = Number(kAudioObjectSystemObject, UVDefaultInput);
    BOOL accepted = NO;
    if ([_currentDevice isEqual:device] && SameDevice(device, identifier)) {
        InputLevels levels = ReadLevels(identifier);
        UVAddress control = mute ? levels.muteControl : levels.volumeControl;
        if ((mute ? levels.canSetMute : levels.canSetVolume) && SameDevice(device, identifier) &&
            Number(kAudioObjectSystemObject, UVDefaultInput) == identifier) {
            accepted = AudioObjectSetPropertyData(identifier, &control, 0, NULL, size, value) == noErr;
        }
    }
    [self refreshLevels];
    return accepted;
}

- (BOOL)setVolume:(float)volume forDevice:(NSDictionary *)device {
    return ValidLevel(volume) && [self writeValue:&volume size:sizeof(volume) mute:NO forDevice:device];
}

- (BOOL)setMuted:(BOOL)muted forDevice:(NSDictionary *)device {
    UInt32 value = muted ? 1 : 0;
    return [self writeValue:&value size:sizeof(value) mute:YES forDevice:device];
}
@end
