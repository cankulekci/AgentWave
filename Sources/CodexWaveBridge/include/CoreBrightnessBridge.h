#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface CoreBrightnessBridge : NSObject

- (BOOL)open;
- (void)close;
- (BOOL)isOpen;
- (float)getBrightness;
- (BOOL)setBrightness:(float)value;
- (float)getAmbientLightLux;

/// YES when the modern KeyboardBrightnessClient path (macOS 14+) is in use.
- (BOOL)usingKeyboardClient;

/// Backlight suppressed by the system (e.g. bright room, auto mode).
- (BOOL)isBacklightSuppressed;

/// If the system has suppressed the keyboard backlight, try to unsuppress it.
- (void)unsuppressBacklight;

/// Temporarily take manual control: disable auto brightness + suspend idle dimming.
/// Restore with -endManualControl.
- (void)beginManualControl;
- (void)endManualControl;

/// Current system settings, read before manual control so they can be restored
/// even if the app is killed mid-effect. `idleDimTime` is -1 when unsupported.
- (BOOL)autoBrightnessEnabled;
- (double)idleDimTime;
/// Writes previously saved settings back. Used for crash recovery on launch.
- (void)restoreAutoBrightness:(BOOL)enabled idleDimTime:(double)idleDimTime brightness:(float)brightness;

@end

NS_ASSUME_NONNULL_END
