// Exercise the real app handler against in-memory audio state. No event posting,
// audio device access, system permission changes, or saved-preference writes.
#define main UVApplicationMain
#import "../Sources/main.m"
#undef main
#import <IOKit/hidsystem/IOLLEvent.h>
#import <IOKit/hidsystem/ev_keymap.h>
#include <assert.h>

@interface UVMediaKeys (MediaIntegrationTests)
- (CGEventRef)filterCGEvent:(CGEventRef)event type:(CGEventType)type;
@end

@interface UVTestAudio : UVAudioController
@property(nonatomic) float level;
@property(nonatomic) BOOL silent;
@property(nonatomic) BOOL ownsOutput;
@property(nonatomic) BOOL native;
@property(nonatomic, copy) NSString *lastPreview;
@end
@implementation UVTestAudio
- (float)volume { return self.level; }
- (void)setVolume:(float)value { self.level = value; }
- (BOOL)muted { return self.silent; }
- (void)setMuted:(BOOL)value { self.silent = value; }
- (BOOL)ownsDefaultOutput { return self.ownsOutput; }
- (BOOL)usesSystemVolume { return self.native; }
- (BOOL)playFeedbackForApplication:(NSString *)identifier {
    if (self.muted || self.volume <= 0 || !self.ownsOutput) return NO;
    self.lastPreview = identifier;
    return YES;
}
@end

@interface UVTestDelegate : UVAppDelegate
@property(nonatomic) NSUInteger updates;
@end
@implementation UVTestDelegate
- (void)saveVolumeState {}
- (void)updateUI { self.updates++; }
- (void)writeDiagnostics {}
@end

static BOOL Filter(UVMediaKeys *keys, uint16_t key, uint16_t state) {
    NSEvent *event = [NSEvent otherEventWithType:NSEventTypeSystemDefined location:NSZeroPoint
        modifierFlags:0 timestamp:0 windowNumber:0 context:nil subtype:NX_SUBTYPE_AUX_CONTROL_BUTTONS
        data1:(key << 16) | (state << 8) data2:0];
    return [keys filterCGEvent:event.CGEvent type:(CGEventType)NX_SYSDEFINED] == NULL;
}

static void Drain(void) {
    __block BOOL done = NO;
    dispatch_async(dispatch_get_main_queue(), ^{ done = YES; });
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:2];
    while (!done && deadline.timeIntervalSinceNow > 0) CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.01, true);
    assert(done);
}

static void TestKeyToMaster(void) {
    UVTestDelegate *app = [UVTestDelegate new];
    UVTestAudio *audio = [UVTestAudio new];
    app.audio = audio;
    audio.ownsOutput = YES;
    audio.volume = 0.5;
    [app configureMediaKeys];
    app.mediaKeyRouteOwned = YES;
    app.mediaKeys.enabled = YES;
    assert(Filter(app.mediaKeys, NX_KEYTYPE_SOUND_DOWN, NX_KEYDOWN));
    assert(Filter(app.mediaKeys, NX_KEYTYPE_SOUND_DOWN, NX_KEYUP));
    assert(!app.mediaKeyActionCount && !app.mediaKeyConfirmed);
    Drain();
    assert(audio.volume == 0.4375f && app.mediaKeyActionCount == 1);
    assert(app.mediaKeyConfirmed && app.feedbackTimer.valid && !app.feedbackCount);
    [app.feedbackTimer fire];
    assert(app.feedbackCount == 1);
    assert(Filter(app.mediaKeys, NX_KEYTYPE_MUTE, NX_KEYDOWN));
    assert(Filter(app.mediaKeys, NX_KEYTYPE_MUTE, NX_KEYUP));
    Drain();
    assert(audio.muted && app.mediaKeyActionCount == 2 && app.feedbackCount == 1);
    assert(Filter(app.mediaKeys, NX_KEYTYPE_SOUND_UP, NX_KEYDOWN));
    [app stopKeyboardControl];
    Drain();
    assert(audio.muted && audio.volume == 0.4375f && app.mediaKeyActionCount == 2);
    assert(!app.mediaKeyConfirmed && !Filter(app.mediaKeys, NX_KEYTYPE_SOUND_UP, NX_KEYDOWN));
}

static void TestPreviewPolicy(void) {
    UVTestDelegate *app = [UVTestDelegate new];
    UVTestAudio *audio = [UVTestAudio new];
    app.audio = audio;
    audio.volume = 0.5;
    audio.ownsOutput = YES;
    [app mediaKeyPressed:UVMediaKeyUp fine:NO];
    [app mediaKeyReleased:UVMediaKeyUp];
    NSTimer *first = app.feedbackTimer;
    assert(first.valid && !app.feedbackCount);
    [app mediaKeyPressed:UVMediaKeyUp fine:NO];
    assert(!first.valid);
    [app mediaKeyReleased:UVMediaKeyUp];
    [app.feedbackTimer fire];
    assert(app.feedbackCount == 1 && !app.feedbackTimer);
    [app scheduleFeedbackForApplication:@"music"];
    [app toggleMute:nil];
    assert(!app.feedbackTimer && audio.muted);
    [app commitSliderGesture];
    assert(app.feedbackCount == 1);
    audio.muted = NO;
    audio.native = YES;
    [app mediaKeyPressed:UVMediaKeyDown fine:NO];
    [app mediaKeyReleased:UVMediaKeyDown];
    assert(!app.feedbackTimer); // system key is passed to macOS
    [app commitSliderGesture];
    assert(app.feedbackCount == 2 && !audio.lastPreview);
    [app scheduleFeedbackForApplication:@"browser"];
    [app scheduleFeedbackForApplication:@"music"];
    [app.feedbackTimer fire];
    assert(app.feedbackCount == 3 && [audio.lastPreview isEqual:@"music"]);
    [app scheduleFeedbackForApplication:@"music"];
    app.audio = [UVTestAudio new];
    [app.feedbackTimer fire];
    assert(app.feedbackCount == 3);
    app.audio = audio;
    [app scheduleFeedbackForApplication:@"music"];
    [app stopKeyboardControl];
    assert(!app.feedbackTimer);
    [NSUserDefaults.standardUserDefaults setVolatileDomain:@{UVFeedbackPreference:@NO} forName:NSArgumentDomain];
    [app commitSliderGesture];
    assert(app.feedbackCount == 3);
}

int main(void) {
    @autoreleasepool {
        [NSUserDefaults.standardUserDefaults setVolatileDomain:@{UVFeedbackPreference:@YES} forName:NSArgumentDomain];
        TestKeyToMaster();
        UVTestDelegate *app = [UVTestDelegate new];
        UVTestAudio *audio = [UVTestAudio new];
        app.audio = audio; audio.ownsOutput = YES; audio.volume = 0.5f;
        [app mediaKeyPressed:UVMediaKeyUp fine:NO];
        assert(audio.volume == 0.5625f && app.feedbackCount == 0);
        [app mediaKeyPressed:UVMediaKeyUp fine:NO];
        assert(audio.volume == 0.625f && app.feedbackCount == 0);
        [app mediaKeyReleased:UVMediaKeyUp];
        [app mediaKeyReleased:UVMediaKeyUp];
        [app.feedbackTimer fire];
        assert(app.feedbackCount == 1); // a held/repeated key previews once on release
        [app mediaKeyPressed:UVMediaKeyDown fine:YES];
        assert(audio.volume == 0.609375f);
        [app mediaKeyReleased:UVMediaKeyDown];
        [app.feedbackTimer fire];
        assert(app.feedbackCount == 2);
        audio.volume = 1; audio.muted = YES;
        [app mediaKeyPressed:UVMediaKeyUp fine:NO];
        assert(audio.volume == 1 && !audio.muted); // clamped up still unmutes
        [app mediaKeyReleased:UVMediaKeyUp];
        [app.feedbackTimer fire];
        assert(app.feedbackCount == 3);
        [app mediaKeyPressed:UVMediaKeyUp fine:NO];
        [app mediaKeyReleased:UVMediaKeyUp];
        [app.feedbackTimer fire];
        assert(audio.volume == 1 && app.feedbackCount == 3); // unchanged maximum
        audio.volume = 0.01f;
        [app mediaKeyPressed:UVMediaKeyDown fine:NO];
        [app mediaKeyReleased:UVMediaKeyDown];
        [app.feedbackTimer fire];
        assert(audio.volume == 0 && app.feedbackCount == 3);
        audio.volume = 0.5f;
        [app mediaKeyPressed:UVMediaKeyMute fine:NO];
        assert(audio.muted && audio.volume == 0.5f);
        [app mediaKeyReleased:UVMediaKeyMute];
        [app mediaKeyPressed:UVMediaKeyMute fine:NO];
        assert(!audio.muted && app.feedbackCount == 3);
        audio.ownsOutput = NO;
        [app mediaKeyPressed:UVMediaKeyDown fine:NO];
        [app mediaKeyPressed:UVMediaKeyMute fine:NO];
        assert(audio.volume == 0.5f && !audio.muted);
        TestPreviewPolicy();
        puts("Media key app state: passed (sync, repeat release, limits, mute, route ownership, preview debounce and cancellation).");
    }
    return 0;
}
