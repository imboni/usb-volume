// This test executable supplies the HAL entry points itself. No hardware is used.
#import "../Sources/SystemVolume.h"
#import <AudioToolbox/AudioHardwareService.h>
#include <assert.h>
#include <math.h>

static const AudioDeviceID speaker = 42;
static Float32 virtualLevel = 0.25f, scalarLevel = 0.75f;
static UInt32 mute = 1;
static BOOL hasVirtual = YES, canSetVolume = YES, canSetMute = YES, failWrite;
static AudioObjectPropertySelector failRead, shortRead;
static unsigned writes;

static void *Value(AudioObjectID device, const AudioObjectPropertyAddress *address) {
    assert(device == speaker);
    assert(address->mScope == kAudioDevicePropertyScopeOutput);
    assert(address->mElement == kAudioObjectPropertyElementMain);
    switch (address->mSelector) {
        case kAudioHardwareServiceDeviceProperty_VirtualMainVolume: return hasVirtual ? &virtualLevel : NULL;
        case kAudioDevicePropertyVolumeScalar: return &scalarLevel;
        case kAudioDevicePropertyMute: return &mute;
        default: abort();
    }
}

OSStatus AudioObjectIsPropertySettable(AudioObjectID device, const AudioObjectPropertyAddress *address,
                                       Boolean *writable) {
    if (!Value(device, address)) return kAudioHardwareUnknownPropertyError;
    *writable = address->mSelector == kAudioDevicePropertyMute ? canSetMute : canSetVolume;
    return noErr;
}

OSStatus AudioObjectGetPropertyData(AudioObjectID device, const AudioObjectPropertyAddress *address,
                                    UInt32 qualifierSize, const void *qualifier, UInt32 *size, void *data) {
    assert(qualifierSize == 0 && !qualifier && *size == 4);
    if (address->mSelector == failRead) return kAudioHardwareBadDeviceError;
    if (address->mSelector == shortRead) --*size;
    memcpy(data, Value(device, address), *size);
    return noErr;
}

OSStatus AudioObjectSetPropertyData(AudioObjectID device, const AudioObjectPropertyAddress *address,
                                    UInt32 qualifierSize, const void *qualifier, UInt32 size, const void *data) {
    assert(qualifierSize == 0 && !qualifier && size == 4);
    writes++;
    if (failWrite) return kAudioHardwareBadDeviceError;
    memcpy(Value(device, address), data, size);
    return noErr;
}

static void ExpectReadFailure(void) {
    float level = 0.5f;
    BOOL muted = YES;
    assert(!UVReadSystemVolume(speaker, &level, &muted));
    assert(level == 0.5f && muted);
}

int main(void) {
    float level;
    BOOL muted;
    assert(!UVHasSystemVolumeControls(kAudioObjectUnknown));
    assert(UVHasSystemVolumeControls(speaker));
    assert(UVReadSystemVolume(speaker, &level, &muted) && level == 0.25f && muted);
    assert(writes == 0);
    assert(UVWriteSystemVolume(speaker, 0.125f) && virtualLevel == 0.125f && scalarLevel == 0.75f && mute == 1);
    assert(UVWriteSystemMute(speaker, NO) && virtualLevel == 0.125f && mute == 0);
    assert(UVReadSystemVolume(speaker, &level, &muted) && level == 0.125f && !muted);
    hasVirtual = NO;
    assert(UVHasSystemVolumeControls(speaker));
    assert(UVReadSystemVolume(speaker, &level, &muted) && level == 0.75f);
    assert(UVWriteSystemVolume(speaker, 0) && scalarLevel == 0 && mute == 0);
    assert(UVWriteSystemVolume(speaker, 1) && scalarLevel == 1);

    canSetVolume = NO;
    assert(!UVHasSystemVolumeControls(speaker));
    ExpectReadFailure();
    assert(!UVWriteSystemVolume(speaker, 0));
    canSetVolume = YES;
    canSetMute = NO;
    assert(!UVHasSystemVolumeControls(speaker));
    ExpectReadFailure();
    assert(!UVWriteSystemMute(speaker, YES));
    canSetMute = YES;
    assert(!UVReadSystemVolume(kAudioObjectUnknown, &level, &muted));
    assert(!UVWriteSystemMute(kAudioObjectUnknown, YES));
    assert(!UVWriteSystemVolume(kAudioObjectUnknown, 1));
    const float invalid[] = {NAN, INFINITY, -0.1f, 1.1f};
    for (size_t i = 0; i < sizeof(invalid) / sizeof(*invalid); ++i) {
        scalarLevel = invalid[i];
        ExpectReadFailure();
        assert(!UVWriteSystemVolume(speaker, scalarLevel));
    }
    scalarLevel = 1;
    mute = 2;
    ExpectReadFailure();
    mute = 0;
    shortRead = kAudioDevicePropertyVolumeScalar;
    ExpectReadFailure();
    shortRead = kAudioDevicePropertyMute;
    ExpectReadFailure();
    shortRead = 0;
    failRead = kAudioDevicePropertyMute;
    assert(UVHasSystemVolumeControls(speaker)); // A transient read error cannot switch to a software master.
    ExpectReadFailure();
    assert(writes == 4);
    failWrite = YES;
    assert(!UVWriteSystemVolume(speaker, 0) && !UVWriteSystemMute(speaker, YES));
    assert(scalarLevel == 1 && mute == 0);
    puts("Native volume and mute tests passed.");
    return 0;
}
