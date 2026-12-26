#import <CoreAudio/CoreAudio.h>
#import <Foundation/Foundation.h>

// Discovery probes controls without fetching levels or changing the output.
BOOL UVHasSystemVolumeControls(AudioDeviceID device);
// Read a complete, writable output pair. Failure leaves both values unchanged.
BOOL UVReadSystemVolume(AudioDeviceID device, float *volume, BOOL *muted);
// Volume and mute are independent. The caller selects and verifies the device.
BOOL UVWriteSystemVolume(AudioDeviceID device, float volume);
BOOL UVWriteSystemMute(AudioDeviceID device, BOOL muted);
