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

@end

NS_ASSUME_NONNULL_END
