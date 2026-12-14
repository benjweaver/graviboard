#import "GBPhysicsController.h"
#import "SpringBoardPrivate.h"

#import <CoreFoundation/CoreFoundation.h>
#import <CoreMotion/CoreMotion.h>
#import <QuartzCore/QuartzCore.h>
#import <UIKit/UIGestureRecognizerSubclass.h>
#import <objc/runtime.h>
#import <sys/sysctl.h>
#include <math.h>
#include <stdarg.h>

#include "../Core/PhysicsWorld.h"
#include "../Core/Preferences.h"
#include "../Core/ShakeDetector.h"

static UIScreen *GBScreenForView(UIView *view) {
    if (view.window.windowScene.screen) return view.window.windowScene.screen;
    if (view.window.screen) return view.window.screen;
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if ([scene isKindOfClass:[UIWindowScene class]]) {
            UIScreen *screen = ((UIWindowScene *)scene).screen;
            if (screen) return screen;
        }
    }
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    return UIScreen.mainScreen;
#pragma clang diagnostic pop
}

static BOOL GBDeviceSupports3DTouchForView(UIView *view) {
    UIForceTouchCapability cap = view
        ? view.traitCollection.forceTouchCapability
        : GBScreenForView(nil).traitCollection.forceTouchCapability;
    if (cap == UIForceTouchCapabilityUnknown && view != nil) {
        cap = GBScreenForView(view).traitCollection.forceTouchCapability;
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

@interface GBForcePressGestureRecognizer : UIGestureRecognizer
@property (nonatomic) GB3DTouchSensitivity sensitivity;
@property (nonatomic) CGFloat allowableMovement;
@end

@implementation GBForcePressGestureRecognizer {
    UITouch *_trackedTouch;
    CGPoint _startLocation;
}

- (instancetype)initWithTarget:(id)target action:(SEL)action {
    self = [super initWithTarget:target action:action];
    if (self) {
        _allowableMovement = 18.0;
        _sensitivity = GB3DTouchSensitivityMedium;
    }
    return self;
}

- (void)reset {
    [super reset];
    _trackedTouch = nil;
    _startLocation = CGPointZero;
}

- (void)evaluateTouch:(UITouch *)touch {
    if (self.state != UIGestureRecognizerStatePossible) return;
    if (gb_3d_touch_should_trigger(touch.force, touch.maximumPossibleForce, _sensitivity)) {
        self.state = UIGestureRecognizerStateRecognized;
    }
}

- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    [super touchesBegan:touches withEvent:event];
    if (_trackedTouch != nil || touches.count > 1 ||
        [event touchesForGestureRecognizer:self].count > 1) {
        self.state = UIGestureRecognizerStateFailed;
        return;
    }
    UITouch *touch = touches.anyObject;
    if (!touch || touch.maximumPossibleForce <= 0.0) {
        self.state = UIGestureRecognizerStateFailed;
        return;
    }
    _trackedTouch = touch;
    _startLocation = [touch locationInView:self.view];
    [self evaluateTouch:touch];
}

- (void)touchesMoved:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    [super touchesMoved:touches withEvent:event];
    if (!_trackedTouch || ![touches containsObject:_trackedTouch]) return;
    CGPoint current = [_trackedTouch locationInView:self.view];
    CGFloat dist = hypot(current.x - _startLocation.x, current.y - _startLocation.y);
    if (dist > _allowableMovement) {
        self.state = UIGestureRecognizerStateFailed;
        return;
    }
    [self evaluateTouch:_trackedTouch];
}

- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    [super touchesEnded:touches withEvent:event];
    if (_trackedTouch && [touches containsObject:_trackedTouch] &&
        self.state == UIGestureRecognizerStatePossible) {
        self.state = UIGestureRecognizerStateFailed;
    }
}

- (void)touchesCancelled:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    [super touchesCancelled:touches withEvent:event];
    if (_trackedTouch && [touches containsObject:_trackedTouch] &&
        self.state == UIGestureRecognizerStatePossible) {
        self.state = UIGestureRecognizerStateFailed;
    }
}

@end

@interface GBTrackedBody : NSObject
@property (nonatomic, strong) UIView *spriteView;
@property (nonatomic, weak) UIView *sourceIconView;
@property (nonatomic) CGFloat originalAlpha;
@property (nonatomic) NSUInteger bodyIndex;
@end

@implementation GBTrackedBody
@end

@interface GBTouchTrack : NSObject
@property (nonatomic) uintptr_t touchId;
@property (nonatomic) CGPoint startPoint;
@property (nonatomic) CGPoint lastPoint;
@property (nonatomic) CFTimeInterval startTime;
@property (nonatomic) CFTimeInterval lastTime;
@property (nonatomic) CGFloat maxTravel;
@property (nonatomic) BOOL isGrabbing;
@property (nonatomic) NSUInteger grabbedBodyIndex;
@end

@implementation GBTouchTrack
@end

@protocol GBPhysicsStageDelegate <NSObject>
- (void)stageBeganTouch:(UITouch *)touch atPoint:(CGPoint)point;
- (void)stageMovedTouch:(UITouch *)touch atPoint:(CGPoint)point;
- (void)stageEndedTouch:(UITouch *)touch atPoint:(CGPoint)point cancelled:(BOOL)cancelled;
@end

@interface GBPhysicsStageView : UIView
@property (nonatomic, weak) id<GBPhysicsStageDelegate> touchDelegate;
@end

@implementation GBPhysicsStageView

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.multipleTouchEnabled = YES;
        self.exclusiveTouch = NO;
        self.backgroundColor = [UIColor clearColor];
        self.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    }
    return self;
}

- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    (void)event;
    for (UITouch *touch in touches) {
        [self.touchDelegate stageBeganTouch:touch atPoint:[touch locationInView:self]];
    }
}

- (void)touchesMoved:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    (void)event;
    for (UITouch *touch in touches) {
        [self.touchDelegate stageMovedTouch:touch atPoint:[touch locationInView:self]];
    }
}

- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    (void)event;
    for (UITouch *touch in touches) {
        [self.touchDelegate stageEndedTouch:touch atPoint:[touch locationInView:self] cancelled:NO];
    }
}

- (void)touchesCancelled:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    (void)event;
    for (UITouch *touch in touches) {
        [self.touchDelegate stageEndedTouch:touch atPoint:[touch locationInView:self] cancelled:YES];
    }
}

- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)gestureRecognizer {
    if ([[GBPhysicsController sharedController] isOwnedGestureRecognizer:gestureRecognizer]) {
        return YES;
    }
    if ([gestureRecognizer isKindOfClass:[UILongPressGestureRecognizer class]]) {
        return NO;
    }
    return [super gestureRecognizerShouldBegin:gestureRecognizer];
}

@end

@interface GBPhysicsController () <UIGestureRecognizerDelegate, GBPhysicsStageDelegate>
@property (nonatomic, readwrite, getter=isActive) BOOL active;
@property (nonatomic, readwrite, getter=isMonitoringShake) BOOL monitoringShake;
@property (nonatomic, readwrite, getter=isHomeScreenVisible) BOOL homeScreenVisible;
@property (nonatomic, readwrite) GBConfig config;
@end

@implementation GBPhysicsController {
    GBPhysicsWorld _world;
    GBShakeDetector _shakeDetector;
    CALayer * __unsafe_unretained _renderLayers[GB_MAX_BODIES];

    CMMotionManager *_motionManager;
    NSOperationQueue *_motionQueue;
    CADisplayLink *_displayLink;
    CFTimeInterval _lastTimestamp;
    CFTimeInterval _lastHapticTimestamp;
    CFTimeInterval _lastToggleTimestamp;
    CFTimeInterval _fpsWindowStart;
    NSUInteger _fpsFrameCount;

    BOOL _monitoringGravity;

    NSHashTable<UIView *> *_trackedListViews;
    NSHashTable<UIView *> *_trackedRootFolderViews;
    NSHashTable<UIWindow *> *_trackedStatusBarWindows;
    NSMapTable<UIView *, UITapGestureRecognizer *> *_wallpaperTapRecognizers;
    NSMapTable<UIView *, UIGestureRecognizer *> *_wallpaperPressRecognizers;
    NSMapTable<UIView *, UIGestureRecognizer *> *_statusBarRecognizers;

    __weak UIView *_activeContainerView;
    __weak UIScrollView *_disabledScrollView;
    BOOL _originalScrollEnabled;
    BOOL _hasSavedScrollState;

    NSMutableArray<GBTrackedBody *> *_trackedBodies;
    NSMutableDictionary<NSNumber *, GBTouchTrack *> *_touchTracks;

    GBPhysicsStageView *_stageView;
    UIImpactFeedbackGenerator *_impactGenerator;
    NSTimer *_autoResetTimer;
    __weak UIView *_hudView;
}

+ (instancetype)sharedController {
    static GBPhysicsController *instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[GBPhysicsController alloc] initPrivate];
    });
    return instance;
}

- (instancetype)initPrivate {
    self = [super init];
    if (self) {
        _config = gb_config_default();
        gb_world_init(&_world, (GBWorldBounds){0.0, 0.0, 390.0, 844.0});
        gb_shake_detector_init(&_shakeDetector);
        gb_shake_detector_set_include_z(
            &_shakeDetector,
            UIDevice.currentDevice.userInterfaceIdiom == UIUserInterfaceIdiomPad);

        _motionManager = [[CMMotionManager alloc] init];
        _motionQueue = [[NSOperationQueue alloc] init];
        _motionQueue.maxConcurrentOperationCount = 1;
        _motionQueue.qualityOfService = NSQualityOfServiceUserInteractive;

        _trackedListViews = [NSHashTable weakObjectsHashTable];
        _trackedRootFolderViews = [NSHashTable weakObjectsHashTable];
        _trackedStatusBarWindows = [NSHashTable weakObjectsHashTable];
        _wallpaperTapRecognizers = [NSMapTable weakToStrongObjectsMapTable];
        _wallpaperPressRecognizers = [NSMapTable weakToStrongObjectsMapTable];
        _statusBarRecognizers = [NSMapTable weakToStrongObjectsMapTable];
        _trackedBodies = [NSMutableArray array];
        _touchTracks = [NSMutableDictionary dictionary];
        _lastHapticTimestamp = -10.0;
        _lastToggleTimestamp = -10.0;

        [self reloadPreferences];
        [self registerSystemObservers];
        dispatch_async(dispatch_get_main_queue(), ^{
            [self discoverAndAttachStatusBarWindows];
        });
    }
    return self;
}

#pragma mark - Logging & Preferences

- (void)logDiagnostic:(NSString *)format, ... {
    if (!_config.diagnostic_logging || !format) return;
    va_list args;
    va_start(args, format);
    NSString *body = [[NSString alloc] initWithFormat:format arguments:args];
    va_end(args);

    NSString *path = [NSTemporaryDirectory() stringByAppendingPathComponent:@"graviboard.log"];
    NSString *line = [NSString stringWithFormat:@"%@ %@\n", [NSDate date], body];

    static dispatch_queue_t logQueue;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        logQueue = dispatch_queue_create("dev.benjweaver.graviboard.log", DISPATCH_QUEUE_SERIAL);
    });
    dispatch_async(logQueue, ^{
        NSFileManager *fm = [NSFileManager defaultManager];
        NSDictionary *attrs = [fm attributesOfItemAtPath:path error:nil];
        if ([attrs fileSize] >= 256 * 1024) {
            [fm removeItemAtPath:path error:nil];
        }
        if (![fm fileExistsAtPath:path]) {
            [fm createFileAtPath:path contents:nil attributes:nil];
        }
        NSFileHandle *handle = [NSFileHandle fileHandleForWritingAtPath:path];
        if (handle) {
            [handle seekToEndOfFile];
            [handle writeData:[line dataUsingEncoding:NSUTF8StringEncoding]];
            [handle closeFile];
        }
    });
}

static BOOL GBReadBoolPref(CFStringRef key, BOOL fallback) {
    CFPropertyListRef value = CFPreferencesCopyAppValue(key, GBPreferencesDomain);
    if (!value) return fallback;
    BOOL result = (CFGetTypeID(value) == CFBooleanGetTypeID())
        ? CFBooleanGetValue((CFBooleanRef)value)
        : fallback;
    CFRelease(value);
    return result;
}

static NSInteger GBReadIntPref(CFStringRef key, NSInteger fallback) {
    CFPropertyListRef value = CFPreferencesCopyAppValue(key, GBPreferencesDomain);
    if (!value) return fallback;
    NSInteger result = fallback;
    if (CFGetTypeID(value) == CFNumberGetTypeID()) {
        CFNumberGetValue((CFNumberRef)value, kCFNumberNSIntegerType, &result);
    }
    CFRelease(value);
    return result;
}

static double GBReadDoublePref(CFStringRef key, double fallback) {
    CFPropertyListRef value = CFPreferencesCopyAppValue(key, GBPreferencesDomain);
    if (!value) return fallback;
    double result = fallback;
    if (CFGetTypeID(value) == CFNumberGetTypeID()) {
        CFNumberGetValue((CFNumberRef)value, kCFNumberDoubleType, &result);
    }
    CFRelease(value);
    return result;
}

- (void)reloadPreferences {
    CFPreferencesAppSynchronize(GBPreferencesDomain);
    GBConfig cfg = gb_config_default();
    cfg.enabled = GBReadBoolPref(GBKeyEnabled, cfg.enabled);
    cfg.shake_to_toggle = GBReadBoolPref(GBKeyShakeToToggle, cfg.shake_to_toggle);
    cfg.shake_sensitivity = (GBShakeSensitivity)GBReadIntPref(GBKeyShakeSensitivity, cfg.shake_sensitivity);
    cfg.wallpaper_tap_trigger = (GBWallpaperTapTrigger)GBReadIntPref(GBKeyWallpaperTapTrigger, cfg.wallpaper_tap_trigger);
    cfg.wallpaper_press_trigger = (GBWallpaperPressTrigger)GBReadIntPref(GBKeyWallpaperPressTrigger, cfg.wallpaper_press_trigger);
    cfg.wallpaper_3d_touch_sensitivity = (GB3DTouchSensitivity)GBReadIntPref(GBKeyWallpaper3DTouchSensitivity, cfg.wallpaper_3d_touch_sensitivity);
    cfg.status_bar_trigger = (GBStatusBarTrigger)GBReadIntPref(GBKeyStatusBarTrigger, cfg.status_bar_trigger);
    cfg.auto_reset_seconds = (int)GBReadIntPref(GBKeyAutoResetSeconds, cfg.auto_reset_seconds);
    cfg.always_active = GBReadBoolPref(GBKeyAlwaysActive, cfg.always_active);
    cfg.gravity_mode = (GBGravityMode)GBReadIntPref(GBKeyGravityMode, cfg.gravity_mode);
    cfg.gravity_strength = GBReadDoublePref(GBKeyGravityStrength, cfg.gravity_strength);
    cfg.bounciness = GBReadDoublePref(GBKeyBounciness, cfg.bounciness);
    cfg.friction = GBReadDoublePref(GBKeyFriction, cfg.friction);
    cfg.air_resistance = GBReadDoublePref(GBKeyAirResistance, cfg.air_resistance);
    cfg.explosion_force = GBReadDoublePref(GBKeyExplosionForce, cfg.explosion_force);
    cfg.allow_rotation = GBReadBoolPref(GBKeyAllowRotation, cfg.allow_rotation);
    cfg.include_widgets = GBReadBoolPref(GBKeyIncludeWidgets, cfg.include_widgets);
    cfg.include_dock = GBReadBoolPref(GBKeyIncludeDock, cfg.include_dock);
    cfg.finger_gravity = GBReadBoolPref(GBKeyFingerGravity, cfg.finger_gravity);
    cfg.finger_force = GBReadDoublePref(GBKeyFingerForce, cfg.finger_force);
    cfg.touch_mode = (GBTouchMode)GBReadIntPref(GBKeyTouchMode, cfg.touch_mode);
    cfg.hide_labels = GBReadBoolPref(GBKeyHideLabels, cfg.hide_labels);
    cfg.allow_app_launch = GBReadBoolPref(GBKeyAllowAppLaunch, cfg.allow_app_launch);
    cfg.impact_haptics = GBReadBoolPref(GBKeyImpactHaptics, cfg.impact_haptics);
    cfg.show_hud = GBReadBoolPref(GBKeyShowHUD, cfg.show_hud);
    cfg.diagnostic_logging = GBReadBoolPref(GBKeyDiagnosticLogging, cfg.diagnostic_logging);
    _config = gb_config_clamp(cfg);

    gb_world_set_material(&_world, _config.bounciness, _config.friction, _config.allow_rotation);
    gb_world_set_damping(&_world, _config.air_resistance);
    [self updateAllRootFolderRecognizers];
    [self discoverAndAttachStatusBarWindows];

    if (!_config.enabled) {
        if (_active) {
            [self deactivateAnimated:YES];
        }
        [self stopMotionSensors];
        return;
    }

    if (_active) {
        [self applyStaticOrStartMotionGravity];
        [self rescheduleAutoResetTimer];
    } else {
        [self updateIdleShakeMonitorState];
        if (_config.always_active && _homeScreenVisible) {
            [self activateIfPossible];
        }
    }
}

#pragma mark - System Observers

static void GBDarwinPreferenceChanged(CFNotificationCenterRef center,
                                      void *observer,
                                      CFStringRef name,
                                      const void *object,
                                      CFDictionaryRef userInfo) {
    (void)center;
    (void)name;
    (void)object;
    (void)userInfo;
    GBPhysicsController *controller = (__bridge GBPhysicsController *)observer;
    dispatch_async(dispatch_get_main_queue(), ^{
        [controller reloadPreferences];
    });
}

static void GBDarwinLockChanged(CFNotificationCenterRef center,
                                void *observer,
                                CFStringRef name,
                                const void *object,
                                CFDictionaryRef userInfo) {
    (void)center;
    (void)name;
    (void)object;
    (void)userInfo;
    GBPhysicsController *controller = (__bridge GBPhysicsController *)observer;
    dispatch_async(dispatch_get_main_queue(), ^{
        [controller noteScreenLockedOrBlanked];
    });
}

- (void)registerSystemObservers {
    CFNotificationCenterRef darwin = CFNotificationCenterGetDarwinNotifyCenter();
    CFNotificationCenterAddObserver(
        darwin,
        (__bridge const void *)self,
        GBDarwinPreferenceChanged,
        GBPreferencesChangedNotification,
        NULL,
        CFNotificationSuspensionBehaviorDeliverImmediately);

    CFNotificationCenterAddObserver(
        darwin,
        (__bridge const void *)self,
        GBDarwinLockChanged,
        CFSTR("com.apple.springboard.lockstate"),
        NULL,
        CFNotificationSuspensionBehaviorDeliverImmediately);

    CFNotificationCenterAddObserver(
        darwin,
        (__bridge const void *)self,
        GBDarwinLockChanged,
        CFSTR("com.apple.springboard.hasBlankedScreen"),
        NULL,
        CFNotificationSuspensionBehaviorDeliverImmediately);

    [[NSNotificationCenter defaultCenter] addObserverForName:UIApplicationProtectedDataWillBecomeUnavailable
                                                      object:nil
                                                       queue:[NSOperationQueue mainQueue]
                                                  usingBlock:^(__unused NSNotification *note) {
        [self noteScreenLockedOrBlanked];
    }];
}

#pragma mark - View Registration & Home Screen State

- (void)registerIconListView:(SBIconListView *)listView {
    if (!listView) return;
    [_trackedListViews addObject:listView];
}

- (void)registerRootFolderView:(SBRootFolderView *)rootFolderView {
    if (!rootFolderView) return;
    [_trackedRootFolderViews addObject:rootFolderView];
    [self ensureRecognizersForRootFolderView:rootFolderView];
    [self discoverAndAttachStatusBarWindows];
}

- (void)registerStatusBarWindow:(UIWindow *)statusBarWindow {
    if (!statusBarWindow) return;
    [_trackedStatusBarWindows addObject:statusBarWindow];
    [self ensureStatusBarRecognizerForHostView:statusBarWindow];
}

static id GBSharedSpringBoardSingleton(Class cls) {
    if (!cls) return nil;
    if ([cls respondsToSelector:@selector(sharedInstanceIfExists)]) {
        id instance = [cls sharedInstanceIfExists];
        if (instance) return instance;
    }
    if ([cls respondsToSelector:@selector(sharedInstanceForMainDisplayIfExists)]) {
        return [cls sharedInstanceForMainDisplayIfExists];
    }
    return nil;
}

static CGFloat GBStatusBarHeightFromManager(id mgr) {
    if (!mgr) return 0.0;
    CGFloat sbHeight = 0.0;
    if ([mgr respondsToSelector:@selector(statusBarHeight)]) {
        sbHeight = MAX(sbHeight, ((SBWindowSceneStatusBarManager *)mgr).statusBarHeight);
    }
    if ([mgr respondsToSelector:@selector(statusBarFrame)]) {
        sbHeight = MAX(sbHeight, CGRectGetHeight(((SBWindowSceneStatusBarManager *)mgr).statusBarFrame));
    }
    if ([mgr respondsToSelector:@selector(statusBar)]) {
        UIView *sb = ((SBWindowSceneStatusBarManager *)mgr).statusBar;
        if (sb) sbHeight = MAX(sbHeight, CGRectGetHeight(sb.frame));
    }
    if ([mgr respondsToSelector:@selector(statusBarWindow)]) {
        UIWindow *sbWin = ((SBWindowSceneStatusBarManager *)mgr).statusBarWindow;
        if (sbWin && [sbWin respondsToSelector:@selector(statusBar)]) {
            UIView *sb = ((SBStatusBarWindow *)sbWin).statusBar;
            if (sb) sbHeight = MAX(sbHeight, CGRectGetHeight(sb.frame));
        }
    }
    return sbHeight;
}

- (void)discoverAndAttachStatusBarWindows {
    Class mgrClass = NSClassFromString(@"SBWindowSceneStatusBarManager");
    if (mgrClass && [mgrClass respondsToSelector:@selector(windowSceneStatusBarManagerForEmbeddedDisplay)]) {
        SBWindowSceneStatusBarManager *mgr = [mgrClass windowSceneStatusBarManagerForEmbeddedDisplay];
        if (mgr && [mgr respondsToSelector:@selector(statusBarWindow)] && mgr.statusBarWindow) {
            [self registerStatusBarWindow:mgr.statusBarWindow];
        }
    }

    Class sbStatusClass = NSClassFromString(@"SBStatusBarWindow");
    Class uiStatusClass = NSClassFromString(@"UIStatusBarWindow");
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:[UIWindowScene class]]) continue;
        UIWindowScene *windowScene = (UIWindowScene *)scene;
        id sceneMgr = windowScene.statusBarManager;
        if (sceneMgr && [sceneMgr respondsToSelector:@selector(statusBarWindow)]) {
            UIWindow *sbWin = ((SBWindowSceneStatusBarManager *)sceneMgr).statusBarWindow;
            if (sbWin) [self registerStatusBarWindow:sbWin];
        }
        for (UIWindow *win in windowScene.windows) {
            if ((sbStatusClass && [win isKindOfClass:sbStatusClass]) ||
                (uiStatusClass && [win isKindOfClass:uiStatusClass]) ||
                [NSStringFromClass(win.class) containsString:@"StatusBarWindow"]) {
                [self registerStatusBarWindow:win];
            }
        }
    }
}

- (CGFloat)actualStatusBarHeightForView:(UIView *)hostView {
    CGFloat sbHeight = 0.0;
    Class mgrClass = NSClassFromString(@"SBWindowSceneStatusBarManager");
    if (mgrClass && [mgrClass respondsToSelector:@selector(windowSceneStatusBarManagerForEmbeddedDisplay)]) {
        sbHeight = MAX(sbHeight, GBStatusBarHeightFromManager(
            [mgrClass windowSceneStatusBarManagerForEmbeddedDisplay]));
    }

    UIWindow *win = [hostView isKindOfClass:[UIWindow class]]
        ? (UIWindow *)hostView
        : hostView.window;
    if (win.windowScene && win.windowScene.statusBarManager) {
        sbHeight = MAX(sbHeight, GBStatusBarHeightFromManager(win.windowScene.statusBarManager));
    } else if (sbHeight <= 0.0) {
        for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
            if (![scene isKindOfClass:[UIWindowScene class]]) continue;
            UIWindowScene *windowScene = (UIWindowScene *)scene;
            if (windowScene.statusBarManager) {
                sbHeight = MAX(sbHeight, GBStatusBarHeightFromManager(windowScene.statusBarManager));
            }
        }
    }
    return sbHeight;
}

- (CGFloat)statusBarBandHeightForView:(UIView *)hostView {
    double sbHeight = [self actualStatusBarHeightForView:hostView];
    double safeTop = hostView ? hostView.safeAreaInsets.top : 0.0;
    if (safeTop <= 0.0 && hostView.window) {
        safeTop = hostView.window.safeAreaInsets.top;
    }
    return (CGFloat)gb_status_bar_hit_band_height(sbHeight, safeTop);
}

- (BOOL)isHomeScreenCurrentlyFrontmost {
    if ([self isDeviceLockedOrCoverSheetVisible]) return NO;
    SBRootFolderView *rootView = [self activeRootFolderView];
    if (!rootView || !rootView.window || rootView.window.hidden || rootView.window.alpha <= 0.01) {
        return NO;
    }
    UIWindow *homeWindow = rootView.window;
    if ([homeWindow respondsToSelector:@selector(homeScreenViewController)]) {
        SBHomeScreenViewController *hsVC = [homeWindow homeScreenViewController];
        if (hsVC && [hsVC respondsToSelector:@selector(isIconContentHidden)] &&
            [hsVC isIconContentHidden]) {
            return NO;
        }
    }
    if ([homeWindow respondsToSelector:@selector(_sbWindowScene)]) {
        SBWindowScene *sbScene = [homeWindow _sbWindowScene];
        if (sbScene && [sbScene respondsToSelector:@selector(switcherController)]) {
            SBSwitcherController *switcher = sbScene.switcherController;
            if (switcher && [switcher respondsToSelector:@selector(unlockedEnvironmentMode)]) {
                return switcher.unlockedEnvironmentMode == 1;
            }
        }
    }
    return _homeScreenVisible || _active;
}

- (void)noteHomeScreenAppeared:(SBRootFolderController *)controller {
    (void)controller;
    _homeScreenVisible = YES;
    [self discoverAndAttachStatusBarWindows];
    [self updateIdleShakeMonitorState];
    if (_config.enabled && _config.always_active && !_active) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.15 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            if (self->_homeScreenVisible && self->_config.enabled &&
                self->_config.always_active && !self->_active) {
                [self activateIfPossible];
            }
        });
    }
}

- (void)noteHomeScreenDisappeared {
    _homeScreenVisible = NO;
    if (_active) {
        [self deactivateAnimated:NO];
    }
    [self stopMotionSensors];
}

- (void)noteCoverSheetDismissed {
    if (![self isHomeScreenCurrentlyFrontmost]) return;
    _homeScreenVisible = YES;
    [self discoverAndAttachStatusBarWindows];
    [self updateIdleShakeMonitorState];
    if (_config.enabled && _config.always_active && !_active) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.15 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            if (self->_homeScreenVisible && self->_config.enabled &&
                self->_config.always_active && !self->_active) {
                [self activateIfPossible];
            }
        });
    }
}

- (void)noteScreenLockedOrBlanked {
    if ([self isDeviceLockedOrCoverSheetVisible]) {
        _homeScreenVisible = NO;
        if (_active) {
            [self deactivateAnimated:NO];
        }
        [self stopMotionSensors];
    } else {
        [self noteCoverSheetDismissed];
    }
}

- (BOOL)isDeviceLockedOrCoverSheetVisible {
    SBLockScreenManager *lockMgr = GBSharedSpringBoardSingleton(NSClassFromString(@"SBLockScreenManager"));
    if (lockMgr && [lockMgr respondsToSelector:@selector(isUILocked)] && lockMgr.isUILocked) {
        return YES;
    }
    SBCoverSheetPresentationManager *coverMgr =
        GBSharedSpringBoardSingleton(NSClassFromString(@"SBCoverSheetPresentationManager"));
    if (coverMgr && [coverMgr respondsToSelector:@selector(isPresented)] && [coverMgr isPresented]) {
        return YES;
    }
    return NO;
}

#pragma mark - Wallpaper Tap & Status Bar Triggers

- (void)updateAllRootFolderRecognizers {
    for (SBRootFolderView *rootView in _trackedRootFolderViews) {
        [self ensureRecognizersForRootFolderView:rootView];
    }
    for (UIWindow *sbWindow in _trackedStatusBarWindows) {
        [self ensureStatusBarRecognizerForHostView:sbWindow];
    }
    [self discoverAndAttachStatusBarWindows];
}

- (BOOL)isStatusBarTriggerEnabledForView:(UIView *)view {
    if (!_config.enabled) return NO;
    switch (_config.status_bar_trigger) {
        case GBStatusBarTriggerDoubleTap:
        case GBStatusBarTriggerLongPress:
            return YES;
        case GBStatusBarTrigger3DTouch:
            return GBDeviceSupports3DTouchForView(view);
        case GBStatusBarTriggerOff:
        default:
            return NO;
    }
}

- (void)ensureStatusBarRecognizerForHostView:(UIView *)hostView {
    if (!hostView) return;
    UIGestureRecognizer *existingStatus = [_statusBarRecognizers objectForKey:hostView];
    BOOL enableStatus = [self isStatusBarTriggerEnabledForView:hostView];
    if (!enableStatus) {
        if (existingStatus) existingStatus.enabled = NO;
        return;
    }

    Class desiredClass = [UITapGestureRecognizer class];
    if (_config.status_bar_trigger == GBStatusBarTriggerLongPress) {
        desiredClass = [UILongPressGestureRecognizer class];
    } else if (_config.status_bar_trigger == GBStatusBarTrigger3DTouch) {
        desiredClass = [GBForcePressGestureRecognizer class];
    }
    if (existingStatus && ![existingStatus isKindOfClass:desiredClass]) {
        [hostView removeGestureRecognizer:existingStatus];
        [_statusBarRecognizers removeObjectForKey:hostView];
        existingStatus = nil;
    }

    if (!existingStatus) {
        if (_config.status_bar_trigger == GBStatusBarTriggerLongPress) {
            UILongPressGestureRecognizer *lp =
                [[UILongPressGestureRecognizer alloc] initWithTarget:self
                                                              action:@selector(handleTriggerRecognizer:)];
            lp.minimumPressDuration = 0.45;
            lp.allowableMovement = 14.0;
            lp.cancelsTouchesInView = NO;
            lp.delegate = self;
            existingStatus = lp;
        } else if (_config.status_bar_trigger == GBStatusBarTrigger3DTouch) {
            GBForcePressGestureRecognizer *fp =
                [[GBForcePressGestureRecognizer alloc] initWithTarget:self
                                                               action:@selector(handleTriggerRecognizer:)];
            fp.allowableMovement = 18.0;
            fp.cancelsTouchesInView = YES;
            fp.delaysTouchesBegan = NO;
            fp.delaysTouchesEnded = NO;
            fp.delegate = self;
            existingStatus = fp;
        } else {
            UITapGestureRecognizer *sbTap =
                [[UITapGestureRecognizer alloc] initWithTarget:self
                                                        action:@selector(handleTriggerRecognizer:)];
            sbTap.numberOfTapsRequired = 2;
            sbTap.cancelsTouchesInView = NO;
            sbTap.delaysTouchesBegan = NO;
            sbTap.delaysTouchesEnded = NO;
            sbTap.delegate = self;
            existingStatus = sbTap;
        }
        [hostView addGestureRecognizer:existingStatus];
        [_statusBarRecognizers setObject:existingStatus forKey:hostView];
        [self logDiagnostic:@"Attached status bar trigger (%@) to %@",
         NSStringFromClass(existingStatus.class), NSStringFromClass(hostView.class)];
    }
    if ([existingStatus isKindOfClass:[GBForcePressGestureRecognizer class]]) {
        ((GBForcePressGestureRecognizer *)existingStatus).sensitivity = _config.wallpaper_3d_touch_sensitivity;
    }
    existingStatus.enabled = YES;
}

- (BOOL)shouldInterceptStatusBarHitTestInWindow:(UIWindow *)window atPoint:(CGPoint)point {
    if (![self isStatusBarTriggerEnabledForView:window] || !window) {
        return NO;
    }
    if (![self isHomeScreenCurrentlyFrontmost]) return NO;
    if (!_active) {
        SBRootFolderView *rootView = [self activeRootFolderView];
        SBIconListView *listView = [self activeIconListViewWithRootFolderView:rootView];
        if (![self isSpringBoardReadyToActivateWithRootView:rootView listView:listView]) {
            return NO;
        }
    }
    return point.y >= 0.0 && point.y <= [self statusBarBandHeightForView:window];
}

- (void)ensureRecognizersForRootFolderView:(SBRootFolderView *)rootFolderView {
    if (!rootFolderView) return;

    // 1. Wallpaper multi-tap
    UITapGestureRecognizer *tap = [_wallpaperTapRecognizers objectForKey:rootFolderView];
    BOOL enableWallpaper = _config.enabled && (_config.wallpaper_tap_trigger != GBWallpaperTapOff);
    if (!enableWallpaper) {
        if (tap) tap.enabled = NO;
    } else {
        if (!tap) {
            tap = [[UITapGestureRecognizer alloc] initWithTarget:self
                                                          action:@selector(handleTriggerRecognizer:)];
            tap.cancelsTouchesInView = NO;
            tap.delaysTouchesBegan = NO;
            tap.delaysTouchesEnded = NO;
            tap.delegate = self;
            [rootFolderView addGestureRecognizer:tap];
            [_wallpaperTapRecognizers setObject:tap forKey:rootFolderView];
        }
        tap.numberOfTapsRequired = (_config.wallpaper_tap_trigger == GBWallpaperTapTriple) ? 3 : 2;
        tap.enabled = YES;
    }

    // 2. Status bar trigger (fallback on root folder view; primary attaches on SBStatusBarWindow)
    [self ensureStatusBarRecognizerForHostView:rootFolderView];

    // 3. Wallpaper press (3D Touch or Haptic Touch)
    UIGestureRecognizer *existingPress = [_wallpaperPressRecognizers objectForKey:rootFolderView];
    BOOL supports3DTouch = GBDeviceSupports3DTouchForView(rootFolderView);
    BOOL enablePress = _config.enabled &&
        (_config.wallpaper_press_trigger == GBWallpaperPressHapticTouch ||
         (_config.wallpaper_press_trigger == GBWallpaperPress3DTouch && supports3DTouch));
    if (!enablePress) {
        if (existingPress) existingPress.enabled = NO;
        return;
    }

    BOOL want3DTouch = (_config.wallpaper_press_trigger == GBWallpaperPress3DTouch);
    BOOL is3DTouch = [existingPress isKindOfClass:[GBForcePressGestureRecognizer class]];
    if (existingPress && (want3DTouch != is3DTouch)) {
        [rootFolderView removeGestureRecognizer:existingPress];
        [_wallpaperPressRecognizers removeObjectForKey:rootFolderView];
        existingPress = nil;
    }

    if (!existingPress) {
        if (want3DTouch) {
            GBForcePressGestureRecognizer *fp =
                [[GBForcePressGestureRecognizer alloc] initWithTarget:self
                                                               action:@selector(handleWallpaperPressRecognizer:)];
            fp.allowableMovement = 18.0;
            fp.cancelsTouchesInView = YES;
            fp.delaysTouchesBegan = NO;
            fp.delaysTouchesEnded = NO;
            fp.delegate = self;
            existingPress = fp;
        } else {
            UILongPressGestureRecognizer *lp =
                [[UILongPressGestureRecognizer alloc] initWithTarget:self
                                                              action:@selector(handleWallpaperPressRecognizer:)];
            lp.minimumPressDuration = 0.42;
            lp.allowableMovement = 14.0;
            lp.cancelsTouchesInView = YES;
            lp.delegate = self;
            existingPress = lp;
        }
        [rootFolderView addGestureRecognizer:existingPress];
        [_wallpaperPressRecognizers setObject:existingPress forKey:rootFolderView];
    }

    if (want3DTouch && [existingPress isKindOfClass:[GBForcePressGestureRecognizer class]]) {
        ((GBForcePressGestureRecognizer *)existingPress).sensitivity = _config.wallpaper_3d_touch_sensitivity;
    }
    existingPress.enabled = YES;
}

- (BOOL)isOwnedGestureRecognizer:(UIGestureRecognizer *)recognizer {
    if (!recognizer) return NO;
    for (UIView *key in _wallpaperTapRecognizers) {
        if ([_wallpaperTapRecognizers objectForKey:key] == recognizer) return YES;
    }
    for (UIView *key in _statusBarRecognizers) {
        if ([_statusBarRecognizers objectForKey:key] == recognizer) return YES;
    }
    for (UIView *key in _wallpaperPressRecognizers) {
        if ([_wallpaperPressRecognizers objectForKey:key] == recognizer) return YES;
    }
    return NO;
}

- (void)cancelCompetingLongPressRecognizersInView:(UIView *)hostView {
    if (!hostView) return;
    NSMutableArray<UIView *> *viewsToScan = [NSMutableArray array];
    UIView *cursor = hostView;
    while (cursor) {
        [viewsToScan addObject:cursor];
        if ([cursor isKindOfClass:[UIWindow class]]) break;
        cursor = cursor.superview;
    }
    for (UIView *subview in hostView.subviews) {
        [viewsToScan addObject:subview];
    }
    SBRootFolderView *rootView = [self activeRootFolderView];
    SBIconListView *listView = [self activeIconListViewWithRootFolderView:rootView];
    if (listView) {
        [viewsToScan addObject:listView];
    }

    for (UIView *view in viewsToScan) {
        for (UIGestureRecognizer *gr in [view.gestureRecognizers copy]) {
            if ([self isOwnedGestureRecognizer:gr]) continue;
            if ([gr isKindOfClass:[UILongPressGestureRecognizer class]] && gr.enabled) {
                gr.enabled = NO;
                gr.enabled = YES;
            }
        }
    }
}

- (void)handleTriggerRecognizer:(UIGestureRecognizer *)recognizer {
    if ([recognizer isKindOfClass:[UILongPressGestureRecognizer class]]) {
        if (recognizer.state != UIGestureRecognizerStateBegan) return;
    } else {
        if (recognizer.state != UIGestureRecognizerStateRecognized) return;
    }
    if (!_config.enabled) return;
    if ([recognizer isKindOfClass:[GBForcePressGestureRecognizer class]] &&
        _config.impact_haptics &&
        (CACurrentMediaTime() - _lastToggleTimestamp) >= 0.85) {
        if (!_impactGenerator) {
            _impactGenerator = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight];
        }
        [_impactGenerator prepare];
        [_impactGenerator impactOccurredWithIntensity:0.65];
    }
    [self logDiagnostic:@"Trigger fired (%@) on %@",
     NSStringFromClass(recognizer.class), NSStringFromClass(recognizer.view.class)];
    [self toggle];
}

- (void)handleWallpaperPressRecognizer:(UIGestureRecognizer *)recognizer {
    if ([recognizer isKindOfClass:[UILongPressGestureRecognizer class]]) {
        if (recognizer.state != UIGestureRecognizerStateBegan) return;
    } else {
        if (recognizer.state != UIGestureRecognizerStateRecognized) return;
    }
    if (!_config.enabled) return;

    [self cancelCompetingLongPressRecognizersInView:recognizer.view];

    if (_active && _config.impact_haptics) {
        if (!_impactGenerator) {
            _impactGenerator = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight];
        }
        [_impactGenerator prepare];
        [_impactGenerator impactOccurredWithIntensity:0.65];
    }
    [self toggle];
}

#pragma mark - Motion Sensors

- (BOOL)usesDeviceMotionGravity {
    return (_config.gravity_mode == GBGravityModeMotion ||
            _config.gravity_mode == GBGravityModeTiltOnly);
}

- (void)updateIdleShakeMonitorState {
    BOOL needAccelerometerForShake = _config.enabled && _config.shake_to_toggle &&
        _homeScreenVisible && ![self isDeviceLockedOrCoverSheetVisible] &&
        !(_active && _monitoringGravity);

    if (!needAccelerometerForShake) {
        if (_monitoringShake) {
            if (_motionManager.isAccelerometerActive) {
                [_motionManager stopAccelerometerUpdates];
            }
            _monitoringShake = NO;
        }
        return;
    }

    if (!_motionManager.isAccelerometerAvailable) return;

    if (!_monitoringShake) {
        gb_shake_detector_reset(&_shakeDetector);
        _motionManager.accelerometerUpdateInterval = 1.0 / 50.0;
        __weak typeof(self) weakSelf = self;
        [_motionManager startAccelerometerUpdatesToQueue:_motionQueue
                                             withHandler:^(CMAccelerometerData *data, NSError *error) {
            if (error || !data) return;
            __strong typeof(weakSelf) strongSelf = weakSelf;
            if (!strongSelf) return;
            BOOL triggered = gb_shake_detector_push_sample(
                &strongSelf->_shakeDetector,
                data.acceleration.x,
                data.acceleration.y,
                data.acceleration.z,
                data.timestamp,
                strongSelf->_config.shake_sensitivity);
            if (triggered) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    [strongSelf toggle];
                });
            }
        }];
        _monitoringShake = YES;
    }
}

- (void)applyStaticOrStartMotionGravity {
    if (![self usesDeviceMotionGravity]) {
        if (_monitoringGravity) {
            [_motionManager stopDeviceMotionUpdates];
            _monitoringGravity = NO;
        }
        double scale = gb_gravity_accel_pts_per_sec2(_config.gravity_strength);
        if (_config.gravity_mode == GBGravityModeFixedUp) {
            gb_world_set_gravity(&_world, 0.0, -scale);
        } else if (_config.gravity_mode == GBGravityModeZeroG) {
            gb_world_set_gravity(&_world, 0.0, 0.0);
        } else {
            gb_world_set_gravity(&_world, 0.0, scale);
        }
        [self updateIdleShakeMonitorState];
        return;
    }

    if (_monitoringGravity) return;
    if (_monitoringShake) {
        if (_motionManager.isAccelerometerActive) {
            [_motionManager stopAccelerometerUpdates];
        }
        _monitoringShake = NO;
    }
    if (!_motionManager.isDeviceMotionAvailable) {
        gb_world_set_gravity(&_world, 0.0, gb_gravity_accel_pts_per_sec2(_config.gravity_strength));
        return;
    }

    gb_shake_detector_reset(&_shakeDetector);
    _motionManager.deviceMotionUpdateInterval = 1.0 / 60.0;
    [_motionManager startDeviceMotionUpdates];
    _monitoringGravity = YES;
}

- (void)stopMotionSensors {
    if (_monitoringShake || _motionManager.isAccelerometerActive) {
        [_motionManager stopAccelerometerUpdates];
    }
    if (_monitoringGravity || _motionManager.isDeviceMotionActive) {
        [_motionManager stopDeviceMotionUpdates];
    }
    _monitoringShake = NO;
    _monitoringGravity = NO;
}

- (UIInterfaceOrientation)currentInterfaceOrientationForView:(UIView *)view {
    UIWindowScene *windowScene = view.window.windowScene;
    if (windowScene) {
#if defined(__IPHONE_26_0) && __IPHONE_OS_VERSION_MAX_ALLOWED >= __IPHONE_26_0
        if (@available(iOS 26.0, *)) {
            return windowScene.effectiveGeometry.interfaceOrientation;
        }
#endif
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
        return windowScene.interfaceOrientation;
#pragma clang diagnostic pop
    }
    return UIInterfaceOrientationPortrait;
}

- (void)applyDeviceGravityX:(double)devX y:(double)devY {
    UIInterfaceOrientation orientation = [self currentInterfaceOrientationForView:_activeContainerView];
    double sx = devX;
    double sy = -devY;

    switch (orientation) {
        case UIInterfaceOrientationPortraitUpsideDown:
            sx = -devX;
            sy = devY;
            break;
        case UIInterfaceOrientationLandscapeLeft:
            sx = devY;
            sy = devX;
            break;
        case UIInterfaceOrientationLandscapeRight:
            sx = -devY;
            sy = -devX;
            break;
        case UIInterfaceOrientationPortrait:
        case UIInterfaceOrientationUnknown:
        default:
            sx = devX;
            sy = -devY;
            break;
    }

    double scale = gb_gravity_accel_pts_per_sec2(_config.gravity_strength);
    gb_world_set_gravity(&_world, sx * scale, sy * scale);
}

#pragma mark - HUD & Auto-Reset Timer

- (void)showStatusHUDWithText:(NSString *)text inView:(UIView *)parent {
    if (!_config.show_hud || !parent || !text) return;
    if (_hudView) {
        [_hudView removeFromSuperview];
        _hudView = nil;
    }

    UILabel *label = [[UILabel alloc] init];
    label.text = text;
    label.font = [UIFont systemFontOfSize:13.0 weight:UIFontWeightSemibold];
    label.textColor = UIColor.whiteColor;
    label.textAlignment = NSTextAlignmentCenter;
    [label sizeToFit];

    CGFloat w = CGRectGetWidth(label.bounds) + 32.0;
    CGFloat h = 34.0;
    CGFloat topY = MAX(parent.safeAreaInsets.top, 44.0) + 10.0;

    UIView *pill = [[UIView alloc] initWithFrame:CGRectMake((CGRectGetWidth(parent.bounds) - w) * 0.5,
                                                            topY, w, h)];
    pill.userInteractionEnabled = NO;
    pill.backgroundColor = [UIColor colorWithWhite:0.08 alpha:0.82];
    pill.layer.cornerRadius = h * 0.5;
    pill.layer.cornerCurve = kCACornerCurveContinuous;
    CGFloat displayScale = parent.traitCollection.displayScale;
    if (displayScale <= 0.0) displayScale = GBScreenForView(parent).scale;
    if (displayScale <= 0.0) displayScale = 2.0;
    pill.layer.borderWidth = 1.0 / displayScale;
    pill.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.16].CGColor;
    pill.alpha = 0.0;

    label.frame = pill.bounds;
    [pill addSubview:label];
    [parent addSubview:pill];
    _hudView = pill;

    [UIView animateWithDuration:0.14 animations:^{
        pill.alpha = 1.0;
    } completion:^(__unused BOOL finished) {
        [UIView animateWithDuration:0.25 delay:0.65 options:0 animations:^{
            pill.alpha = 0.0;
        } completion:^(__unused BOOL done) {
            [pill removeFromSuperview];
        }];
    }];
}

- (void)invalidateAutoResetTimer {
    if (_autoResetTimer) {
        [_autoResetTimer invalidate];
        _autoResetTimer = nil;
    }
}

- (void)rescheduleAutoResetTimer {
    [self invalidateAutoResetTimer];
    if (!_active || _config.auto_reset_seconds <= 0) return;

    __weak typeof(self) weakSelf = self;
    _autoResetTimer = [NSTimer scheduledTimerWithTimeInterval:(NSTimeInterval)_config.auto_reset_seconds
                                                      repeats:NO
                                                        block:^(__unused NSTimer *timer) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (strongSelf && strongSelf.isActive) {
            [strongSelf deactivateAnimated:YES];
        }
    }];
}

#pragma mark - Active Icon / Container Discovery

- (SBWindowScene *)activeSpringBoardWindowScene {
    for (SBRootFolderView *view in _trackedRootFolderViews) {
        if (view.window && [view.window respondsToSelector:@selector(_sbWindowScene)]) {
            SBWindowScene *sbScene = [view.window _sbWindowScene];
            if (sbScene) return sbScene;
        }
    }
    Class sbSceneClass = NSClassFromString(@"SBWindowScene");
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (sbSceneClass && [scene isKindOfClass:sbSceneClass]) {
            return (SBWindowScene *)scene;
        }
        if ([scene respondsToSelector:@selector(homeScreenController)] ||
            [scene respondsToSelector:@selector(iconController)]) {
            return (SBWindowScene *)scene;
        }
    }
    return nil;
}

- (SBHIconManager *)activeIconManager {
    SBIconController *iconController = GBSharedSpringBoardSingleton(NSClassFromString(@"SBIconController"));
    if (iconController && [iconController respondsToSelector:@selector(iconManager)]) {
        SBHIconManager *mgr = iconController.iconManager;
        if (mgr) return mgr;
    }

    SBWindowScene *sbScene = [self activeSpringBoardWindowScene];
    if (sbScene) {
        if ([sbScene respondsToSelector:@selector(homeScreenController)]) {
            SBHomeScreenController *hsCtrl = sbScene.homeScreenController;
            if (hsCtrl && [hsCtrl respondsToSelector:@selector(iconManager)] && hsCtrl.iconManager) {
                return hsCtrl.iconManager;
            }
        }
        if ([sbScene respondsToSelector:@selector(iconController)]) {
            SBIconController *sceneIconCtrl = sbScene.iconController;
            if (sceneIconCtrl && [sceneIconCtrl respondsToSelector:@selector(iconManager)] &&
                sceneIconCtrl.iconManager) {
                return sceneIconCtrl.iconManager;
            }
        }
    }
    return nil;
}

- (SBRootFolderController *)activeRootFolderController {
    SBHIconManager *iconManager = [self activeIconManager];
    if (iconManager && [iconManager respondsToSelector:@selector(rootFolderController)]) {
        SBRootFolderController *rfc = iconManager.rootFolderController;
        if (rfc) return rfc;
    }

    SBIconController *iconController = GBSharedSpringBoardSingleton(NSClassFromString(@"SBIconController"));
    if (iconController && [iconController respondsToSelector:@selector(rootFolderController)]) {
        SBRootFolderController *rfc = iconController.rootFolderController;
        if (rfc) return rfc;
    }

    SBWindowScene *sbScene = [self activeSpringBoardWindowScene];
    if (sbScene && [sbScene respondsToSelector:@selector(homeScreenController)]) {
        SBHomeScreenController *hsCtrl = sbScene.homeScreenController;
        if (hsCtrl && [hsCtrl respondsToSelector:@selector(_rootFolderController)]) {
            return [hsCtrl _rootFolderController];
        }
    }
    return nil;
}

- (SBRootFolderView *)activeRootFolderView {
    SBRootFolderController *rootController = [self activeRootFolderController];
    if (rootController && [rootController respondsToSelector:@selector(rootFolderView)]) {
        SBRootFolderView *view = rootController.rootFolderView;
        if (view && view.window) return view;
    }

    for (SBRootFolderView *view in _trackedRootFolderViews) {
        if (view.window && !view.hidden && view.alpha > 0.01) {
            return view;
        }
    }
    return nil;
}

- (SBIconListView *)activeIconListViewWithRootFolderView:(SBRootFolderView *)rootView {
    if (rootView && [rootView respondsToSelector:@selector(currentIconListView)]) {
        SBIconListView *listView = rootView.currentIconListView;
        if (listView && listView.window) return listView;
    }

    CGSize screenSize = GBScreenForView(rootView).bounds.size;
    CGPoint screenCenter = CGPointMake(screenSize.width * 0.5, screenSize.height * 0.5);
    SBIconListView *best = nil;
    CGFloat bestDist = CGFLOAT_MAX;

    for (UIView *candidate in _trackedListViews) {
        if (!candidate.window || candidate.hidden || candidate.alpha <= 0.01) continue;
        Class dockClass = NSClassFromString(@"SBDockIconListView");
        if (dockClass && [candidate isKindOfClass:dockClass]) continue;

        CGRect frameInWindow = [candidate convertRect:candidate.bounds toView:candidate.window];
        CGPoint center = CGPointMake(CGRectGetMidX(frameInWindow), CGRectGetMidY(frameInWindow));
        CGFloat dist = hypot(center.x - screenCenter.x, center.y - screenCenter.y);
        if (dist < bestDist) {
            bestDist = dist;
            best = (SBIconListView *)candidate;
        }
    }
    return best;
}

- (SBIconListView *)activeDockListViewWithRootFolderView:(SBRootFolderView *)rootView {
    if (rootView && [rootView respondsToSelector:@selector(dockListView)]) {
        SBIconListView *dock = rootView.dockListView;
        if (dock && dock.window) return dock;
    }
    if (rootView && [rootView respondsToSelector:@selector(dockView)] && rootView.dockView &&
        [rootView.dockView respondsToSelector:@selector(dockListView)]) {
        SBIconListView *dock = rootView.dockView.dockListView;
        if (dock && dock.window) return dock;
    }
    SBHIconManager *iconManager = [self activeIconManager];
    if (iconManager && [iconManager respondsToSelector:@selector(dockListView)]) {
        SBIconListView *dock = iconManager.dockListView;
        if (dock && dock.window) return dock;
    }
    Class dockClass = NSClassFromString(@"SBDockIconListView");
    if (dockClass) {
        for (UIView *candidate in _trackedListViews) {
            if ([candidate isKindOfClass:dockClass] && candidate.window &&
                !candidate.hidden && candidate.alpha > 0.01) {
                return (SBIconListView *)candidate;
            }
        }
    }
    return nil;
}

- (BOOL)isSpringBoardReadyToActivateWithRootView:(SBRootFolderView *)rootView
                                        listView:(SBIconListView *)listView {
    if (!_config.enabled || !listView || !listView.window) return NO;
    if ([self isDeviceLockedOrCoverSheetVisible]) return NO;

    if ([listView respondsToSelector:@selector(isEditing)] && listView.isEditing) return NO;
    if (rootView) {
        if ([rootView respondsToSelector:@selector(isEditing)] && rootView.isEditing) return NO;
        if ([rootView respondsToSelector:@selector(isScrolling)] && rootView.isScrolling) return NO;
        if ([rootView respondsToSelector:@selector(isOnLeadingCustomPage)] &&
            [rootView isOnLeadingCustomPage]) return NO;
    }

    SBHIconManager *iconManager = [self activeIconManager];
    if (iconManager) {
        if ([iconManager respondsToSelector:@selector(isEditing)] && iconManager.isEditing) return NO;
        if ([iconManager respondsToSelector:@selector(hasOpenFolder)] && iconManager.hasOpenFolder) return NO;
        if ([iconManager respondsToSelector:@selector(isOverlayTodayViewVisible)] &&
            iconManager.isOverlayTodayViewVisible) return NO;
        if ([iconManager respondsToSelector:@selector(isTodayViewEffectivelyVisible)] &&
            [iconManager isTodayViewEffectivelyVisible]) return NO;
        if ([iconManager respondsToSelector:@selector(isMainDisplayLibraryViewVisible)] &&
            iconManager.isMainDisplayLibraryViewVisible) return NO;
        if ([iconManager respondsToSelector:@selector(isShowingOrTransitioningToTrailingCustomView)] &&
            [iconManager isShowingOrTransitioningToTrailingCustomView]) return NO;
    }
    SBRootFolderController *rfc = [self activeRootFolderController];
    if (rfc) {
        if ([rfc respondsToSelector:@selector(isOnLeadingCustomPage)] &&
            [rfc isOnLeadingCustomPage]) return NO;
        if ([rfc respondsToSelector:@selector(isLeadingCustomViewVisibleOrTransitionDestination)] &&
            [rfc isLeadingCustomViewVisibleOrTransitionDestination]) return NO;
        if ([rfc respondsToSelector:@selector(isTrailingCustomViewVisibleOrTransitionDestination)] &&
            [rfc isTrailingCustomViewVisibleOrTransitionDestination]) return NO;
        if ([rfc respondsToSelector:@selector(isPageManagementUIVisible)] &&
            rfc.isPageManagementUIVisible) return NO;
        if ([rfc respondsToSelector:@selector(isAnySearchVisibleOrTransitioning)] &&
            rfc.isAnySearchVisibleOrTransitioning) return NO;
    }

    return YES;
}

- (NSArray<SBIconView *> *)iconViewsInListView:(SBIconListView *)listView {
    if (!listView) return @[];
    NSMutableArray<SBIconView *> *result = [NSMutableArray array];
    Class iconViewClass = NSClassFromString(@"SBIconView");

    if ([listView respondsToSelector:@selector(enumerateDisplayedIconViewsUsingBlock:)]) {
        [listView enumerateDisplayedIconViewsUsingBlock:^(SBIconView *iconView, BOOL *stop) {
            (void)stop;
            if (iconView) [result addObject:iconView];
        }];
    } else if ([listView respondsToSelector:@selector(enumerateIconViewsUsingBlock:)]) {
        [listView enumerateIconViewsUsingBlock:^(SBIconView *iconView, BOOL *stop) {
            (void)stop;
            if (iconView) [result addObject:iconView];
        }];
    } else {
        for (UIView *subview in listView.subviews) {
            if (!iconViewClass || [subview isKindOfClass:iconViewClass]) {
                [result addObject:(SBIconView *)subview];
            }
        }
    }
    return result;
}

- (BOOL)isIconViewWidget:(SBIconView *)iconView {
    if (!iconView) return NO;
    CGRect bounds = iconView.bounds;
    return (bounds.size.width > 115.0 || bounds.size.height > 130.0);
}

- (UIView *)snapshotSpriteForIconView:(SBIconView *)iconView
                             isWidget:(BOOL)isWidget
                      inContainerView:(UIView *)containerView
                             outFrame:(CGRect *)outFrame {
    BOOL isFolder = [iconView respondsToSelector:@selector(isFolderIcon)] && [iconView isFolderIcon];
    UIView *sourceView = iconView;

    if (isWidget && _config.hide_labels &&
        [iconView respondsToSelector:@selector(customIconImageViewController)]) {
        UIViewController *widgetVC = iconView.customIconImageViewController;
        UIView *widgetView = widgetVC.viewIfLoaded;
        if (widgetView && widgetView.window && !widgetView.hidden &&
            widgetView.bounds.size.width > 60.0 && widgetView.bounds.size.height > 60.0) {
            sourceView = widgetView;
        }
    } else if (!isWidget && !isFolder && _config.hide_labels &&
        [iconView respondsToSelector:@selector(_iconImageView)]) {
        UIView *imgView = [iconView _iconImageView];
        if (imgView && imgView.window && !imgView.hidden &&
            imgView.bounds.size.width > 20.0 && imgView.bounds.size.height > 20.0) {
            sourceView = imgView;
        }
    }

    CGRect frameInStage = [sourceView convertRect:sourceView.bounds toView:containerView];
    if (CGRectIsEmpty(frameInStage) || frameInStage.size.width < 8.0 || frameInStage.size.height < 8.0) {
        return nil;
    }
    if (!CGRectIntersectsRect(containerView.bounds, frameInStage)) {
        return nil;
    }

    UIView *sprite = [sourceView snapshotViewAfterScreenUpdates:NO];
    if (!sprite || CGRectIsEmpty(sprite.bounds)) {
        if (!isWidget && [iconView respondsToSelector:@selector(iconImageSnapshot)]) {
            UIImage *img = iconView.iconImageSnapshot;
            if (img && img.CGImage) {
                UIView *leaf = [[UIView alloc] initWithFrame:frameInStage];
                leaf.layer.contents = (__bridge id)img.CGImage;
                leaf.layer.contentsScale = img.scale;
                leaf.layer.contentsGravity = kCAGravityResizeAspect;
                sprite = leaf;
            }
        }
    }
    if (!sprite) return nil;

    sprite.frame = frameInStage;
    sprite.userInteractionEnabled = NO;
    if (outFrame) *outFrame = frameInStage;
    return sprite;
}

#pragma mark - Activation & Deactivation

- (void)toggle {
    CFTimeInterval now = CACurrentMediaTime();
    if ((now - _lastToggleTimestamp) < 0.85) return;
    _lastToggleTimestamp = now;

    if (_active) {
        [self deactivateAnimated:YES];
    } else {
        [self activateIfPossible];
    }
}

- (void)restoreAllSourceAlphasAndCleanupStage:(GBPhysicsStageView *)stageToRemove
                                       bodies:(NSArray<GBTrackedBody *> *)bodies {
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    for (GBTrackedBody *tracked in bodies) {
        UIView *source = tracked.sourceIconView;
        if (source) {
            source.alpha = tracked.originalAlpha;
        }
    }
    [CATransaction commit];
    if (stageToRemove) {
        [stageToRemove removeFromSuperview];
    }
}

- (BOOL)activateIfPossible {
    if (_active) return YES;

    SBRootFolderView *rootView = [self activeRootFolderView];
    SBIconListView *pageListView = [self activeIconListViewWithRootFolderView:rootView];
    if (![self isSpringBoardReadyToActivateWithRootView:rootView listView:pageListView]) {
        return NO;
    }

    UIView *containerView = rootView ?: pageListView.superview ?: pageListView;
    if (!containerView) return NO;

    if (_stageView || _trackedBodies.count > 0) {
        [self restoreAllSourceAlphasAndCleanupStage:_stageView bodies:[_trackedBodies copy]];
        _stageView = nil;
        [_trackedBodies removeAllObjects];
    }

    SBIconListView *dockListView = nil;
    if (_config.include_dock) {
        dockListView = [self activeDockListViewWithRootFolderView:rootView];
    }

    NSMutableArray<NSDictionary *> *entries = [NSMutableArray array];
    for (SBIconView *iconView in [self iconViewsInListView:pageListView]) {
        if (iconView.hidden || iconView.alpha <= 0.01) continue;
        BOOL isWidget = [self isIconViewWidget:iconView];
        if (isWidget && !_config.include_widgets) continue;
        [entries addObject:@{
            @"view": iconView,
            @"widget": @(isWidget),
            @"dock": @NO,
        }];
    }
    if (dockListView && dockListView.window) {
        for (SBIconView *iconView in [self iconViewsInListView:dockListView]) {
            if (iconView.hidden || iconView.alpha <= 0.01) continue;
            [entries addObject:@{
                @"view": iconView,
                @"widget": @NO,
                @"dock": @YES,
            }];
        }
    }

    if (entries.count == 0) return NO;

    UIWindow *hostWin = containerView.window;
    CGRect stageBounds = hostWin
        ? [containerView convertRect:hostWin.bounds fromView:hostWin]
        : containerView.bounds;
    UIEdgeInsets safeInsets = hostWin ? hostWin.safeAreaInsets : containerView.safeAreaInsets;

    CGFloat displayCornerRadius = 0.0;
    UIScreen *screen = GBScreenForView(containerView);
    if ([screen respondsToSelector:@selector(_displayCornerRadius)]) {
        displayCornerRadius = [screen _displayCornerRadius];
    }

    CGFloat sbHeight = [self actualStatusBarHeightForView:containerView];
    CGFloat minX = safeInsets.left;
    CGFloat maxX = CGRectGetWidth(stageBounds) - safeInsets.right;
    CGFloat minY = (CGFloat)gb_physics_top_border_y(sbHeight, safeInsets.top, displayCornerRadius);
    CGFloat maxY = CGRectGetHeight(stageBounds);
    CGFloat bottomCornerRadius = displayCornerRadius;

    if (!_config.include_dock && rootView && [rootView respondsToSelector:@selector(dockView)] &&
        rootView.dockView && !rootView.dockView.hidden) {
        CGRect dockFrame = [rootView.dockView convertRect:rootView.dockView.bounds toView:containerView];
        CGFloat dockMinY = CGRectGetMinY(dockFrame) - stageBounds.origin.y;
        if (dockMinY > minY + 140.0 && (dockMinY - 2.0) < maxY) {
            maxY = dockMinY - 2.0;
            bottomCornerRadius = 0.0;
        }
    }
    CGFloat topCornerRadius = (minY <= 1.0) ? displayCornerRadius : 0.0;

    NSMutableArray<NSDictionary *> *preparedSprites = [NSMutableArray arrayWithCapacity:entries.count];
    for (NSDictionary *entry in entries) {
        SBIconView *iconView = entry[@"view"];
        BOOL isWidget = [entry[@"widget"] boolValue];
        BOOL isDock = [entry[@"dock"] boolValue];

        CGRect spriteFrame = CGRectZero;
        UIView *sprite = [self snapshotSpriteForIconView:iconView
                                                isWidget:isWidget
                                         inContainerView:containerView
                                                outFrame:&spriteFrame];
        if (!sprite) continue;
        CGRect stageSpriteFrame = CGRectOffset(spriteFrame, -stageBounds.origin.x, -stageBounds.origin.y);
        if (!CGRectIntersectsRect((CGRect){CGPointZero, stageBounds.size}, stageSpriteFrame)) {
            continue;
        }

        [preparedSprites addObject:@{
            @"view": iconView,
            @"sprite": sprite,
            @"frame": [NSValue valueWithCGRect:stageSpriteFrame],
            @"widget": @(isWidget),
            @"dock": @(isDock),
        }];
    }

    if (preparedSprites.count == 0) return NO;

    gb_world_init(&_world, (GBWorldBounds){minX, minY, maxX, maxY});
    gb_world_set_corner_radii(&_world, topCornerRadius, bottomCornerRadius);
    gb_world_set_material(&_world, _config.bounciness, _config.friction, _config.allow_rotation);
    gb_world_set_damping(&_world, _config.air_resistance);
    gb_world_set_gravity(&_world, 0.0, gb_gravity_accel_pts_per_sec2(_config.gravity_strength));

    memset(_renderLayers, 0, sizeof(_renderLayers));

    GBPhysicsStageView *stageView = [[GBPhysicsStageView alloc] initWithFrame:stageBounds];
    stageView.touchDelegate = self;

    [_trackedBodies removeAllObjects];
    [_touchTracks removeAllObjects];

    NSUInteger pageCount = 0;
    NSUInteger dockCount = 0;

    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    [containerView addSubview:stageView];
    for (NSDictionary *item in preparedSprites) {
        SBIconView *iconView = item[@"view"];
        UIView *sprite = item[@"sprite"];
        CGRect spriteFrame = [item[@"frame"] CGRectValue];
        BOOL isWidget = [item[@"widget"] boolValue];
        BOOL isDock = [item[@"dock"] boolValue];
        sprite.frame = spriteFrame;

        size_t idx = gb_world_add_body(&_world,
                                       (uintptr_t)(__bridge void *)iconView,
                                       CGRectGetMidX(spriteFrame),
                                       CGRectGetMidY(spriteFrame),
                                       spriteFrame.size.width * 0.49,
                                       spriteFrame.size.height * 0.49,
                                       isWidget,
                                       isDock);
        if (idx == SIZE_MAX) continue;

        [stageView addSubview:sprite];
        _renderLayers[idx] = sprite.layer;

        GBTrackedBody *tracked = [[GBTrackedBody alloc] init];
        tracked.spriteView = sprite;
        tracked.sourceIconView = iconView;
        tracked.originalAlpha = iconView.alpha;
        tracked.bodyIndex = idx;
        [_trackedBodies addObject:tracked];

        iconView.alpha = 0.0;

        if (isDock) dockCount++;
        else pageCount++;
    }
    [CATransaction commit];

    if (_trackedBodies.count == 0) {
        [stageView removeFromSuperview];
        return NO;
    }

    if (rootView && [rootView respondsToSelector:@selector(scrollView)] && rootView.scrollView) {
        _disabledScrollView = rootView.scrollView;
        _originalScrollEnabled = _disabledScrollView.scrollEnabled;
        _hasSavedScrollState = YES;
        _disabledScrollView.scrollEnabled = NO;
    }

    _stageView = stageView;
    _activeContainerView = containerView;
    [self cancelCompetingLongPressRecognizersInView:containerView];

    if (_config.explosion_force > 1.0) {
        gb_world_apply_scatter_impulse(&_world, _config.explosion_force);
    }

    _active = YES;
    _lastTimestamp = 0.0;
    _fpsWindowStart = 0.0;
    _fpsFrameCount = 0;
    [self applyStaticOrStartMotionGravity];
    [self startDisplayLink];
    [self rescheduleAutoResetTimer];
    [self showStatusHUDWithText:@"Graviboard On" inView:containerView];

    if (_config.impact_haptics) {
        if (!_impactGenerator) {
            _impactGenerator = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight];
        }
        [_impactGenerator prepare];
        [_impactGenerator impactOccurredWithIntensity:0.65];
    }

    [self logDiagnostic:@"Activated GPU stage (%lu page + %lu dock) stage=%@ minY=%.1f maxY=%.1f cornerR=%.1f in %@",
     (unsigned long)pageCount, (unsigned long)dockCount,
     NSStringFromCGRect(stageBounds), minY, maxY, bottomCornerRadius, NSStringFromClass(containerView.class)];
    return YES;
}

- (void)deactivateAnimated:(BOOL)animated {
    if (!_active && !_stageView && _trackedBodies.count == 0) return;

    UIView *hudParent = _activeContainerView;
    _active = NO;
    [self invalidateAutoResetTimer];
    [self stopDisplayLink];

    if (_monitoringGravity) {
        [_motionManager stopDeviceMotionUpdates];
        _monitoringGravity = NO;
    }

    gb_world_clear_grabs(&_world);
    gb_world_clear_fields(&_world);
    [_touchTracks removeAllObjects];
    memset(_renderLayers, 0, sizeof(_renderLayers));

    if (_hasSavedScrollState && _disabledScrollView) {
        _disabledScrollView.scrollEnabled = _originalScrollEnabled;
    }
    _disabledScrollView = nil;
    _hasSavedScrollState = NO;

    GBPhysicsStageView *stageToCleanup = _stageView;
    NSArray<GBTrackedBody *> *bodiesToReset = [_trackedBodies copy];

    if (!animated || bodiesToReset.count == 0 || !stageToCleanup) {
        _stageView = nil;
        [_trackedBodies removeAllObjects];
        [self restoreAllSourceAlphasAndCleanupStage:stageToCleanup bodies:bodiesToReset];
        _activeContainerView = nil;
        [self updateIdleShakeMonitorState];
        [self logDiagnostic:@"Deactivated immediately"];
        return;
    }

    stageToCleanup.userInteractionEnabled = NO;
    _stageView = nil;
    [_trackedBodies removeAllObjects];
    _activeContainerView = nil;
    [self updateIdleShakeMonitorState];
    [self showStatusHUDWithText:@"Graviboard Off" inView:hudParent];

    [UIView animateWithDuration:0.42
                          delay:0.0
         usingSpringWithDamping:0.82
          initialSpringVelocity:0.80
                        options:UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionBeginFromCurrentState
                     animations:^{
        for (GBTrackedBody *tracked in bodiesToReset) {
            tracked.spriteView.layer.affineTransform = CGAffineTransformIdentity;
        }
    }
                     completion:^(__unused BOOL finished) {
        [self restoreAllSourceAlphasAndCleanupStage:stageToCleanup bodies:bodiesToReset];
    }];

    [self logDiagnostic:@"Deactivated animated"];
}

#pragma mark - Display Link Loop

- (void)startDisplayLink {
    if (_displayLink) return;
    _displayLink = [CADisplayLink displayLinkWithTarget:self selector:@selector(stepDisplayLink:)];
    if (@available(iOS 15.0, *)) {
        _displayLink.preferredFrameRateRange = CAFrameRateRangeMake(60.0, 120.0, 120.0);
    }
    [_displayLink addToRunLoop:[NSRunLoop mainRunLoop] forMode:NSRunLoopCommonModes];
}

- (void)stopDisplayLink {
    if (_displayLink) {
        [_displayLink invalidate];
        _displayLink = nil;
    }
    _lastTimestamp = 0.0;
}

- (void)stepDisplayLink:(CADisplayLink *)link {
    if (!_active) {
        [self stopDisplayLink];
        return;
    }
    CFTimeInterval now = link.timestamp;
    if (_lastTimestamp <= 0.0) {
        _lastTimestamp = now;
        _fpsWindowStart = now;
        _fpsFrameCount = 0;
        return;
    }
    double dt = now - _lastTimestamp;
    _lastTimestamp = now;
    if (dt <= 0.0) return;

    if (_monitoringGravity && _motionManager.isDeviceMotionActive) {
        CMDeviceMotion *m = _motionManager.deviceMotion;
        if (m) {
            if (_config.gravity_mode == GBGravityModeTiltOnly) {
                [self applyDeviceGravityX:m.gravity.x y:m.gravity.y];
            } else {
                double ax = m.gravity.x + m.userAcceleration.x * 0.70;
                double ay = m.gravity.y + m.userAcceleration.y * 0.70;
                [self applyDeviceGravityX:ax y:ay];
            }

            if (_config.shake_to_toggle) {
                BOOL shook = gb_shake_detector_push_sample(
                    &_shakeDetector,
                    m.gravity.x + m.userAcceleration.x,
                    m.gravity.y + m.userAcceleration.y,
                    m.gravity.z + m.userAcceleration.z,
                    m.timestamp,
                    _config.shake_sensitivity);
                if (shook) {
                    [self toggle];
                    return;
                }
            }
        }
    }

    GBStepResult result = gb_world_step(&_world, dt);

    BOOL openedTransaction = NO;
    BOOL rotate = _config.allow_rotation;
    for (size_t i = 0; i < _world.body_count; i++) {
        CALayer *layer = _renderLayers[i];
        if (!layer) continue;
        double tx = 0.0, ty = 0.0, c = 1.0, s = 0.0;
        if (!gb_body_consume_render_pose(&_world.bodies[i], &tx, &ty, &c, &s)) {
            continue;
        }
        if (!openedTransaction) {
            [CATransaction begin];
            [CATransaction setDisableActions:YES];
            openedTransaction = YES;
        }
        layer.affineTransform = rotate
            ? CGAffineTransformMake(c, s, -s, c, tx, ty)
            : CGAffineTransformMakeTranslation(tx, ty);
    }
    if (openedTransaction) {
        [CATransaction commit];
    }

    if (_config.diagnostic_logging) {
        _fpsFrameCount++;
        if (_fpsFrameCount >= 120) {
            double elapsed = now - _fpsWindowStart;
            if (elapsed > 0.0) {
                [self logDiagnostic:@"Stage perf: %.1f FPS (avg %.2f ms)",
                 (double)_fpsFrameCount / elapsed, (elapsed * 1000.0) / (double)_fpsFrameCount];
            }
            _fpsWindowStart = now;
            _fpsFrameCount = 0;
        }
    }

    if (_config.impact_haptics && result.max_impact_speed > 520.0 &&
        (now - _lastHapticTimestamp) > 0.25) {
        _lastHapticTimestamp = now;
        CGFloat intensity = (CGFloat)fmin(1.0, (result.max_impact_speed - 450.0) / 1400.0);
        if (intensity > 0.15) {
            [_impactGenerator impactOccurredWithIntensity:intensity];
        }
    }
}

#pragma mark - GBPhysicsStageDelegate (Multi-Touch Grab, Attract, Repel, Blast, Off, Tap)

- (double)fieldStrengthForTouch:(UITouch *)touch {
    double forceScale = (touch.force > 0.0) ? (1.0 + touch.force * 0.45) : 1.0;
    double scale = _config.finger_force * forceScale;
    if (_config.touch_mode == GBTouchModeRepel) {
        return -5500.0 * scale;
    }
    if (_config.touch_mode == GBTouchModeAttract) {
        return 5000.0 * scale;
    }
    return 4500.0 * scale;
}

- (void)stageBeganTouch:(UITouch *)touch atPoint:(CGPoint)point {
    if (!_active) return;
    [self rescheduleAutoResetTimer];

    uintptr_t touchId = (uintptr_t)(__bridge void *)touch;
    CFTimeInterval now = CACurrentMediaTime();

    GBTouchTrack *track = [[GBTouchTrack alloc] init];
    track.touchId = touchId;
    track.startPoint = point;
    track.lastPoint = point;
    track.startTime = now;
    track.lastTime = now;
    track.grabbedBodyIndex = NSNotFound;

    if (_config.touch_mode == GBTouchModeTapBlast) {
        double forceScale = (touch.force > 0.0) ? (1.0 + touch.force * 0.35) : 1.0;
        gb_world_apply_blast_at(&_world, point.x, point.y, 850.0 * _config.finger_force * forceScale);
        if (_config.impact_haptics) {
            [_impactGenerator impactOccurredWithIntensity:0.55];
        }
    } else if (_config.touch_mode == GBTouchModeGrab || _config.touch_mode == GBTouchModeOff) {
        size_t hit = gb_world_hit_test(&_world, point.x, point.y);
        if (hit != SIZE_MAX) {
            if (_config.touch_mode == GBTouchModeGrab) {
                track.isGrabbing = gb_world_begin_grab_touch(&_world, touchId, hit, point.x, point.y);
            }
            track.grabbedBodyIndex = hit;
        } else if (_config.touch_mode == GBTouchModeGrab && _config.finger_gravity) {
            gb_world_set_field_touch(&_world, touchId, true, point.x, point.y,
                                     [self fieldStrengthForTouch:touch], 44.0);
        }
    } else {
        gb_world_set_field_touch(&_world, touchId, true, point.x, point.y,
                                 [self fieldStrengthForTouch:touch], 44.0);
    }

    _touchTracks[@(touchId)] = track;
}

- (void)stageMovedTouch:(UITouch *)touch atPoint:(CGPoint)point {
    if (!_active) return;
    uintptr_t touchId = (uintptr_t)(__bridge void *)touch;
    GBTouchTrack *track = _touchTracks[@(touchId)];
    if (!track) return;

    CFTimeInterval now = CACurrentMediaTime();
    double dt = (now > track.lastTime) ? (now - track.lastTime) : (1.0 / 60.0);
    CGFloat travel = hypot(point.x - track.startPoint.x, point.y - track.startPoint.y);
    if (travel > track.maxTravel) track.maxTravel = travel;
    track.lastPoint = point;
    track.lastTime = now;

    if (track.isGrabbing) {
        gb_world_move_grab_touch(&_world, touchId, point.x, point.y, dt);
    } else if (_config.touch_mode == GBTouchModeAttract || _config.touch_mode == GBTouchModeRepel ||
               (_config.touch_mode == GBTouchModeGrab && _config.finger_gravity)) {
        gb_world_set_field_touch(&_world, touchId, true, point.x, point.y,
                                 [self fieldStrengthForTouch:touch], 44.0);
    }
}

- (void)stageEndedTouch:(UITouch *)touch atPoint:(CGPoint)point cancelled:(BOOL)cancelled {
    uintptr_t touchId = (uintptr_t)(__bridge void *)touch;
    GBTouchTrack *track = _touchTracks[@(touchId)];
    [_touchTracks removeObjectForKey:@(touchId)];

    if (!track) {
        gb_world_end_grab_touch(&_world, touchId);
        gb_world_set_field_touch(&_world, touchId, false, 0.0, 0.0, 0.0, 44.0);
        return;
    }

    CFTimeInterval now = CACurrentMediaTime();
    CGFloat travel = hypot(point.x - track.startPoint.x, point.y - track.startPoint.y);
    if (travel > track.maxTravel) track.maxTravel = travel;

    if (track.isGrabbing) {
        gb_world_end_grab_touch(&_world, touchId);
    }
    gb_world_set_field_touch(&_world, touchId, false, 0.0, 0.0, 0.0, 44.0);

    if (!cancelled && _active &&
        (_config.touch_mode == GBTouchModeGrab || _config.touch_mode == GBTouchModeOff) &&
        track.grabbedBodyIndex != NSNotFound &&
        track.grabbedBodyIndex < _world.body_count &&
        track.maxTravel < 10.0 && (now - track.startTime) < 0.22) {
        SBIconView *iconView = nil;
        for (GBTrackedBody *tracked in _trackedBodies) {
            if (tracked.bodyIndex == track.grabbedBodyIndex) {
                iconView = (SBIconView *)tracked.sourceIconView;
                break;
            }
        }
        if (iconView) {
            if (_config.allow_app_launch) {
                id delegate = [iconView respondsToSelector:@selector(delegate)] ? iconView.delegate : nil;
                [self deactivateAnimated:NO];
                if (delegate && [delegate respondsToSelector:@selector(iconTapped:)]) {
                    [delegate iconTapped:iconView];
                }
            } else if (_config.touch_mode == GBTouchModeGrab) {
                gb_world_nudge_body(&_world, track.grabbedBodyIndex, 0.0, -420.0,
                                    (track.grabbedBodyIndex % 2 == 0) ? 4.5 : -4.5);
            }
        }
    }
}

- (BOOL)handleTapOnIconView:(UIView *)iconView gesture:(UIGestureRecognizer *)gesture {
    if (!_active) return NO;
    if (_config.allow_app_launch) {
        if (gesture.state == UIGestureRecognizerStateEnded ||
            gesture.state == UIGestureRecognizerStateRecognized) {
            [self deactivateAnimated:NO];
        }
        return NO;
    }

    if (gesture.state == UIGestureRecognizerStateEnded ||
        gesture.state == UIGestureRecognizerStateRecognized) {
        for (GBTrackedBody *tracked in _trackedBodies) {
            if (tracked.sourceIconView == iconView) {
                gb_world_nudge_body(&_world, tracked.bodyIndex, 0.0, -420.0,
                                    (tracked.bodyIndex % 2 == 0) ? 4.5 : -4.5);
                break;
            }
        }
    }
    return YES;
}

#pragma mark - UIGestureRecognizerDelegate

- (BOOL)isStatusBarGestureRecognizer:(UIGestureRecognizer *)recognizer {
    for (UIView *key in _statusBarRecognizers) {
        if ([_statusBarRecognizers objectForKey:key] == recognizer) return YES;
    }
    return NO;
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer
       shouldReceiveTouch:(UITouch *)touch {
    if ([self isStatusBarGestureRecognizer:gestureRecognizer]) {
        UIView *host = gestureRecognizer.view;
        if (!host || ![self isStatusBarTriggerEnabledForView:host]) return NO;
        if (![self isHomeScreenCurrentlyFrontmost]) return NO;
        if (!_active) {
            SBRootFolderView *rootView = [self activeRootFolderView];
            SBIconListView *listView = [self activeIconListViewWithRootFolderView:rootView];
            if (![self isSpringBoardReadyToActivateWithRootView:rootView listView:listView]) {
                return NO;
            }
        }
        CGPoint pt = [touch locationInView:host];
        return pt.y >= 0.0 && pt.y <= [self statusBarBandHeightForView:host];
    }

    UIView *host = gestureRecognizer.view;
    if (host) {
        CGPoint pt = [touch locationInView:host];
        CGFloat bandHeight = [self statusBarBandHeightForView:host];
        if (pt.y <= bandHeight) {
            return NO;
        }
    }

    if (_active && _stageView) {
        CGPoint pt = [touch locationInView:_stageView];
        if (gb_world_hit_test(&_world, pt.x, pt.y) != SIZE_MAX) {
            return NO;
        }
        return YES;
    }

    if (touch.view) {
        Class iconViewClass = NSClassFromString(@"SBIconView");
        Class dockViewClass = NSClassFromString(@"SBDockView");
        UIView *cursor = touch.view;
        while (cursor) {
            NSString *clsName = NSStringFromClass(cursor.class);
            if ((iconViewClass && [cursor isKindOfClass:iconViewClass]) ||
                (dockViewClass && [cursor isKindOfClass:dockViewClass]) ||
                [cursor isKindOfClass:[UIPageControl class]] ||
                [cursor isKindOfClass:[UIControl class]] ||
                [clsName containsString:@"SearchPill"] ||
                [clsName containsString:@"SearchButton"]) {
                return NO;
            }
            cursor = cursor.superview;
        }
    }
    return YES;
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer
shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)other {
    (void)gestureRecognizer;
    (void)other;
    return YES;
}

@end
