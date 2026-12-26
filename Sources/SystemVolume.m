#import "SystemVolume.h"
#import <AudioToolbox/AudioHardwareService.h>
#include <math.h>

static const AudioObjectPropertyAddress muteAddress = {
    kAudioDevicePropertyMute, kAudioDevicePropertyScopeOutput, kAudioObjectPropertyElementMain
};

static BOOL Writable(AudioDeviceID device, const AudioObjectPropertyAddress *address) {
    Boolean writable = false;
    return device != kAudioObjectUnknown &&
        AudioObjectIsPropertySettable(device, address, &writable) == noErr && writable;
}

static BOOL VolumeAddress(AudioDeviceID device, AudioObjectPropertyAddress *address) {
    // Virtual main follows the preferred channel layout and preserves balance.
    *address = (AudioObjectPropertyAddress){kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
                                            kAudioDevicePropertyScopeOutput, kAudioObjectPropertyElementMain};
    if (Writable(device, address)) return YES;
    address->mSelector = kAudioDevicePropertyVolumeScalar;
    return Writable(device, address);
}

static BOOL ValidVolume(float level) {
    return isfinite(level) && level >= 0 && level <= 1;
}

BOOL UVHasSystemVolumeControls(AudioDeviceID device) {
    AudioObjectPropertyAddress address;
    return VolumeAddress(device, &address) && Writable(device, &muteAddress);
}

BOOL UVReadSystemVolume(AudioDeviceID device, float *volume, BOOL *muted) {
    AudioObjectPropertyAddress address;
    if (!volume || !muted || !VolumeAddress(device, &address) || !Writable(device, &muteAddress)) return NO;
    Float32 level = 0;
    UInt32 mute = 0;
    UInt32 size = sizeof(level);
    if (AudioObjectGetPropertyData(device, &address, 0, NULL, &size, &level) != noErr ||
        size != sizeof(level) || !ValidVolume(level)) return NO;
    size = sizeof(mute);
    if (AudioObjectGetPropertyData(device, &muteAddress, 0, NULL, &size, &mute) != noErr ||
        size != sizeof(mute) || mute > 1) return NO;
    *volume = level;
    *muted = mute != 0;
    return YES;
}

BOOL UVWriteSystemVolume(AudioDeviceID device, float volume) {
    AudioObjectPropertyAddress address;
    return ValidVolume(volume) && VolumeAddress(device, &address) &&
        AudioObjectSetPropertyData(device, &address, 0, NULL, sizeof(volume), &volume) == noErr;
}

BOOL UVWriteSystemMute(AudioDeviceID device, BOOL muted) {
    UInt32 mute = muted ? 1 : 0;
    return Writable(device, &muteAddress) &&
        AudioObjectSetPropertyData(device, &muteAddress, 0, NULL, sizeof(mute), &mute) == noErr;
}
