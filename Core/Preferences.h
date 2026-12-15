#ifndef GRAVIBOARD_PREFERENCES_H
#define GRAVIBOARD_PREFERENCES_H

#include <CoreFoundation/CoreFoundation.h>

// Shared preference domain and notification for the tweak and Settings bundle.
// Preference plists in Preferences/Resources/ must use identical keys.
#define GBPreferencesDomain CFSTR("dev.benjweaver.graviboard.preferences")
#define GBPreferencesChangedNotification CFSTR("dev.benjweaver.graviboard.preferences/changed")

#define GBKeyEnabled CFSTR("Enabled")
#define GBKeyShakeToToggle CFSTR("ShakeToToggle")
#define GBKeyShakeSensitivity CFSTR("ShakeSensitivity")
#define GBKeyWallpaperTapTrigger CFSTR("WallpaperTapTrigger")
#define GBKeyWallpaperPressTrigger CFSTR("WallpaperPressTrigger")
#define GBKeyWallpaper3DTouchSensitivity CFSTR("Wallpaper3DTouchSensitivity")
#define GBKeyStatusBarTrigger CFSTR("StatusBarTrigger")
#define GBKeyAutoResetSeconds CFSTR("AutoResetSeconds")
#define GBKeyAlwaysActive CFSTR("AlwaysActive")
#define GBKeyGravityMode CFSTR("GravityMode")
#define GBKeyGravityStrength CFSTR("GravityStrength")
#define GBKeyBounciness CFSTR("Bounciness")
#define GBKeyFriction CFSTR("Friction")
#define GBKeyAirResistance CFSTR("AirResistance")
#define GBKeyExplosionForce CFSTR("ExplosionForce")
#define GBKeyAllowRotation CFSTR("AllowRotation")
#define GBKeyIncludeWidgets CFSTR("IncludeWidgets")
#define GBKeyIncludeDock CFSTR("IncludeDock")
#define GBKeyFolderMiniIcons CFSTR("FolderMiniIcons")
#define GBKeyIncludeAppLibrary CFSTR("IncludeAppLibrary")
#define GBKeyAppLibraryAllApps CFSTR("AppLibraryAllApps")
#define GBKeyFingerGravity CFSTR("FingerGravity")
#define GBKeyFingerForce CFSTR("FingerForce")
#define GBKeyTouchMode CFSTR("TouchMode")
#define GBKeyHideLabels CFSTR("HideLabels")
#define GBKeyAllowAppLaunch CFSTR("AllowAppLaunch")
#define GBKeyImpactHaptics CFSTR("ImpactHaptics")
#define GBKeyShowHUD CFSTR("ShowHUD")
#define GBKeyDiagnosticLogging CFSTR("DiagnosticLogging")

#endif
