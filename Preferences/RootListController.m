#import <CoreFoundation/CoreFoundation.h>
#import <Preferences/PSListController.h>
#import <Preferences/PSSpecifier.h>
#import <UIKit/UIKit.h>
#import <sys/sysctl.h>

#include "../Core/GravityConfig.h"
#include "../Core/Preferences.h"

static BOOL GBPreferencesSupports3DTouch(UIViewController *controller) {
    UIForceTouchCapability cap = controller
        ? controller.traitCollection.forceTouchCapability
        : UIForceTouchCapabilityUnknown;
    if (cap == UIForceTouchCapabilityUnknown && controller.viewIfLoaded.window.windowScene.screen) {
        cap = controller.viewIfLoaded.window.windowScene.screen.traitCollection.forceTouchCapability;
    }
    if (cap == UIForceTouchCapabilityAvailable) return YES;
    if (cap == UIForceTouchCapabilityUnavailable) return NO;

    char model[64] = {0};
    size_t len = sizeof(model);
    if (sysctlbyname("hw.machine", model, &len, NULL, 0) == 0 && len > 0 && len <= sizeof(model)) {
        return gb_device_model_has_3d_touch(model);
    }
    return NO;
}

@interface GBRootListController : PSListController
@end

@interface GBTriggersListController : PSListController
@end

@interface GBPhysicsListController : PSListController
@end

@interface GBAdvancedListController : PSListController
@end

static void GBNotifyPreferencesChanged(void) {
    CFPreferencesAppSynchronize(GBPreferencesDomain);
    CFNotificationCenterPostNotification(
        CFNotificationCenterGetDarwinNotifyCenter(),
        GBPreferencesChangedNotification,
        NULL,
        NULL,
        true);
}

@implementation GBRootListController

- (NSArray *)specifiers {
    if (!_specifiers) {
        _specifiers = [self loadSpecifiersFromPlistName:@"Root" target:self];
    }
    return _specifiers;
}

@end

@implementation GBTriggersListController

- (NSArray *)specifiers {
    if (!_specifiers) {
        NSArray *loaded = [self loadSpecifiersFromPlistName:@"Triggers" target:self];
        BOOL supports3D = GBPreferencesSupports3DTouch(self);
        NSMutableArray *filtered = [NSMutableArray arrayWithCapacity:loaded.count];
        for (PSSpecifier *spec in loaded) {
            NSString *identifier = spec.identifier;
            if (supports3D) {
                if ([identifier isEqualToString:@"WallpaperPressTriggerHapticOnly"] ||
                    [identifier isEqualToString:@"StatusBarTriggerStandard"]) {
                    continue;
                }
            } else {
                if ([identifier isEqualToString:@"WallpaperPressTrigger3D"] ||
                    [identifier isEqualToString:@"Wallpaper3DTouchSensitivity"] ||
                    [identifier isEqualToString:@"StatusBarTrigger3D"]) {
                    continue;
                }
                if ([identifier isEqualToString:@"WallpaperPressGroup"]) {
                    [spec setProperty:@"Long-press empty wallpaper between icons to toggle gravity. (3D Touch is available on devices with physical 3D Touch hardware.)"
                               forKey:@"footerText"];
                } else if ([identifier isEqualToString:@"StatusBarGroup"]) {
                    [spec setProperty:@"Double-tap or hold the top status bar area on the Home Screen to toggle."
                               forKey:@"footerText"];
                }
            }
            [filtered addObject:spec];
        }
        _specifiers = filtered;
    }
    return _specifiers;
}

@end

@implementation GBPhysicsListController

- (NSArray *)specifiers {
    if (!_specifiers) {
        _specifiers = [self loadSpecifiersFromPlistName:@"Physics" target:self];
    }
    return _specifiers;
}

- (void)applyGravityPresetValue:(double)value {
    CFNumberRef num = CFNumberCreate(kCFAllocatorDefault, kCFNumberDoubleType, &value);
    CFPreferencesSetAppValue(GBKeyGravityStrength, num, GBPreferencesDomain);
    if (num) CFRelease(num);
    GBNotifyPreferencesChanged();
    [self reloadSpecifiers];
}

- (void)applyMoonPreset:(PSSpecifier *)specifier {
    (void)specifier;
    [self applyGravityPresetValue:0.17];
}

- (void)applyEarthPreset:(PSSpecifier *)specifier {
    (void)specifier;
    [self applyGravityPresetValue:1.0];
}

- (void)applyJupiterPreset:(PSSpecifier *)specifier {
    (void)specifier;
    [self applyGravityPresetValue:2.5];
}

@end

@implementation GBAdvancedListController

- (NSArray *)specifiers {
    if (!_specifiers) {
        _specifiers = [self loadSpecifiersFromPlistName:@"Advanced" target:self];
    }
    return _specifiers;
}

- (void)resetDefaults:(PSSpecifier *)specifier {
    (void)specifier;
    const CFStringRef keys[] = {
        GBKeyEnabled,
        GBKeyShakeToToggle,
        GBKeyShakeSensitivity,
        GBKeyWallpaperTapTrigger,
        GBKeyWallpaperPressTrigger,
        GBKeyWallpaper3DTouchSensitivity,
        GBKeyStatusBarTrigger,
        GBKeyAutoResetSeconds,
        GBKeyAlwaysActive,
        GBKeyGravityMode,
        GBKeyGravityStrength,
        GBKeyBounciness,
        GBKeyFriction,
        GBKeyAirResistance,
        GBKeyExplosionForce,
        GBKeyAllowRotation,
        GBKeyIncludeWidgets,
        GBKeyIncludeDock,
        GBKeyFolderMiniIcons,
        GBKeyIncludeAppLibrary,
        GBKeyAppLibraryAllApps,
        GBKeyFingerGravity,
        GBKeyFingerForce,
        GBKeyTouchMode,
        GBKeyHideLabels,
        GBKeyAllowAppLaunch,
        GBKeyImpactHaptics,
        GBKeyShowHUD,
        GBKeyDiagnosticLogging,
    };
    for (size_t index = 0; index < sizeof(keys) / sizeof(keys[0]); index++) {
        CFPreferencesSetAppValue(keys[index], NULL, GBPreferencesDomain);
    }
    GBNotifyPreferencesChanged();
    [self reloadSpecifiers];
}

@end
