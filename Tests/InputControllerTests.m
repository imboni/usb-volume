// This executable replaces every HAL call used by InputController. No physical
// device is queried, switched, recorded, muted, or adjusted during testing.
#import "../Sources/InputController.m"
#include <assert.h>

enum { BuiltIn = 12, USB, Headset, OutputOnly, Virtual, Private, Hidden, Dead, Ineligible };
static const AudioDeviceID ids[] = {BuiltIn, USB, Headset, OutputOnly, Virtual, Private, Hidden, Dead, Ineligible};
static AudioDeviceID selected = BuiltIn;
static BOOL replaced, failWrite, failList, shortList, invalidConfig, inputLocked, gainLocked, muteLocked;
static BOOL supportsGain = YES, supportsMute = YES, virtualOnly, monoOnly, switchDuringRead;
static UInt32 mute, channels = 1;
static Float32 level = 0.4f;
static int writes, scans;
static AudioObjectPropertySelector shortRead;

static BOOL InputScope(AudioObjectPropertySelector selector) {
    return selector == kAudioDevicePropertyDeviceCanBeDefaultDevice ||
        selector == kAudioDevicePropertyStreamConfiguration || selector == kAudioDevicePropertyVolumeScalar ||
        selector == kAudioHardwareServiceDeviceProperty_VirtualMainVolume || selector == kAudioDevicePropertyMute;
}

OSStatus AudioObjectGetPropertyDataSize(AudioObjectID device, const UVAddress *address,
                                       UInt32 qualifierSize, const void *qualifier, UInt32 *size) {
    assert(!qualifierSize && !qualifier);
    if (address->mSelector == kAudioHardwarePropertyDevices) {
        assert(device == kAudioObjectSystemObject && address->mScope == kAudioObjectPropertyScopeGlobal);
        scans++;
        if (failList) return kAudioHardwareBadObjectError;
        *size = sizeof(ids);
    } else {
        assert(address->mSelector == kAudioDevicePropertyStreamConfiguration &&
               address->mScope == kAudioDevicePropertyScopeInput);
        *size = sizeof(AudioBufferList);
    }
    return noErr;
}

OSStatus AudioObjectGetPropertyData(AudioObjectID device, const UVAddress *address, UInt32 qualifierSize,
                                    const void *qualifier, UInt32 *size, void *data) {
    assert(!qualifierSize && !qualifier);
    AudioObjectPropertySelector selector = address->mSelector;
    assert(address->mScope == (InputScope(selector) ? kAudioDevicePropertyScopeInput : kAudioObjectPropertyScopeGlobal));
    if (selector == kAudioHardwarePropertyDevices) {
        assert(device == kAudioObjectSystemObject && *size == sizeof(ids));
        memcpy(data, ids, sizeof(ids));
        if (shortList) --*size;
        return noErr;
    }
    if (selector == kAudioDevicePropertyStreamConfiguration) {
        assert(*size == sizeof(AudioBufferList));
        AudioBufferList *list = data;
        list->mNumberBuffers = invalidConfig ? UINT32_MAX : 1;
        list->mBuffers[0].mNumberChannels = device == OutputOnly ? 0 : channels;
        return noErr;
    }
    if (selector == kAudioObjectPropertyName || selector == kAudioDevicePropertyDeviceUID) {
        assert(*size == sizeof(CFStringRef));
        NSString *name = [NSString stringWithFormat:@"Microphone %u", device];
        if (selector == kAudioDevicePropertyDeviceUID) {
            if (device == Private) name = @"local.USBVolume.application.test";
            else if (device == USB && replaced) name = @"new-usb-instance";
        }
        *(CFStringRef *)data = CFBridgingRetain(name);
        return noErr;
    }
    assert(*size == sizeof(UInt32));
    UInt32 value = 0;
    switch (selector) {
        case kAudioHardwarePropertyDefaultInputDevice:
            assert(device == kAudioObjectSystemObject);
            value = selected;
            break;
        case kAudioDevicePropertyDeviceIsAlive: value = device != Dead; break;
        case kAudioDevicePropertyIsHidden: value = device == Hidden; break;
        case kAudioDevicePropertyDeviceCanBeDefaultDevice: value = device != Ineligible; break;
        case kAudioDevicePropertyTransportType:
            value = device == BuiltIn ? kAudioDeviceTransportTypeBuiltIn :
                device == Headset ? kAudioDeviceTransportTypeBluetoothLE :
                device == Virtual ? kAudioDeviceTransportTypeVirtual : kAudioDeviceTransportTypeUSB;
            break;
        case kAudioDevicePropertyMute:
            if (!supportsMute || address->mElement != (UInt32)monoOnly) return kAudioHardwareUnknownPropertyError;
            value = mute;
            break;
        case kAudioDevicePropertyVolumeScalar:
        case kAudioHardwareServiceDeviceProperty_VirtualMainVolume:
            if (switchDuringRead) { selected = Headset; switchDuringRead = NO; }
            if (!supportsGain || address->mElement != (UInt32)monoOnly ||
                virtualOnly != (selector == kAudioHardwareServiceDeviceProperty_VirtualMainVolume))
                return kAudioHardwareUnknownPropertyError;
            memcpy(&value, &level, sizeof(value));
            break;
        default: abort();
    }
    memcpy(data, &value, sizeof(value));
    if (shortRead == selector) --*size;
    return noErr;
}

OSStatus AudioObjectIsPropertySettable(AudioObjectID device, const UVAddress *address, Boolean *writable) {
    if (address->mSelector == kAudioHardwarePropertyDefaultInputDevice) {
        assert(device == kAudioObjectSystemObject);
        *writable = !inputLocked;
    } else {
        assert(address->mScope == kAudioDevicePropertyScopeInput);
        *writable = address->mSelector == kAudioDevicePropertyMute ? !muteLocked : !gainLocked;
    }
    return noErr;
}

OSStatus AudioObjectSetPropertyData(AudioObjectID device, const UVAddress *address, UInt32 qualifierSize,
                                    const void *qualifier, UInt32 size, const void *data) {
    assert(!qualifierSize && !qualifier && size == 4);
    writes++;
    if (failWrite) return kAudioHardwareBadDeviceError;
    if (address->mSelector == kAudioHardwarePropertyDefaultInputDevice) {
        assert(device == kAudioObjectSystemObject && !inputLocked);
        selected = *(const AudioDeviceID *)data;
    } else {
        assert(device == selected && address->mScope == kAudioDevicePropertyScopeInput);
        if (address->mSelector == kAudioDevicePropertyMute) {
            assert(supportsMute && !muteLocked);
            mute = *(const UInt32 *)data;
        } else {
            assert(supportsGain && !gainLocked);
            assert(address->mSelector == (virtualOnly ? kAudioHardwareServiceDeviceProperty_VirtualMainVolume :
                                                       kAudioDevicePropertyVolumeScalar));
            level = *(const Float32 *)data;
        }
    }
    return noErr;
}

static void TestDiscovery(UVInputController *input) {
    assert(input.devices.count == 0 && !input.currentDevice && !input.canSetVolume);
    assert([input refresh] && input.devices.count == 4);
    assert([input.currentDevice[@"isBuiltIn"] boolValue] && [input.currentDevice[@"isDefault"] boolValue]);
    assert([input.devices[1][@"isUSB"] boolValue] && [input.devices[2][@"isBluetooth"] boolValue]);
    assert([input.devices[3][@"isVirtual"] boolValue] && ![input.devices[3][@"isDefault"] boolValue]);
    assert(![input refresh] && input.volume == level && input.canSetVolume && input.canSetMute);
    int before = scans;
    assert(![input refreshLevels] && scans == before);
    level = 0.7f;
    assert([input refreshLevels] && input.volume == level && scans == before);
    selected = USB;
    assert([input refreshLevels] && [input.currentDevice[@"isUSB"] boolValue] && scans == before + 1);
    selected = 0;
    assert([input refreshLevels] && !input.currentDevice && !input.hasVolume && !input.hasMute);
    assert(writes == 0);
    assert([input selectDevice:input.devices.firstObject] && selected == BuiltIn);
    assert([input selectDevice:input.currentDevice] && writes == 1);
    inputLocked = YES;
    assert(![input selectDevice:input.devices[1]] && ![input.devices[1][@"selectable"] boolValue]);
    inputLocked = NO;
    assert([input refresh]);
}

static void TestControls(UVInputController *input) {
    NSDictionary *device = input.currentDevice;
    int before = writes;
    assert([input setMuted:YES forDevice:device] && input.muted && input.volume == 0.7f);
    assert([input setVolume:0 forDevice:device] && !input.volume && input.muted);
    assert([input setVolume:1 forDevice:device] && input.volume == 1 && input.muted);
    assert([input setMuted:NO forDevice:device] && !input.muted && input.volume == 1);
    assert(writes == before + 4);
    for (NSNumber *invalid in @[@(NAN), @(INFINITY), @(-0.01), @(1.01)]) {
        assert(![input setVolume:invalid.floatValue forDevice:device]);
    }
    gainLocked = YES;
    assert(![input setVolume:0.4f forDevice:device] && input.hasVolume && !input.canSetVolume && input.canSetMute);
    gainLocked = NO;
    muteLocked = YES;
    assert(![input setMuted:YES forDevice:device] && !input.canSetMute && input.hasMute && input.canSetVolume);
    muteLocked = NO;
    supportsMute = NO;
    assert([input refreshLevels] && !input.hasMute && input.canSetVolume);
    supportsGain = NO;
    supportsMute = YES;
    assert([input refreshLevels] && !input.hasVolume && input.canSetMute);
    assert(writes == before + 4);
    supportsGain = YES;
    virtualOnly = YES;
    assert([input refreshLevels] && [input setVolume:0.33f forDevice:device] && level == 0.33f);
    virtualOnly = NO;
    monoOnly = YES;
    assert([input refreshLevels] && [input setMuted:YES forDevice:device] && input.muted);
    assert([input setVolume:0.44f forDevice:device] && input.volume == 0.44f);
    channels = 2;
    assert([input refreshLevels] && !input.hasMute && !input.canSetVolume);
    assert(![input setMuted:NO forDevice:device] && mute == 1);
    channels = 1;
    monoOnly = NO;
    assert([input refreshLevels] && input.muted);
}

static void TestRacesAndFaults(UVInputController *input) {
    int before = writes;
    NSDictionary *usb = input.devices[1];
    replaced = YES;
    assert(![input selectDevice:usb] && selected == BuiltIn);
    selected = USB;
    assert(![input setVolume:0.8f forDevice:input.currentDevice]);
    assert(![input setMuted:NO forDevice:usb]);
    replaced = NO;
    assert(![input setMuted:NO forDevice:input.currentDevice]);
    switchDuringRead = YES;
    assert(![input setVolume:1 forDevice:input.currentDevice]);
    assert([input.currentDevice[@"isBluetooth"] boolValue] && writes == before);
    failWrite = YES;
    assert(![input setMuted:NO forDevice:input.currentDevice] && input.muted);
    assert(![input setVolume:1 forDevice:input.currentDevice] && input.volume == 0.44f);
    assert(![input selectDevice:input.devices[0]] && selected == Headset);
    failWrite = NO;
    level = NAN;
    mute = 2;
    assert([input refreshLevels] && !input.hasVolume && !input.hasMute);
    level = 0.5f;
    mute = 1;
    shortRead = kAudioDevicePropertyMute;
    assert([input refreshLevels] && input.hasVolume && !input.hasMute);
    shortRead = kAudioDevicePropertyVolumeScalar;
    assert([input refreshLevels] && !input.hasVolume && input.muted);
    shortRead = 0;
    invalidConfig = YES;
    assert([input refresh] && !input.devices.count && !input.currentDevice);
    invalidConfig = NO;
    shortList = YES;
    assert(![input refresh] && !input.currentDevice);
    shortList = NO;
    assert([input refresh] && input.canSetMute);
    failList = YES;
    assert([input refresh] && !input.currentDevice && !input.canSetMute);
    failList = NO;
    assert([input refreshLevels] && input.currentDevice && input.muted);
    assert(writes == before + 3);
}

int main(void) {
    @autoreleasepool {
        UVInputController *input = [UVInputController new];
        TestDiscovery(input);
        TestControls(input);
        TestRacesAndFaults(input);
        puts("Input device tests passed (discovery, switching, independent gain and mute, stale devices, malformed HAL reads).");
    }
    return 0;
}
