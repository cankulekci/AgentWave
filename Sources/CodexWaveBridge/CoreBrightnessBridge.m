#import "CoreBrightnessBridge.h"
#include <dlfcn.h>
#include <math.h>
#include <TargetConditionals.h>

/// Declare the private CoreBrightness methods so ARC applies copy/retain rules.
/// Untyped objc_msgSend breaks the float ABI and copyKeyboardBacklightIDs ownership.
@interface KeyboardBrightnessClient : NSObject
- (NSArray<NSNumber *> *)copyKeyboardBacklightIDs;
- (float)brightnessForKeyboard:(unsigned long long)keyboardID;
- (float)backlightLevelForKeyboard:(unsigned long long)keyboardID;
- (BOOL)setBrightness:(float)brightness forKeyboard:(unsigned long long)keyboardID;
- (BOOL)setBrightness:(float)brightness fadeSpeed:(int)fadeSpeed commit:(BOOL)commit forKeyboard:(unsigned long long)keyboardID;
- (BOOL)isAutoBrightnessEnabledForKeyboard:(unsigned long long)keyboardID;
- (BOOL)enableAutoBrightness:(BOOL)enable forKeyboard:(unsigned long long)keyboardID;
- (BOOL)isBacklightSuppressedOnKeyboard:(unsigned long long)keyboardID;
- (BOOL)isBacklightSaturatedOnKeyboard:(unsigned long long)keyboardID;
- (BOOL)isBacklightDimmedOnKeyboard:(unsigned long long)keyboardID;
- (BOOL)isKeyboardBuiltIn:(unsigned long long)keyboardID;
- (BOOL)suspendIdleDimming:(BOOL)suspend forKeyboard:(unsigned long long)keyboardID;
- (BOOL)setIdleDimTime:(double)time forKeyboard:(unsigned long long)keyboardID;
- (double)idleDimTimeForKeyboard:(unsigned long long)keyboardID;
@end

@interface CoreBrightnessBridge ()
@property (nonatomic, strong) KeyboardBrightnessClient *keyboardClient;
@property (nonatomic, copy) NSArray<NSNumber *> *keyboardIDs;
@property (nonatomic, assign) void *frameworkHandle;
@property (nonatomic, assign) BOOL savedAutoBrightness;
@property (nonatomic, assign) double savedIdleDimTime;
@property (nonatomic, assign) BOOL manualControlActive;
@property (nonatomic, assign) BOOL changedAutoBrightness;
@property (nonatomic, assign) BOOL changedIdleDimTime;
@property (nonatomic, assign) BOOL suspendedIdleDimming;
@end

@implementation CoreBrightnessBridge

- (NSArray<NSNumber *> *)keyboardIDsFromClient:(KeyboardBrightnessClient *)client {
    if (!client) {
        return nil;
    }

    if (![client respondsToSelector:@selector(copyKeyboardBacklightIDs)]) {
        return nil;
    }
    NSArray *raw = [client copyKeyboardBacklightIDs];
    if (![raw isKindOfClass:[NSArray class]] || raw.count == 0) {
        NSLog(@"CodexWave: copyKeyboardBacklightIDs returned %@", raw);
        return nil;
    }

    NSMutableArray<NSNumber *> *ids = [NSMutableArray arrayWithCapacity:raw.count];
    for (id obj in raw) {
        if ([obj isKindOfClass:[NSNumber class]]) {
            [ids addObject:obj];
        }
    }
    return ids.count > 0 ? ids : nil;
}

- (BOOL)open {
    if ([self usingKeyboardClient]) {
        return YES;
    }

    const char *path = "/System/Library/PrivateFrameworks/CoreBrightness.framework/CoreBrightness";
    self.frameworkHandle = dlopen(path, RTLD_LAZY);
    if (!self.frameworkHandle) {
        NSLog(@"CodexWave: Failed to dlopen CoreBrightness: %s", dlerror());
        return NO;
    }

    Class kbcClass = NSClassFromString(@"KeyboardBrightnessClient");
    if (kbcClass) {
        KeyboardBrightnessClient *client = [[kbcClass alloc] init];
        BOOL canRead = [client respondsToSelector:@selector(brightnessForKeyboard:)]
            || [client respondsToSelector:@selector(backlightLevelForKeyboard:)];
        BOOL canWrite = [client respondsToSelector:@selector(setBrightness:fadeSpeed:commit:forKeyboard:)]
            || [client respondsToSelector:@selector(setBrightness:forKeyboard:)];
        if (!canRead || !canWrite) {
            NSLog(@"CodexWave: KeyboardBrightnessClient selectors changed; using safe fallback");
            return NO;
        }
        NSArray<NSNumber *> *ids = [self keyboardIDsFromClient:client];
        if (client && ids.count > 0) {
            self.keyboardClient = client;
            self.keyboardIDs = ids;
            unsigned long long kb = [self firstKeyboardID];
            float brightness = [self keyboardClientBrightness];
            BOOL autoOn = [client respondsToSelector:@selector(isAutoBrightnessEnabledForKeyboard:)]
                ? [client isAutoBrightnessEnabledForKeyboard:kb] : NO;
            BOOL suppressed = [client respondsToSelector:@selector(isBacklightSuppressedOnKeyboard:)]
                ? [client isBacklightSuppressedOnKeyboard:kb] : NO;
            BOOL saturated = [client respondsToSelector:@selector(isBacklightSaturatedOnKeyboard:)]
                ? [client isBacklightSaturatedOnKeyboard:kb] : NO;
            BOOL dimmed = [client respondsToSelector:@selector(isBacklightDimmedOnKeyboard:)]
                ? [client isBacklightDimmedOnKeyboard:kb] : NO;
            BOOL builtIn = [client respondsToSelector:@selector(isKeyboardBuiltIn:)]
                ? [client isKeyboardBuiltIn:kb] : YES;
            NSLog(@"CodexWave: KeyboardBrightnessClient id=%llu builtIn=%d brightness=%.3f auto=%d suppressed=%d saturated=%d dimmed=%d ids=%@",
                  kb, builtIn, brightness, autoOn, suppressed, saturated, dimmed, ids);
            return YES;
        }
        NSLog(@"CodexWave: KeyboardBrightnessClient unavailable (no IDs)");
    } else {
        NSLog(@"CodexWave: KeyboardBrightnessClient class missing");
    }

    NSLog(@"CodexWave: No compatible KeyboardBrightnessClient; trying platform fallback");
    return NO;
}

- (void)close {
    if (self.manualControlActive) {
        [self endManualControl];
    }
    self.keyboardClient = nil;
    self.keyboardIDs = nil;
    if (self.frameworkHandle) {
        dlclose(self.frameworkHandle);
        self.frameworkHandle = NULL;
    }
}

- (void)dealloc {
    [self close];
}

- (BOOL)isOpen {
    return self.keyboardClient != nil;
}

- (BOOL)usingKeyboardClient {
    return self.keyboardClient != nil && self.keyboardIDs.count > 0;
}

- (unsigned long long)firstKeyboardID {
    NSNumber *num = self.keyboardIDs.firstObject;
    return num ? num.unsignedLongLongValue : 0;
}

- (float)keyboardClientBrightness {
    if (!self.keyboardClient) {
        return 0.0f;
    }
    unsigned long long keyboardID = [self firstKeyboardID];
    float value = 0.0f;
    if ([self.keyboardClient respondsToSelector:@selector(brightnessForKeyboard:)]) {
        value = [self.keyboardClient brightnessForKeyboard:keyboardID];
    } else if ([self.keyboardClient respondsToSelector:@selector(backlightLevelForKeyboard:)]) {
        value = [self.keyboardClient backlightLevelForKeyboard:keyboardID];
    }
    return (!isfinite(value) || value < 0.0f) ? 0.0f : fminf(value, 1.0f);
}

- (BOOL)keyboardClientSetBrightness:(float)value {
    BOOL anySuccess = NO;
    for (NSNumber *idNum in self.keyboardIDs) {
        unsigned long long kbId = idNum.unsignedLongLongValue;
        BOOL ok = NO;
        if ([self.keyboardClient respondsToSelector:@selector(setBrightness:fadeSpeed:commit:forKeyboard:)]) {
            ok = [self.keyboardClient setBrightness:value fadeSpeed:0 commit:YES forKeyboard:kbId];
        }
        if (!ok && [self.keyboardClient respondsToSelector:@selector(setBrightness:forKeyboard:)]) {
            ok = [self.keyboardClient setBrightness:value forKeyboard:kbId];
        }
        anySuccess = anySuccess || ok;
    }
    if (!anySuccess) {
        NSLog(@"CodexWave: setBrightness failed for IDs %@ (value %.3f)", self.keyboardIDs, value);
    }
    return anySuccess;
}

- (BOOL)isBacklightSuppressed {
    if (![self usingKeyboardClient]) {
        return NO;
    }
    if (![self.keyboardClient respondsToSelector:@selector(isBacklightSuppressedOnKeyboard:)]) {
        return NO;
    }
    return [self.keyboardClient isBacklightSuppressedOnKeyboard:[self firstKeyboardID]];
}

- (void)unsuppressBacklight {
    // KeyboardBrightnessClient has no public unsuppress setter on current macOS;
    // disabling auto-brightness + a committed set is the working path.
    if (![self usingKeyboardClient]) {
        return;
    }
    if ([self isBacklightSuppressed]) {
        NSLog(@"CodexWave: Backlight suppressed — disabling auto-brightness and committing brightness");
    }
}

- (void)beginManualControl {
    if (![self usingKeyboardClient] || self.manualControlActive) {
        return;
    }
    unsigned long long kb = [self firstKeyboardID];
    self.manualControlActive = YES;
    self.changedAutoBrightness = NO;
    self.changedIdleDimTime = NO;
    self.suspendedIdleDimming = NO;

    if ([self.keyboardClient respondsToSelector:@selector(isAutoBrightnessEnabledForKeyboard:)]
        && [self.keyboardClient respondsToSelector:@selector(enableAutoBrightness:forKeyboard:)]) {
        self.savedAutoBrightness = [self.keyboardClient isAutoBrightnessEnabledForKeyboard:kb];
        self.changedAutoBrightness = [self.keyboardClient enableAutoBrightness:NO forKeyboard:kb];
    }
    if ([self.keyboardClient respondsToSelector:@selector(idleDimTimeForKeyboard:)]
        && [self.keyboardClient respondsToSelector:@selector(setIdleDimTime:forKeyboard:)]) {
        self.savedIdleDimTime = [self.keyboardClient idleDimTimeForKeyboard:kb];
        self.changedIdleDimTime = [self.keyboardClient setIdleDimTime:3600.0 forKeyboard:kb];
    }
    if ([self.keyboardClient respondsToSelector:@selector(suspendIdleDimming:forKeyboard:)]) {
        self.suspendedIdleDimming = [self.keyboardClient suspendIdleDimming:YES forKeyboard:kb];
    }
    [self unsuppressBacklight];
}

- (void)endManualControl {
    if (![self usingKeyboardClient] || !self.manualControlActive) {
        return;
    }
    unsigned long long kb = [self firstKeyboardID];
    self.manualControlActive = NO;
    if (self.changedIdleDimTime
        && [self.keyboardClient respondsToSelector:@selector(setIdleDimTime:forKeyboard:)]) {
        [self.keyboardClient setIdleDimTime:self.savedIdleDimTime forKeyboard:kb];
    }
    if (self.suspendedIdleDimming
        && [self.keyboardClient respondsToSelector:@selector(suspendIdleDimming:forKeyboard:)]) {
        [self.keyboardClient suspendIdleDimming:NO forKeyboard:kb];
    }
    if (self.changedAutoBrightness
        && [self.keyboardClient respondsToSelector:@selector(enableAutoBrightness:forKeyboard:)]) {
        [self.keyboardClient enableAutoBrightness:self.savedAutoBrightness forKeyboard:kb];
    }
    self.changedAutoBrightness = NO;
    self.changedIdleDimTime = NO;
    self.suspendedIdleDimming = NO;
}

- (BOOL)autoBrightnessEnabled {
    if (![self usingKeyboardClient]
        || ![self.keyboardClient respondsToSelector:@selector(isAutoBrightnessEnabledForKeyboard:)]) {
        return NO;
    }
    return [self.keyboardClient isAutoBrightnessEnabledForKeyboard:[self firstKeyboardID]];
}

- (double)idleDimTime {
    if (![self usingKeyboardClient]
        || ![self.keyboardClient respondsToSelector:@selector(idleDimTimeForKeyboard:)]) {
        return -1;
    }
    return [self.keyboardClient idleDimTimeForKeyboard:[self firstKeyboardID]];
}

- (void)restoreAutoBrightness:(BOOL)enabled idleDimTime:(double)idleDimTime brightness:(float)brightness {
    if (![self usingKeyboardClient]) {
        return;
    }
    unsigned long long kb = [self firstKeyboardID];
    if (idleDimTime >= 0 && [self.keyboardClient respondsToSelector:@selector(setIdleDimTime:forKeyboard:)]) {
        [self.keyboardClient setIdleDimTime:idleDimTime forKeyboard:kb];
    }
    if ([self.keyboardClient respondsToSelector:@selector(suspendIdleDimming:forKeyboard:)]) {
        [self.keyboardClient suspendIdleDimming:NO forKeyboard:kb];
    }
    if (!enabled) {
        [self keyboardClientSetBrightness:fmaxf(0.0f, fminf(1.0f, brightness))];
    }
    if ([self.keyboardClient respondsToSelector:@selector(enableAutoBrightness:forKeyboard:)]) {
        [self.keyboardClient enableAutoBrightness:enabled forKeyboard:kb];
    }
}

- (float)getBrightness {
    if ([self usingKeyboardClient]) {
        return [self keyboardClientBrightness];
    }
    return 0.0f;
}

- (BOOL)setBrightness:(float)value {
    value = fmaxf(0.0f, fminf(1.0f, value));
    if ([self usingKeyboardClient]) {
        return [self keyboardClientSetBrightness:value];
    }
    return NO;
}

- (float)getAmbientLightLux {
    return -1.0f;
}

@end
