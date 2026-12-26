// Exercise device-arrival decisions with in-memory routes. These tests do not
// launch the application, access audio hardware, request permissions, or write
// preferences. The real delegate runs against fake audio, keys, and prompts.
#define main UVApplicationMain
#import "../Sources/main.m"
#undef main
#include <assert.h>

@interface UVDetectionTestAudio : UVAudioController
@property(nonatomic) NSArray<NSDictionary *> *snapshot;
@property(nonatomic) BOOL testRunning;
@property(nonatomic) BOOL testSystemVolume;
@property(nonatomic) BOOL testMasterOnly;
@property(nonatomic) BOOL failNextStart;
@property(nonatomic, weak) UVDetectionTestAudio *previous;
@property(nonatomic) NSUInteger followCount;
@property(nonatomic) NSUInteger startCount;
@property(nonatomic) NSUInteger stopCount;
@property(nonatomic) NSUInteger monitoringStarts;
@property(nonatomic) NSUInteger monitoringStops;
@property(nonatomic, copy) NSString *startedUID;
@end

@implementation UVDetectionTestAudio
- (NSArray<NSDictionary *> *)devices { return self.snapshot ?: @[]; }
- (BOOL)running { return self.testRunning; }
- (BOOL)usesSystemVolume { return self.testSystemVolume; }
- (BOOL)masterOnly { return self.testMasterOnly; }
- (BOOL)ownsDefaultOutput {
    if (self.testSystemVolume) {
        for (NSDictionary *device in self.snapshot)
            if ([device[@"uid"] isEqual:self.startedUID]) return [device[@"isDefault"] boolValue];
        return NO;
    }
    return self.testRunning;
}
- (BOOL)followSystemDevice:(NSDictionary *)device {
    assert(UVUsesSystemVolume(device) && [device[@"isDefault"] boolValue]);
    assert([self.snapshot containsObject:device]);
    self.followCount++;
    self.startedUID = device[@"uid"];
    self.testSystemVolume = YES;
    self.testMasterOnly = [device[@"masterOnly"] boolValue];
    self.testRunning = YES;
    return YES;
}
- (BOOL)refreshSystemVolume { return NO; }
- (UVAudioController *)replacementController {
    UVDetectionTestAudio *next = [UVDetectionTestAudio new];
    next.previous = self;
    next.snapshot = self.snapshot;
    next.startCount = self.startCount;
    next.failNextStart = self.failNextStart;
    self.failNextStart = NO;
    return next;
}
- (BOOL)startDeviceUID:(NSString *)uid error:(NSError **)error {
    (void)error;
    if (self.previous) assert(self.previous.running);
    self.startCount++;
    self.startedUID = uid;
    if (self.failNextStart) {
        self.failNextStart = NO;
        [self setValue:@"无法建立音频回放。" forKey:@"lastError"];
        return NO;
    }
    [self clearError];
    // An explicit selection changes the simulated default output. Following
    // the built-in speaker above must never have this side effect.
    NSMutableArray *devices = [NSMutableArray array];
    for (NSDictionary *device in self.snapshot) {
        NSMutableDictionary *next = [device mutableCopy];
        BOOL selected = [device[@"uid"] isEqual:uid];
        next[@"isDefault"] = @(selected);
        if (selected) self.testSystemVolume = UVUsesSystemVolume(device);
        [devices addObject:next];
    }
    self.snapshot = devices;
    self.testRunning = YES;
    return YES;
}
- (void)stop { self.stopCount++; self.testRunning = NO; self.testSystemVolume = NO; }
- (BOOL)startMonitoringDevices { self.monitoringStarts++; return YES; }
- (void)stopMonitoringDevices { self.monitoringStops++; }
@end

@interface UVDetectionTestKeys : UVMediaKeys
@property(nonatomic) BOOL testActive;
@property(nonatomic) BOOL permissionMissing;
@property(nonatomic) NSUInteger startCount;
@property(nonatomic) NSUInteger stopCount;
@end

@implementation UVDetectionTestKeys
- (BOOL)active { return self.testActive; }
- (BOOL)needsPermission { return self.permissionMissing; }
- (BOOL)start { self.startCount++; self.testActive = !self.permissionMissing; return self.testActive; }
- (void)stop { self.stopCount++; self.testActive = NO; }
- (void)requestPermission { assert(!"Device detection must not request permission."); }
@end

@interface UVDetectionTestDelegate : UVAppDelegate
@property(nonatomic) BOOL detectionEnabled;
@property(nonatomic) BOOL dragging;
@property(nonatomic) NSUInteger promptCount;
@property(nonatomic) NSUInteger preferenceSaves;
@property(nonatomic) NSUInteger pauseConfirmations;
@property(nonatomic, copy) NSString *promptedUID;
@end

@implementation UVDetectionTestDelegate
- (BOOL)automaticDetectionEnabled { return self.detectionEnabled; }
- (BOOL)trackingAnySlider { return self.dragging; }
- (void)saveSelectedDevice { self.preferenceSaves++; }
- (void)presentConnectionPromptForDevice:(NSDictionary *)device {
    self.promptCount++;
    self.promptedUID = device[@"uid"];
}
- (void)updateUI {}
- (void)closePanel {}
- (BOOL)confirmRestoringOutputForQuit:(BOOL)quit {
    assert(!quit);
    self.pauseConfirmations++;
    return YES;
}
@end

static NSDictionary *DeviceWithID(NSString *uid, BOOL usb, NSUInteger deviceID) {
    return @{@"id":@(deviceID), @"uid":uid, @"name":uid, @"isUSB":@(usb)};
}

static NSDictionary *Device(NSString *uid, BOOL usb) {
    return DeviceWithID(uid, usb, 1);
}

static NSDictionary *BuiltIn(BOOL isDefault) {
    return @{@"id":@90, @"uid":@"internal", @"name":@"Mac speakers",
             @"isUSB":@NO, @"isBuiltIn":@YES, @"isDefault":@(isDefault)};
}

static UVDetectionTestDelegate *App(NSArray<NSDictionary *> *devices) {
    UVDetectionTestDelegate *app = [UVDetectionTestDelegate new];
    UVDetectionTestAudio *audio = [UVDetectionTestAudio new];
    audio.snapshot = devices;
    app.audio = audio;
    app.mediaKeys = [UVDetectionTestKeys new];
    app.detectionEnabled = YES;
    app.observedUSBUIDs = [NSSet set];
    return app;
}

static UVDetectionTestAudio *Audio(UVDetectionTestDelegate *app) {
    return (UVDetectionTestAudio *)app.audio;
}

static UVDetectionTestKeys *Keys(UVDetectionTestDelegate *app) {
    return (UVDetectionTestKeys *)app.mediaKeys;
}

static void DrainMainQueue(void) {
    __block BOOL drained = NO;
    dispatch_async(dispatch_get_main_queue(), ^{ drained = YES; });
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:2];
    while (!drained && deadline.timeIntervalSinceNow > 0) {
        CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.01, true);
    }
    assert(drained && "Queued starts did not finish within the test deadline.");
}

static void TestArrivalAndDecline(void) {
    NSDictionary *builtIn = Device(@"built-in", NO);
    NSDictionary *display = Device(@"display", NO);
    NSDictionary *speaker = Device(@"usb-a", YES);
    UVDetectionTestDelegate *app = App(@[builtIn, display]);
    [app refreshDevices];
    assert(app.promptCount == 0 && app.pendingDeviceUID == nil);
    Audio(app).snapshot = @[builtIn, display, speaker];
    [app refreshDevices];
    assert(app.promptCount == 1 && [app.pendingDeviceUID isEqual:@"usb-a"]);
    assert(Audio(app).startCount == 0 && app.selectedUID == nil);
    [app declineDetectedDevice:nil];
    [app refreshDevices];
    [app refreshDevices];
    assert(app.promptCount == 1 && Audio(app).startCount == 0);
    Audio(app).snapshot = @[builtIn, display];
    [app refreshDevices];
    Audio(app).snapshot = @[builtIn, display, speaker];
    [app refreshDevices];
    assert(app.promptCount == 2 && [app.pendingDeviceUID isEqual:@"usb-a"]);
    assert(Audio(app).startCount == 0);
}

static void TestAcceptanceStartsOnce(void) {
    UVDetectionTestDelegate *app = App(@[Device(@"usb-a", YES)]);
    [app refreshDevices];
    assert(Audio(app).startCount == 0);
    [app enableDetectedDevice:nil];
    assert(app.performingStart && Audio(app).startCount == 0);
    assert(app.preferenceSaves == 1 && [app.selectedUID isEqual:@"usb-a"]);
    assert(app.pendingDeviceUID == nil);
    DrainMainQueue();
    assert(!app.performingStart && Audio(app).running);
    assert(Audio(app).startCount == 1 && [Audio(app).startedUID isEqual:@"usb-a"]);
    assert(Keys(app).startCount == 1);
    [app enableDetectedDevice:nil];
    [app refreshDevices];
    DrainMainQueue();
    assert(Audio(app).startCount == 1 && app.promptCount == 1);
}

static void TestPanelActivation(void) {
    UVDetectionTestDelegate *app = App(@[Device(@"internal", NO), Device(@"usb-a", YES)]);
    [app refreshDevices];
    [app declineDetectedDevice:nil];
    assert(app.pendingDeviceUID == nil && !app.selectedUID);
    assert([[app activationDevice][@"uid"] isEqual:@"usb-a"]);
    [app retry:nil];
    [app retry:nil];
    DrainMainQueue();
    assert(Audio(app).startCount == 1 && [Audio(app).startedUID isEqual:@"usb-a"]);
    assert(app.preferenceSaves == 1);

    // Turning off automatic prompts must leave manual enabling available,
    // even if the previously selected device is no longer connected.
    app = App(@[DeviceWithID(@"usb-b", YES, 40)]);
    app.detectionEnabled = NO;
    app.selectedUID = @"unplugged";
    [app refreshDevices];
    assert([[app activationDevice][@"uid"] isEqual:@"usb-b"]);
    Audio(app).snapshot = @[DeviceWithID(@"usb-b", YES, 41)];
    [app retry:nil];
    DrainMainQueue();
    assert(app.promptCount == 0 && app.preferenceSaves == 0 && Audio(app).startCount == 0);
    [app toggleAudio:nil];
    DrainMainQueue();
    assert([Audio(app).startedUID isEqual:@"usb-b"] && app.preferenceSaves == 1);

    app = App(@[Device(@"usb-a", YES), Device(@"usb-b", YES)]);
    app.detectionEnabled = NO;
    [app refreshDevices];
    assert(![app activationDevice]); // require a choice
    app.selectedUID = @"usb-b";
    assert([[app activationDevice][@"uid"] isEqual:@"usb-b"]);
}

static void TestKeyboardRetryAndRevocation(void) {
    UVDetectionTestDelegate *app = App(@[Device(@"usb-a", YES)]);
    [app refreshDevices];
    [app enableDetectedDevice:nil];
    DrainMainQueue();
    assert(Keys(app).active);
    app.mediaKeyConfirmed = YES;
    app.mediaChangedKeys = 1;
    [app enableMediaKeys:nil];
    assert(Keys(app).startCount == 2 && Keys(app).stopCount == 1 && Keys(app).active);
    assert(!app.mediaKeyConfirmed && !app.mediaChangedKeys);
    assert(Audio(app).startCount == 1 && Audio(app).stopCount == 0);
    Keys(app).permissionMissing = YES;
    for (int i = 0; i < 4; i++) [app poll:nil];
    assert(!Keys(app).active && !app.mediaKeys.enabled && Audio(app).running);
    Keys(app).permissionMissing = NO;
    for (int i = 0; i < 4; i++) [app poll:nil];
    assert(Keys(app).active && Audio(app).startCount == 1);
}

static void TestDisconnectedPromptCannotStart(void) {
    UVDetectionTestDelegate *app = App(@[Device(@"usb-a", YES)]);
    [app refreshDevices];
    Audio(app).snapshot = @[];
    // Simulate acceptance before a device notification has refreshed the UI.
    [app enableDetectedDevice:nil];
    DrainMainQueue();
    assert(app.pendingDeviceUID == nil && !app.performingStart);
    assert(Audio(app).startCount == 0 && app.preferenceSaves == 0);
    assert(Keys(app).startCount == 0);
}

static void TestDetectionPreference(void) {
    UVDetectionTestDelegate *app = App(@[Device(@"usb-a", YES)]);
    [app refreshDevices];
    app.detectionEnabled = NO;
    [app automaticDetectionChanged];
    assert(app.pendingDeviceUID == nil && !app.monitoringDevices);
    assert(Audio(app).monitoringStops == 1);
    [app enableDetectedDevice:nil];
    [app refreshDevices];
    DrainMainQueue();
    assert(app.promptCount == 1 && Audio(app).startCount == 0);
    app.detectionEnabled = YES;
    [app automaticDetectionChanged];
    assert(app.monitoringDevices && Audio(app).monitoringStarts == 1);
    assert(app.promptCount == 2 && [app.pendingDeviceUID isEqual:@"usb-a"]);
    assert(Audio(app).startCount == 0);
}

static void TestActiveRouteAndDisconnection(void) {
    NSDictionary *a = Device(@"usb-a", YES);
    NSDictionary *b = Device(@"usb-b", YES);
    UVDetectionTestDelegate *app = App(@[a]);
    app.selectedUID = @"usb-a";
    app.observedUSBUIDs = [NSSet setWithObject:@"usb-a"];
    Audio(app).testRunning = YES;
    Keys(app).testActive = YES;
    app.mediaKeys.enabled = YES;
    app.mediaKeyRouteOwned = YES;
    Audio(app).snapshot = @[a, b];
    [app refreshDevices];
    assert(app.promptCount == 0 && Audio(app).running && [app.selectedUID isEqual:@"usb-a"]);
    assert(Audio(app).stopCount == 0 && Audio(app).startCount == 0);
    // Disconnect safety also applies with connection prompting disabled.
    app.detectionEnabled = NO;
    Audio(app).snapshot = @[b];
    [app refreshDevices];
    assert(!Audio(app).running && Audio(app).stopCount == 1);
    assert(!Keys(app).active && Keys(app).stopCount == 1);
    assert(!app.mediaKeys.enabled && !app.mediaKeyRouteOwned);
    assert(app.promptCount == 0 && Audio(app).startCount == 0);
}

static void TestPauseDoesNotRestart(void) {
    UVDetectionTestDelegate *app = App(@[Device(@"usb-a", YES)]);
    app.selectedUID = @"usb-a";
    app.observedUSBUIDs = [NSSet setWithObject:@"usb-a"];
    Audio(app).testRunning = YES;
    [app refreshDevices];
    [app toggleAudio:nil];
    assert(app.pauseConfirmations == 1 && !Audio(app).running);
    assert(Audio(app).stopCount == 1);
    [app refreshDevices];
    [app refreshDevices];
    for (NSUInteger index = 0; index < 8; index++) [app poll:nil];
    DrainMainQueue();
    assert(app.promptCount == 0 && Audio(app).startCount == 0 && Keys(app).startCount == 0);
}

static void TestQueuedStartRechecksPresence(void) {
    UVDetectionTestDelegate *app = App(@[Device(@"usb-a", YES)]);
    app.detectionEnabled = NO;
    app.selectedUID = @"usb-a";
    [app refreshDevices];
    [app startAudioForDevice:[app selectedDevice]];
    assert(app.performingStart);
    Audio(app).snapshot = @[];
    // Do not refresh explicitly: the delayed start itself must notice removal.
    DrainMainQueue();
    assert(!app.performingStart && !Audio(app).running && Audio(app).startCount == 0);
    assert(Keys(app).startCount == 0);

    Audio(app).snapshot = @[Device(@"usb-a", YES)];
    [app refreshDevices];
    [app startAudioForDevice:[app selectedDevice]];
    Audio(app).snapshot = @[];
    [app refreshDevices];
    DrainMainQueue();
    assert(!app.performingStart && Audio(app).startCount == 0);
}

static void TestQueuedStartCannotReplaceNewSelection(void) {
    UVDetectionTestDelegate *app = App(@[Device(@"usb-a", YES), Device(@"usb-b", YES)]);
    app.detectionEnabled = NO;
    app.selectedUID = @"usb-a";
    [app refreshDevices];
    [app startAudioForDevice:[app selectedDevice]];
    NSMenuItem *choice = [[NSMenuItem alloc] initWithTitle:@"USB B" action:nil keyEquivalent:@""];
    choice.representedObject = @"usb-b";
    [app chooseDevice:choice];
    DrainMainQueue();
    assert(Audio(app).startCount == 1 && [Audio(app).startedUID isEqual:@"usb-b"]);
    assert([app.selectedUID isEqual:@"usb-b"] && !app.performingStart);
    assert(Keys(app).startCount == 1);
}

static void TestStaleDeviceMenuPreservesPlayback(void) {
    NSDictionary *a = DeviceWithID(@"usb-a", YES, 11);
    UVDetectionTestDelegate *app = App(@[a, DeviceWithID(@"usb-b", YES, 12)]);
    app.detectionEnabled = NO;
    app.selectedUID = @"usb-a";
    Audio(app).testRunning = YES;
    [app refreshDevices];
    NSMenuItem *choice = [[NSMenuItem alloc] initWithTitle:@"B" action:nil keyEquivalent:@""];
    choice.representedObject = @"usb-b";
    choice.tag = 12;
    Audio(app).snapshot = @[a];
    [app chooseDevice:choice];
    Audio(app).snapshot = @[a, DeviceWithID(@"usb-b", YES, 13)];
    [app chooseDevice:choice];
    DrainMainQueue();
    assert([app.selectedUID isEqual:@"usb-a"] && Audio(app).running);
    assert(!Audio(app).stopCount && !Audio(app).startCount && !app.preferenceSaves);
}

static void TestStandbyDoesNotStartKeyboardTap(void) {
    UVDetectionTestDelegate *app = App(@[]);
    for (NSUInteger index = 0; index < 12; index++) [app poll:nil];
    assert(app.promptCount == 0 && Audio(app).startCount == 0 && Keys(app).startCount == 0);
    app.detectionEnabled = NO;
    Audio(app).snapshot = @[Device(@"usb-a", YES)];
    for (NSUInteger index = 0; index < 12; index++) [app poll:nil];
    assert(app.promptCount == 0 && Audio(app).startCount == 0 && Keys(app).startCount == 0);
}

static void TestReplacedActiveDeviceStopsAndOffersAgain(void) {
    UVDetectionTestDelegate *app = App(@[DeviceWithID(@"usb-a", YES, 10)]);
    [app refreshDevices];
    [app enableDetectedDevice:nil];
    DrainMainQueue();
    assert(Audio(app).running && Audio(app).startCount == 1);
    // A quick unplug/replug can preserve the UID without exposing an empty
    // snapshot. The changed HAL object must invalidate the old audio route.
    Audio(app).snapshot = @[DeviceWithID(@"usb-a", YES, 11)];
    [app refreshDevices];
    assert(!Audio(app).running && Audio(app).stopCount == 1);
    assert(!Keys(app).active && Keys(app).stopCount == 1);
    assert(app.promptCount == 2 && [app.pendingDeviceUID isEqual:@"usb-a"]);
    assert([app.pendingDeviceID isEqual:@11]);
    DrainMainQueue();
    assert(Audio(app).startCount == 1); // replacement still requires consent
}

static void TestReplacedPromptNeedsFreshConfirmation(void) {
    UVDetectionTestDelegate *app = App(@[DeviceWithID(@"usb-a", YES, 10)]);
    [app refreshDevices];
    NSUInteger oldGeneration = app.connectionPromptGeneration;
    Audio(app).snapshot = @[DeviceWithID(@"usb-a", YES, 11)];
    // An old confirmation arrives before the replacement notification. The
    // handler's refresh must offer the new instance, without accepting it.
    [app enableDetectedDevice:nil];
    DrainMainQueue();
    assert(app.connectionPromptGeneration != oldGeneration);
    assert(app.promptCount == 2 && [app.pendingDeviceID isEqual:@11]);
    assert(Audio(app).startCount == 0 && app.preferenceSaves == 0);
    assert(!app.performingStart && Keys(app).startCount == 0);
    // A sender from an obsolete window is not allowed to accept or decline
    // the current offer. No AppKit window is created for this check.
    NSObject *obsoleteButton = [NSObject new];
    [app enableDetectedDevice:obsoleteButton];
    [app declineDetectedDevice:obsoleteButton];
    assert(app.promptCount == 2 && [app.pendingDeviceID isEqual:@11]);
    assert(Audio(app).startCount == 0 && app.preferenceSaves == 0);
    [app enableDetectedDevice:nil];
    DrainMainQueue();
    assert(Audio(app).startCount == 1 && Audio(app).running);
    assert(app.preferenceSaves == 1 && app.pendingDeviceUID == nil);
}

static void TestQueuedStartRejectsReplacedInstance(void) {
    UVDetectionTestDelegate *app = App(@[DeviceWithID(@"usb-a", YES, 10)]);
    [app refreshDevices];
    [app enableDetectedDevice:nil];
    assert(app.performingStart && Audio(app).startCount == 0);
    Audio(app).snapshot = @[DeviceWithID(@"usb-a", YES, 11)];
    DrainMainQueue();
    assert(!app.performingStart && !Audio(app).running);
    assert(Audio(app).startCount == 0 && Keys(app).startCount == 0);
    assert(app.promptCount == 2 && [app.pendingDeviceID isEqual:@11]);
    [app enableDetectedDevice:nil];
    DrainMainQueue();
    assert(Audio(app).startCount == 1 && Audio(app).running);
}

static void TestNewArrivalWaitsBehindExistingPrompt(void) {
    NSDictionary *a = DeviceWithID(@"usb-a", YES, 10);
    NSDictionary *b = DeviceWithID(@"usb-b", YES, 20);
    UVDetectionTestDelegate *app = App(@[a]);
    [app refreshDevices];
    assert(app.promptCount == 1 && [app.pendingDeviceUID isEqual:@"usb-a"]);
    Audio(app).snapshot = @[a, b];
    [app refreshDevices];
    assert(app.promptCount == 1 && [app.pendingDeviceUID isEqual:@"usb-a"]);
    assert([app.unofferedDeviceUIDs containsObject:@"usb-b"]);
    [app declineDetectedDevice:nil];
    assert(app.promptCount == 2 && [app.pendingDeviceUID isEqual:@"usb-b"]);
    [app declineDetectedDevice:nil];
    [app refreshDevices];
    [app refreshDevices];
    assert(app.promptCount == 2 && app.pendingDeviceUID == nil);
    assert(app.unofferedDeviceUIDs.count == 0 && Audio(app).startCount == 0);
}

static void TestRememberedDeviceHasFirstOffer(void) {
    UVDetectionTestDelegate *app = App(@[
        DeviceWithID(@"usb-b", YES, 20),
        DeviceWithID(@"usb-z-remembered", YES, 30),
        DeviceWithID(@"usb-a", YES, 10)
    ]);
    app.selectedUID = @"usb-z-remembered";
    [app refreshDevices];
    assert(app.promptCount == 1 && [app.pendingDeviceUID isEqual:@"usb-z-remembered"]);
    assert(Audio(app).startCount == 0);
    [app declineDetectedDevice:nil];
    assert(app.promptCount == 2 && [app.pendingDeviceUID isEqual:@"usb-a"]);
    [app declineDetectedDevice:nil];
    assert(app.promptCount == 3 && [app.pendingDeviceUID isEqual:@"usb-b"]);
    [app declineDetectedDevice:nil];
    [app refreshDevices];
    assert(app.promptCount == 3 && app.pendingDeviceUID == nil);
    assert(Audio(app).startCount == 0 && app.preferenceSaves == 0);
}

static void TestBuiltInFollowsDefaultWithoutKeyboardTap(void) {
    UVDetectionTestDelegate *app = App(@[BuiltIn(NO), Device(@"display", NO)]);
    app.detectionEnabled = NO;
    app.selectedUID = @"remembered-usb";
    [app refreshDevices];
    DrainMainQueue();
    assert(!Audio(app).running && !Audio(app).followCount && !Audio(app).startCount);

    // Disabling USB prompts must not disable the Mac's own volume control.
    Audio(app).snapshot = @[BuiltIn(YES)];
    [app refreshDevices];
    DrainMainQueue();
    assert(Audio(app).running && Audio(app).usesSystemVolume);
    assert(Audio(app).followCount == 1 && [Audio(app).startedUID isEqual:@"internal"]);
    Keys(app).permissionMissing = YES;
    [app enableMediaKeys:nil]; // requestPermission would fail this test
    for (int i = 0; i < 8; i++) [app poll:nil];
    DrainMainQueue();
    assert(!Keys(app).startCount && !app.mediaKeyRouteOwned);
    assert(!app.promptCount && !app.preferenceSaves && !Audio(app).startCount);
    assert(Audio(app).followCount == 1 && Audio(app).running);
    Audio(app).snapshot = @[BuiltIn(NO), Device(@"display", NO)];
    [app refreshDevices];
    assert(!Audio(app).running && !Keys(app).active);
    Audio(app).snapshot = @[BuiltIn(YES)];
    [app refreshDevices];
    assert(Audio(app).running && Audio(app).followCount == 2);
}

static NSDictionary *Bluetooth(NSUInteger deviceID, BOOL ready, BOOL masterOnly) {
    return @{@"uid":@"airpods", @"id":@(deviceID), @"name":@"AirPods 4", @"isDefault":@YES,
             @"isBluetooth":@YES, @"supportsSystemVolume":@(ready), @"masterOnly":@(masterOnly)};
}

static void TestBluetoothHandoff(void) {
    UVDetectionTestDelegate *app = App(@[BuiltIn(YES)]);
    [app refreshDevices];
    assert([app.selectedUID isEqual:@"internal"]);
    [app scheduleFeedbackForApplication:@"music"];
    [app refreshDevices];
    assert(app.feedbackTimer.valid); // polling a healthy device keeps its preview
    NSTimer *preview = app.feedbackTimer;
    [Audio(app) stop]; // the health timer noticed the change before the delegate
    Audio(app).snapshot = @[BuiltIn(NO), Bluetooth(51, YES, NO)];
    [app refreshDevices];
    assert(Audio(app).usesSystemVolume && [app.selectedUID isEqual:@"airpods"]);
    assert(!preview.valid && !app.feedbackTimer);
    assert(!app.promptCount && !Keys(app).startCount && !app.preferenceSaves);
    // A reconnect can change the HAL object even if its UID is unchanged.
    Audio(app).snapshot = @[BuiltIn(NO), Bluetooth(52, YES, NO)];
    [app refreshDevices];
    assert(Audio(app).followCount == 3);
    Audio(app).snapshot = @[BuiltIn(NO), Bluetooth(52, YES, YES)];
    [app refreshDevices];
    [app refreshDevices];
    assert(Audio(app).masterOnly && Audio(app).followCount == 4);
    Audio(app).snapshot = @[BuiltIn(NO), Bluetooth(52, YES, NO)];
    [app refreshDevices];
    assert(!Audio(app).masterOnly && Audio(app).followCount == 5);
    Audio(app).snapshot = @[BuiltIn(YES)];
    [app refreshDevices];
    assert([app.selectedUID isEqual:@"internal"] && !Keys(app).startCount);

    // Some devices announce the new default before publishing the volume controls.
    app = App(@[Bluetooth(54, NO, NO)]);
    app.monitoringDevices = YES;
    [app refreshDevices];
    assert(!Audio(app).running && !Audio(app).startCount && !app.promptCount);
    Audio(app).snapshot = @[Bluetooth(54, YES, NO)];
    for (int i = 0; i < 4; ++i) [app poll:nil];
    assert(Audio(app).usesSystemVolume && !Keys(app).startCount);
    Audio(app).snapshot = @[Bluetooth(54, YES, NO), DeviceWithID(@"usb", YES, 55)];
    [app refreshDevices];
    assert(app.promptCount == 1 && [app.pendingDeviceUID isEqual:@"usb"]);
    [app declineDetectedDevice:nil];
    assert([app.selectedUID isEqual:@"airpods"] && Audio(app).usesSystemVolume);
    [app toggleAudio:nil];
    [app refreshDevices];
    assert(!Audio(app).running && !app.preferenceSaves);
}

static void TestUSBOfferWhileUsingBuiltIn(void) {
    NSDictionary *local = BuiltIn(YES);
    NSDictionary *usb = DeviceWithID(@"usb", YES, 10);
    UVDetectionTestDelegate *app = App(@[local]);
    [app refreshDevices];
    DrainMainQueue();
    assert(Audio(app).usesSystemVolume);
    Audio(app).snapshot = @[local, usb];
    [app refreshDevices];
    assert(app.promptCount == 1 && [app.pendingDeviceUID isEqual:@"usb"]);
    [app declineDetectedDevice:nil];
    [app refreshDevices];
    DrainMainQueue();
    assert(Audio(app).usesSystemVolume && !app.pendingDeviceUID);
    assert(!Audio(app).startCount && !app.preferenceSaves && !Keys(app).startCount);

    Audio(app).snapshot = @[local];
    [app refreshDevices];
    Audio(app).snapshot = @[local, usb];
    [app refreshDevices];
    assert(app.promptCount == 2 && [app.pendingDeviceUID isEqual:@"usb"]);
    [app enableDetectedDevice:nil];
    DrainMainQueue();
    assert(Audio(app).running && !Audio(app).usesSystemVolume && Keys(app).active);
    assert(Audio(app).startCount == 1 && [Audio(app).startedUID isEqual:@"usb"]);
    assert(!app.pendingDeviceUID && app.preferenceSaves == 1);

    // Release the old route immediately, but never redirect an unfinished
    // gesture to the newly active Mac speakers.
    app.dragging = YES;
    Audio(app).snapshot = @[local];
    [app refreshDevices];
    assert(!Audio(app).running && !Keys(app).active);
    app.dragging = NO;
    [app sliderGestureEnded];
    DrainMainQueue();
    assert(Audio(app).running && Audio(app).usesSystemVolume && !Keys(app).active);
    assert(Audio(app).startCount == 1 && app.preferenceSaves == 1);
    assert([Audio(app).startedUID isEqual:@"internal"] && app.promptCount == 2);
    Audio(app).snapshot = @[local, usb];
    [app refreshDevices];
    [app declineDetectedDevice:nil];
    assert([[app activationDevice][@"uid"] isEqual:@"usb"]);
    UVDetectionTestAudio *previous = Audio(app);
    Audio(app).failNextStart = YES;
    [app retry:nil];
    DrainMainQueue();
    [app refreshDevices];
    assert(Audio(app) == previous && previous.running && previous.usesSystemVolume);
    assert([app.failedOutputUID isEqual:@"usb"] && app.outputError.length);
    assert([[app activationDevice][@"uid"] isEqual:@"usb"]);
    [app retry:nil];
    DrainMainQueue();
    assert(Audio(app).running && !Audio(app).usesSystemVolume && Keys(app).active);
    assert([Audio(app).startedUID isEqual:@"usb"] && Audio(app).startCount == 2);
    assert(!previous.running && !app.outputError.length);
}

static void TestManualBuiltInSelectionAndPause(void) {
    UVDetectionTestDelegate *app = App(@[BuiltIn(NO), DeviceWithID(@"usb", YES, 10)]);
    [app refreshDevices];
    [app enableDetectedDevice:nil];
    DrainMainQueue();
    assert(Keys(app).active && Audio(app).startCount == 1);
    NSMenuItem *choice = [[NSMenuItem alloc] initWithTitle:@"Mac speakers" action:nil keyEquivalent:@""];
    choice.representedObject = @"internal";
    choice.tag = 90;
    [app chooseDevice:choice];
    DrainMainQueue();
    assert(Audio(app).usesSystemVolume && [Audio(app).startedUID isEqual:@"internal"]);
    assert(Audio(app).startCount == 2 && !Keys(app).active && Keys(app).startCount == 1);
    [app toggleAudio:nil];
    [app refreshDevices];
    for (int i = 0; i < 8; i++) [app poll:nil];
    DrainMainQueue();
    assert(!Audio(app).running && !Audio(app).followCount);
    assert(Audio(app).startCount == 2 && Keys(app).startCount == 1);
}

static void TestCapableUSBAndFixedDisplay(void) {
    NSMutableDictionary *usb = [DeviceWithID(@"DAC", YES, 18) mutableCopy];
    usb[@"supportsSystemVolume"] = @YES;
    usb[@"isDefault"] = @YES;
    usb[@"sampleRate"] = @48000;
    UVDetectionTestDelegate *app = App(@[[usb copy]]);
    [app refreshDevices];
    assert(Audio(app).usesSystemVolume && !app.promptCount && ![app activationDevice]);
    assert(!app.mediaKeyRouteOwned && !Keys(app).startCount);
    usb[@"sampleRate"] = @44100;
    Audio(app).snapshot = @[[usb copy]];
    [app refreshDevices];
    [app refreshDevices];
    assert(Audio(app).followCount == 2 && !app.promptCount);
    NSDictionary *display = @{@"uid":@"hdmi", @"id":@29, @"name":@"Monitor", @"isDisplay":@YES,
                              @"supportsSystemVolume":@NO, @"isDefault":@YES};
    app = App(@[display]);
    [app refreshDevices];
    assert([app activationDevice] == display && !app.promptCount && !Audio(app).running);
    [app retry:nil];
    DrainMainQueue();
    assert(Audio(app).running && !Audio(app).usesSystemVolume && [app.selectedUID isEqual:@"hdmi"]);
}

int main(void) {
    @autoreleasepool {
        TestArrivalAndDecline();
        TestAcceptanceStartsOnce();
        TestPanelActivation();
        TestKeyboardRetryAndRevocation();
        TestDisconnectedPromptCannotStart();
        TestDetectionPreference();
        TestActiveRouteAndDisconnection();
        TestPauseDoesNotRestart();
        TestQueuedStartRechecksPresence();
        TestQueuedStartCannotReplaceNewSelection();
        TestStaleDeviceMenuPreservesPlayback();
        TestStandbyDoesNotStartKeyboardTap();
        TestReplacedActiveDeviceStopsAndOffersAgain();
        TestReplacedPromptNeedsFreshConfirmation();
        TestQueuedStartRejectsReplacedInstance();
        TestNewArrivalWaitsBehindExistingPrompt();
        TestRememberedDeviceHasFirstOffer();
        TestBuiltInFollowsDefaultWithoutKeyboardTap();
        TestBluetoothHandoff();
        TestCapableUSBAndFixedDisplay();
        TestUSBOfferWhileUsingBuiltIn();
        TestManualBuiltInSelectionAndPause();
        puts("Device detection state: passed (USB arrivals, consent, reconnect, preferences, route safety, queued starts, standby, instance replacement, prompt queue, built-in and Bluetooth volume, headset profiles and keyboard handoff).");
    }
    return 0;
}
