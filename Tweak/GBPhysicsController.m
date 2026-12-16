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
@property (nonatomic) BOOL isSynthetic;
@property (nonatomic, copy) NSString *bundleIdentifier;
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
@property (nonatomic) BOOL isFieldActive;
@property (nonatomic) NSUInteger grabbedBodyIndex;
@property (nonatomic) CGFloat lastForce;
@property (nonatomic) CGFloat maxForce;
@property (nonatomic) CGFloat majorRadius;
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
    NSString *clsName = NSStringFromClass(gestureRecognizer.class);
    if ([gestureRecognizer isKindOfClass:[UIScreenEdgePanGestureRecognizer class]] ||
        [clsName containsString:@"SystemGesture"]) {
        return [super gestureRecognizerShouldBegin:gestureRecognizer];
    }
    return NO;
}

@end

typedef NS_ENUM(NSInteger, GBGravitySurfaceMode) {
    GBGravitySurfaceNone = 0,
    GBGravitySurfaceHomeScreen = 1,
    GBGravitySurfaceAppLibraryPods = 2,
    GBGravitySurfaceAppLibraryFolder = 3,
};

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
    NSHashTable<UIViewController *> *_trackedLibraryViewControllers;
    NSHashTable<UIView *> *_trackedLibraryPodFolderViews;
    NSHashTable<UIWindow *> *_trackedStatusBarWindows;
    NSMapTable<UIView *, UITapGestureRecognizer *> *_wallpaperTapRecognizers;
    NSMapTable<UIView *, UIGestureRecognizer *> *_wallpaperPressRecognizers;
    NSMapTable<UIView *, UIGestureRecognizer *> *_statusBarRecognizers;

    BOOL _libraryVisible;
    BOOL _activeInLibrary;
    __weak UIView *_activeContainerView;
    NSMutableArray<UIScrollView *> *_disabledScrollViews;
    NSMutableArray<NSNumber *> *_originalScrollStates;

    NSMutableArray<GBTrackedBody *> *_trackedBodies;
    NSMutableArray<UIView *> *_extraHiddenViews;
    NSMutableArray<NSNumber *> *_extraHiddenAlphas;
    NSMutableArray<UIView *> *_fadedLibraryViews;
    NSMutableArray<NSNumber *> *_fadedLibraryAlphas;
    __weak UIView *_fadedContainerView;
    UIColor *_savedContainerBackgroundColor;
    BOOL _hadSavedContainerBackgroundColor;
    NSUInteger _stageGeneration;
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
        _trackedLibraryViewControllers = [NSHashTable weakObjectsHashTable];
        _trackedLibraryPodFolderViews = [NSHashTable weakObjectsHashTable];
        _trackedStatusBarWindows = [NSHashTable weakObjectsHashTable];
        _wallpaperTapRecognizers = [NSMapTable weakToStrongObjectsMapTable];
        _wallpaperPressRecognizers = [NSMapTable weakToStrongObjectsMapTable];
        _statusBarRecognizers = [NSMapTable weakToStrongObjectsMapTable];
        _disabledScrollViews = [NSMutableArray array];
        _originalScrollStates = [NSMutableArray array];
        _trackedBodies = [NSMutableArray array];
        _extraHiddenViews = [NSMutableArray array];
        _extraHiddenAlphas = [NSMutableArray array];
        _fadedLibraryViews = [NSMutableArray array];
        _fadedLibraryAlphas = [NSMutableArray array];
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
    cfg.folder_mini_icons = GBReadBoolPref(GBKeyFolderMiniIcons, cfg.folder_mini_icons);
    cfg.include_app_library = GBReadBoolPref(GBKeyIncludeAppLibrary, cfg.include_app_library);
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

    if (_active && _activeInLibrary && !_config.include_app_library) {
        [self deactivateAnimated:YES];
        return;
    }

    if (_active) {
        [self applyStaticOrStartMotionGravity];
        [self rescheduleAutoResetTimer];
    } else {
        [self updateIdleShakeMonitorState];
        if (_config.always_active && self.isHomeScreenVisible) {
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
    [self ensureRecognizersForHostView:rootFolderView includeStatusBarFallback:YES];
    [self discoverAndAttachStatusBarWindows];
}

- (SBHLibraryViewController *)owningLibraryViewControllerForView:(UIView *)view {
    Class libraryVCClass = NSClassFromString(@"SBHLibraryViewController");
    if (!libraryVCClass) return nil;
    UIResponder *cursor = view;
    while (cursor) {
        if ([cursor isKindOfClass:libraryVCClass]) {
            return (SBHLibraryViewController *)cursor;
        }
        cursor = cursor.nextResponder;
    }
    return nil;
}

- (void)registerLibraryPodFolderView:(SBHLibraryPodFolderView *)podFolderView {
    if (!podFolderView) return;
    [_trackedLibraryPodFolderViews addObject:podFolderView];
    SBHLibraryViewController *owningVC = [self owningLibraryViewControllerForView:podFolderView];
    if (owningVC) {
        [_trackedLibraryViewControllers addObject:owningVC];
    }
    [self ensureRecognizersForHostView:podFolderView includeStatusBarFallback:NO];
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

- (BOOL)isHomeScreenVisible {
    if (_homeScreenVisible) return YES;
    if (_config.include_app_library && (_libraryVisible || [self visibleLibraryViewController] != nil)) {
        return YES;
    }
    return NO;
}

- (BOOL)isView:(UIView *)view descendantOfView:(UIView *)ancestor {
    UIView *cursor = view;
    while (cursor) {
        if (cursor == ancestor) return YES;
        cursor = cursor.superview;
    }
    return NO;
}

- (UIView *)findSubviewInView:(UIView *)root matchingBlock:(BOOL (^)(UIView *view))predicate {
    if (!root || !predicate) return nil;
    NSMutableArray<UIView *> *queue = [NSMutableArray arrayWithObject:root];
    NSUInteger index = 0;
    while (index < queue.count) {
        UIView *current = queue[index++];
        if (current != root && predicate(current)) {
            return current;
        }
        [queue addObjectsFromArray:current.subviews];
    }
    return nil;
}

- (BOOL)isLibraryViewControllerOnScreen:(SBHLibraryViewController *)libVC {
    if (!libVC || !libVC.isViewLoaded) return NO;
    UIView *view = libVC.view;
    UIWindow *win = view.window;
    if (!view || !win || view.hidden || view.alpha <= 0.01 || win.hidden || win.alpha <= 0.01) {
        return NO;
    }
    CGRect frameInWin = [view convertRect:view.bounds toView:win];
    CGRect visibleRect = CGRectIntersection(frameInWin, win.bounds);
    if (CGRectIsEmpty(visibleRect)) return NO;
    CGFloat winWidth = CGRectGetWidth(win.bounds);
    if (winWidth <= 1.0) return NO;
    if (CGRectGetWidth(visibleRect) < winWidth * 0.65) return NO;
    CGPoint winCenter = CGPointMake(CGRectGetMidX(win.bounds), CGRectGetMidY(win.bounds));
    return CGRectContainsPoint(visibleRect, winCenter);
}

- (void)collectLibraryCandidate:(id)candidate
                         ofClass:(Class)libraryVCClass
                       intoArray:(NSMutableArray<SBHLibraryViewController *> *)candidates {
    if (!candidate || !libraryVCClass) return;
    if ([candidate isKindOfClass:libraryVCClass]) {
        if (![candidates containsObject:candidate]) {
            [candidates addObject:candidate];
        }
        return;
    }
    if ([candidate isKindOfClass:[UIViewController class]]) {
        UIViewController *vc = (UIViewController *)candidate;
        for (UIViewController *child in vc.childViewControllers) {
            if ([child isKindOfClass:libraryVCClass] &&
                ![candidates containsObject:(SBHLibraryViewController *)child]) {
                [candidates addObject:(SBHLibraryViewController *)child];
            }
        }
    }
}

- (SBHLibraryViewController *)visibleLibraryViewController {
    if (!_config.include_app_library) return nil;
    Class libraryVCClass = NSClassFromString(@"SBHLibraryViewController");
    if (!libraryVCClass) return nil;

    NSMutableArray<SBHLibraryViewController *> *candidates = [NSMutableArray array];
    for (UIViewController *vc in _trackedLibraryViewControllers) {
        [self collectLibraryCandidate:vc ofClass:libraryVCClass intoArray:candidates];
    }

    SBRootFolderController *rfc = [self activeRootFolderController];
    if (rfc && [rfc respondsToSelector:@selector(trailingCustomViewController)]) {
        [self collectLibraryCandidate:rfc.trailingCustomViewController
                              ofClass:libraryVCClass
                            intoArray:candidates];
    }

    SBHIconManager *iconManager = [self activeIconManager];
    if (iconManager) {
        if ([iconManager respondsToSelector:@selector(overlayLibraryViewController)]) {
            [self collectLibraryCandidate:iconManager.overlayLibraryViewController
                                  ofClass:libraryVCClass
                                intoArray:candidates];
        }
        if ([iconManager respondsToSelector:@selector(libraryViewController)]) {
            [self collectLibraryCandidate:iconManager.libraryViewController
                                  ofClass:libraryVCClass
                                intoArray:candidates];
        }
    }

    SBIconController *iconController = GBSharedSpringBoardSingleton(NSClassFromString(@"SBIconController"));
    if (iconController) {
        if ([iconController respondsToSelector:@selector(overlayLibraryViewController)]) {
            [self collectLibraryCandidate:iconController.overlayLibraryViewController
                                  ofClass:libraryVCClass
                                intoArray:candidates];
        }
        if ([iconController respondsToSelector:@selector(libraryViewController)]) {
            [self collectLibraryCandidate:iconController.libraryViewController
                                  ofClass:libraryVCClass
                                intoArray:candidates];
        }
    }

    SBWindowScene *sbScene = [self activeSpringBoardWindowScene];
    if (sbScene && [sbScene respondsToSelector:@selector(homeScreenController)]) {
        SBHomeScreenController *hsCtrl = sbScene.homeScreenController;
        if (hsCtrl) {
            if ([hsCtrl respondsToSelector:@selector(overlayLibraryViewController)]) {
                [self collectLibraryCandidate:hsCtrl.overlayLibraryViewController
                                      ofClass:libraryVCClass
                                    intoArray:candidates];
            }
            if ([hsCtrl respondsToSelector:@selector(libraryViewController)]) {
                [self collectLibraryCandidate:hsCtrl.libraryViewController
                                      ofClass:libraryVCClass
                                    intoArray:candidates];
            }
        }
    }

    for (UIView *podView in _trackedLibraryPodFolderViews) {
        SBHLibraryViewController *owning = [self owningLibraryViewControllerForView:podView];
        [self collectLibraryCandidate:owning ofClass:libraryVCClass intoArray:candidates];
    }

    for (SBHLibraryViewController *libVC in candidates) {
        if ([self isLibraryViewControllerOnScreen:libVC]) {
            [_trackedLibraryViewControllers addObject:libVC];
            SBHLibraryPodFolderView *podView = [self podFolderViewForLibraryViewController:libVC];
            if (podView) {
                [self ensureRecognizersForHostView:podView includeStatusBarFallback:NO];
            } else if (libVC.isViewLoaded) {
                [self ensureRecognizersForHostView:libVC.view includeStatusBarFallback:NO];
            }
            return libVC;
        }
    }
    return nil;
}

- (SBHLibraryPodFolderView *)podFolderViewForLibraryViewController:(SBHLibraryViewController *)libVC {
    if (!libVC) return nil;
    Class podFolderViewClass = NSClassFromString(@"SBHLibraryPodFolderView");

    if ([libVC respondsToSelector:@selector(podFolderViewController)]) {
        SBHLibraryPodFolderController *podCtrl = libVC.podFolderViewController;
        if (podCtrl && [podCtrl respondsToSelector:@selector(folderView)]) {
            SBFolderView *fv = podCtrl.folderView;
            if (fv && (!podFolderViewClass || [fv isKindOfClass:podFolderViewClass])) {
                return (SBHLibraryPodFolderView *)fv;
            }
        }
    }

    Class podCtrlClass = NSClassFromString(@"SBHLibraryPodFolderController");
    if (podCtrlClass) {
        for (UIViewController *child in libVC.childViewControllers) {
            if ([child isKindOfClass:podCtrlClass] && [child respondsToSelector:@selector(folderView)]) {
                SBFolderView *fv = ((SBFolderController *)child).folderView;
                if (fv) return (SBHLibraryPodFolderView *)fv;
            }
        }
    }

    if (libVC.isViewLoaded) {
        for (UIView *tracked in _trackedLibraryPodFolderViews) {
            if (tracked.window && [self isView:tracked descendantOfView:libVC.view]) {
                return (SBHLibraryPodFolderView *)tracked;
            }
        }
        if (podFolderViewClass) {
            UIView *found = [self findSubviewInView:libVC.view matchingBlock:^BOOL(UIView *view) {
                return [view isKindOfClass:podFolderViewClass] && !view.hidden && view.alpha > 0.01;
            }];
            if (found) return (SBHLibraryPodFolderView *)found;
        }
    }
    return nil;
}

- (SBFolderView *)expandedCategoryFolderViewForLibraryViewController:(SBHLibraryViewController *)libVC {
    if (!libVC) return nil;
    SBHLibraryPodFolderView *mainPodView = [self podFolderViewForLibraryViewController:libVC];

    if ([libVC respondsToSelector:@selector(podFolderViewController)]) {
        SBHLibraryPodFolderController *podCtrl = libVC.podFolderViewController;
        if (podCtrl && [podCtrl respondsToSelector:@selector(innerFolderController)]) {
            SBFolderController *inner = podCtrl.innerFolderController;
            if (inner && [inner respondsToSelector:@selector(folderView)]) {
                SBFolderView *fv = inner.folderView;
                if (fv && fv != mainPodView && fv.window && !fv.hidden && fv.alpha > 0.01) {
                    return fv;
                }
            }
        }
    }

    if (!libVC.isViewLoaded) return nil;
    Class catFolderClass = NSClassFromString(@"SBHLibraryPodCategoryFolderView");
    if (catFolderClass) {
        UIView *found = [self findSubviewInView:libVC.view matchingBlock:^BOOL(UIView *view) {
            return [view isKindOfClass:catFolderClass] && !view.hidden && view.alpha > 0.01 && view.window != nil;
        }];
        if (found) return (SBFolderView *)found;
    }

    Class folderViewClass = NSClassFromString(@"SBFolderView");
    if (folderViewClass) {
        UIView *found = [self findSubviewInView:libVC.view matchingBlock:^BOOL(UIView *view) {
            return view != mainPodView && [view isKindOfClass:folderViewClass] &&
                   !view.hidden && view.alpha > 0.01 && view.window != nil;
        }];
        if (found) return (SBFolderView *)found;
    }
    return nil;
}

- (BOOL)isLibrarySearchActive:(SBHLibraryViewController *)libVC {
    if (!libVC) return NO;
    if ([libVC respondsToSelector:@selector(isPresentingSearch)] && libVC.isPresentingSearch) {
        return YES;
    }
    if ([libVC respondsToSelector:@selector(containerViewController)]) {
        SBHLibrarySearchController *sc = libVC.containerViewController;
        if (sc && [sc respondsToSelector:@selector(isActive)] && sc.isActive) return YES;
    }
    if ([libVC respondsToSelector:@selector(searchController)]) {
        SBHLibrarySearchController *sc = libVC.searchController;
        if (sc && [sc respondsToSelector:@selector(isActive)] && sc.isActive) return YES;
    }
    if (libVC.isViewLoaded) {
        UIView *responder = [self findSubviewInView:libVC.view matchingBlock:^BOOL(UIView *view) {
            return ([view isKindOfClass:[UITextField class]] || [view isKindOfClass:[UISearchBar class]]) &&
                   view.isFirstResponder;
        }];
        if (responder) return YES;
    }
    return NO;
}

- (BOOL)isLibraryPresentingFolder:(SBHLibraryViewController *)libVC {
    if (!libVC) return NO;
    if ([libVC respondsToSelector:@selector(isPresentingFolder)] && libVC.isPresentingFolder) {
        return YES;
    }
    return [self expandedCategoryFolderViewForLibraryViewController:libVC] != nil;
}

- (BOOL)isHomeScreenCurrentlyFrontmost {
    if ([self isDeviceLockedOrCoverSheetVisible]) return NO;

    SBHLibraryViewController *libVC = [self visibleLibraryViewController];
    if (libVC) {
        UIWindow *libWin = libVC.view.window;
        if (libWin && [libWin respondsToSelector:@selector(_sbWindowScene)]) {
            SBWindowScene *sbScene = [libWin _sbWindowScene];
            if (sbScene && [sbScene respondsToSelector:@selector(switcherController)]) {
                SBSwitcherController *switcher = sbScene.switcherController;
                if (switcher && [switcher respondsToSelector:@selector(unlockedEnvironmentMode)]) {
                    return switcher.unlockedEnvironmentMode == 1;
                }
            }
        }
        return YES;
    }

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

- (void)scheduleAlwaysActiveCheckAfterDelay:(NSTimeInterval)delay {
    if (!_config.enabled || !_config.always_active || _active) return;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        if (self.isHomeScreenVisible && self->_config.enabled &&
            self->_config.always_active && !self->_active) {
            [self activateIfPossible];
        }
    });
}

- (void)noteHomeScreenAppeared:(SBRootFolderController *)controller {
    (void)controller;
    _homeScreenVisible = YES;
    [self discoverAndAttachStatusBarWindows];
    [self updateIdleShakeMonitorState];
    [self scheduleAlwaysActiveCheckAfterDelay:0.15];
}

- (void)noteHomeScreenDisappeared {
    _homeScreenVisible = NO;
    _libraryVisible = NO;
    if (_active) {
        [self deactivateAnimated:NO];
    }
    [self stopMotionSensors];
}

- (void)noteLibraryViewLoaded:(SBHLibraryViewController *)controller {
    if (!controller) return;
    [_trackedLibraryViewControllers addObject:controller];
    SBHLibraryPodFolderView *podView = [self podFolderViewForLibraryViewController:controller];
    if (podView) {
        [_trackedLibraryPodFolderViews addObject:podView];
        [self ensureRecognizersForHostView:podView includeStatusBarFallback:NO];
    } else if (controller.isViewLoaded) {
        [self ensureRecognizersForHostView:controller.view includeStatusBarFallback:NO];
    }
}

- (void)noteLibraryViewAppeared:(SBHLibraryViewController *)controller {
    if (controller) {
        [_trackedLibraryViewControllers addObject:controller];
        [self noteLibraryViewLoaded:controller];
    }
    _libraryVisible = YES;
    [self discoverAndAttachStatusBarWindows];
    [self updateIdleShakeMonitorState];
    [self scheduleAlwaysActiveCheckAfterDelay:0.15];
}

- (void)noteLibraryViewDisappeared:(SBHLibraryViewController *)controller {
    (void)controller;
    _libraryVisible = NO;
    if (_active && _activeInLibrary) {
        [self deactivateAnimated:NO];
    }
    [self updateIdleShakeMonitorState];
}

- (void)noteRootFolderPageDidChange {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        SBHLibraryViewController *libVC = [self visibleLibraryViewController];
        self->_libraryVisible = (libVC != nil);
        [self updateIdleShakeMonitorState];
        [self scheduleAlwaysActiveCheckAfterDelay:0.05];
    });
}

- (void)noteCoverSheetDismissed {
    if (![self isHomeScreenCurrentlyFrontmost]) return;
    if ([self visibleLibraryViewController] != nil) {
        _libraryVisible = YES;
    } else {
        _homeScreenVisible = YES;
    }
    [self discoverAndAttachStatusBarWindows];
    [self updateIdleShakeMonitorState];
    [self scheduleAlwaysActiveCheckAfterDelay:0.15];
}

- (void)noteScreenLockedOrBlanked {
    if ([self isDeviceLockedOrCoverSheetVisible]) {
        _homeScreenVisible = NO;
        _libraryVisible = NO;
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
        [self ensureRecognizersForHostView:rootView includeStatusBarFallback:YES];
    }
    for (UIView *podView in _trackedLibraryPodFolderViews) {
        [self ensureRecognizersForHostView:podView includeStatusBarFallback:NO];
    }
    for (UIViewController *vc in _trackedLibraryViewControllers) {
        if (!vc.isViewLoaded) continue;
        SBHLibraryPodFolderView *podView = [self podFolderViewForLibraryViewController:(SBHLibraryViewController *)vc];
        if (podView) {
            [self ensureRecognizersForHostView:podView includeStatusBarFallback:NO];
        } else {
            [self ensureRecognizersForHostView:vc.view includeStatusBarFallback:NO];
        }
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
    if (!_active && [self currentActivatableSurfaceMode] == GBGravitySurfaceNone) {
        return NO;
    }
    return point.y >= 0.0 && point.y <= [self statusBarBandHeightForView:window];
}

- (void)ensureRecognizersForHostView:(UIView *)hostView includeStatusBarFallback:(BOOL)includeStatusBar {
    if (!hostView) return;

    // 1. Wallpaper multi-tap
    UITapGestureRecognizer *tap = [_wallpaperTapRecognizers objectForKey:hostView];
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
            [hostView addGestureRecognizer:tap];
            [_wallpaperTapRecognizers setObject:tap forKey:hostView];
        }
        tap.numberOfTapsRequired = (_config.wallpaper_tap_trigger == GBWallpaperTapTriple) ? 3 : 2;
        tap.enabled = YES;
    }

    // 2. Status bar trigger (fallback on root folder view; primary attaches on SBStatusBarWindow)
    if (includeStatusBar) {
        [self ensureStatusBarRecognizerForHostView:hostView];
    }

    // 3. Wallpaper press (3D Touch or Haptic Touch)
    UIGestureRecognizer *existingPress = [_wallpaperPressRecognizers objectForKey:hostView];
    BOOL supports3DTouch = GBDeviceSupports3DTouchForView(hostView);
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
        [hostView removeGestureRecognizer:existingPress];
        [_wallpaperPressRecognizers removeObjectForKey:hostView];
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
        [hostView addGestureRecognizer:existingPress];
        [_wallpaperPressRecognizers setObject:existingPress forKey:hostView];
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
        self.isHomeScreenVisible && ![self isDeviceLockedOrCoverSheetVisible] &&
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

- (BOOL)isScrollViewActivelyScrolling:(UIScrollView *)sv {
    if (!sv) return NO;
    return sv.isDragging || sv.isDecelerating || sv.isTracking;
}

- (BOOL)isLibraryReadyToActivate:(SBHLibraryViewController *)libVC {
    if (!_config.enabled || !_config.include_app_library || !libVC) return NO;
    if ([self isDeviceLockedOrCoverSheetVisible]) return NO;
    if (![self isLibraryViewControllerOnScreen:libVC]) return NO;
    if ([self isLibrarySearchActive:libVC]) return NO;

    SBRootFolderView *rootView = [self activeRootFolderView];
    if (rootView) {
        if ([rootView respondsToSelector:@selector(isEditing)] && rootView.isEditing) return NO;
        if ([rootView respondsToSelector:@selector(isScrolling)] && rootView.isScrolling) return NO;
    }

    SBHIconManager *iconManager = [self activeIconManager];
    if (iconManager) {
        if ([iconManager respondsToSelector:@selector(isEditing)] && iconManager.isEditing) return NO;
        if ([iconManager respondsToSelector:@selector(isOverlayTodayViewVisible)] &&
            iconManager.isOverlayTodayViewVisible) return NO;
        if ([iconManager respondsToSelector:@selector(isTodayViewEffectivelyVisible)] &&
            [iconManager isTodayViewEffectivelyVisible]) return NO;
    }

    SBRootFolderController *rfc = [self activeRootFolderController];
    if (rfc) {
        if ([rfc respondsToSelector:@selector(isPageManagementUIVisible)] &&
            rfc.isPageManagementUIVisible) return NO;
        if ([rfc respondsToSelector:@selector(isAnySearchVisibleOrTransitioning)] &&
            rfc.isAnySearchVisibleOrTransitioning) return NO;
    }

    SBHLibraryPodFolderView *podView = [self podFolderViewForLibraryViewController:libVC];
    if (podView) {
        if ([podView respondsToSelector:@selector(isEditing)] && podView.isEditing) return NO;
        if ([podView respondsToSelector:@selector(isScrolling)] && podView.isScrolling) return NO;
        if ([podView respondsToSelector:@selector(podScrollView)] &&
            [self isScrollViewActivelyScrolling:podView.podScrollView]) return NO;
        if ([podView respondsToSelector:@selector(scrollView)] &&
            [self isScrollViewActivelyScrolling:podView.scrollView]) return NO;
    }

    SBFolderView *expandedFolder = [self expandedCategoryFolderViewForLibraryViewController:libVC];
    if (expandedFolder) {
        if ([expandedFolder respondsToSelector:@selector(isEditing)] && expandedFolder.isEditing) return NO;
        if ([expandedFolder respondsToSelector:@selector(isScrolling)] && expandedFolder.isScrolling) return NO;
        if ([expandedFolder respondsToSelector:@selector(scrollView)] &&
            [self isScrollViewActivelyScrolling:expandedFolder.scrollView]) return NO;
    }

    return YES;
}

- (GBGravitySurfaceMode)currentActivatableSurfaceMode {
    if (!_config.enabled || [self isDeviceLockedOrCoverSheetVisible]) {
        return GBGravitySurfaceNone;
    }

    SBHLibraryViewController *libVC = [self visibleLibraryViewController];
    if (libVC) {
        if (![self isLibraryReadyToActivate:libVC]) {
            return GBGravitySurfaceNone;
        }
        return [self isLibraryPresentingFolder:libVC]
            ? GBGravitySurfaceAppLibraryFolder
            : GBGravitySurfaceAppLibraryPods;
    }

    SBRootFolderView *rootView = [self activeRootFolderView];
    SBIconListView *pageListView = [self activeIconListViewWithRootFolderView:rootView];
    if ([self isSpringBoardReadyToActivateWithRootView:rootView listView:pageListView]) {
        return GBGravitySurfaceHomeScreen;
    }
    return GBGravitySurfaceNone;
}

- (void)disableScrollViewWhileActive:(UIScrollView *)scrollView {
    if (!scrollView) return;
    for (UIScrollView *existing in _disabledScrollViews) {
        if (existing == scrollView) return;
    }
    [_disabledScrollViews addObject:scrollView];
    [_originalScrollStates addObject:@(scrollView.scrollEnabled)];
    scrollView.scrollEnabled = NO;
}

- (void)restoreDisabledScrollViews {
    NSUInteger count = MIN(_disabledScrollViews.count, _originalScrollStates.count);
    for (NSUInteger i = 0; i < count; i++) {
        _disabledScrollViews[i].scrollEnabled = [_originalScrollStates[i] boolValue];
    }
    [_disabledScrollViews removeAllObjects];
    [_originalScrollStates removeAllObjects];
}

- (NSArray<SBIconListView *> *)collectIconListViewsInFolderView:(SBFolderView *)folderView {
    if (!folderView) return @[];
    NSMutableArray<SBIconListView *> *lists = [NSMutableArray array];
    if ([folderView respondsToSelector:@selector(currentIconListView)] && folderView.currentIconListView) {
        [lists addObject:folderView.currentIconListView];
    }
    if ([folderView respondsToSelector:@selector(iconListViews)]) {
        for (SBIconListView *lv in folderView.iconListViews) {
            if (lv && ![lists containsObject:lv]) {
                [lists addObject:lv];
            }
        }
    }
    if (lists.count == 0) {
        Class listClass = NSClassFromString(@"SBIconListView");
        if (listClass) {
            NSMutableArray<UIView *> *queue = [NSMutableArray arrayWithObject:folderView];
            NSUInteger idx = 0;
            while (idx < queue.count) {
                UIView *curr = queue[idx++];
                if (curr != folderView && [curr isKindOfClass:listClass] &&
                    !curr.hidden && curr.alpha > 0.01 && ![lists containsObject:(SBIconListView *)curr]) {
                    [lists addObject:(SBIconListView *)curr];
                    continue;
                }
                [queue addObjectsFromArray:curr.subviews];
            }
        }
    }
    return lists;
}

- (SBIconListView *)innerIconListViewForPodIconView:(SBIconView *)podIconView {
    if (!podIconView) return nil;
    if ([podIconView respondsToSelector:@selector(customIconImageViewController)]) {
        UIViewController *vc = podIconView.customIconImageViewController;
        if (vc && [vc respondsToSelector:@selector(iconListView)]) {
            SBIconListView *lv = ((SBHLibraryCategoryIconViewController *)vc).iconListView;
            if (lv && lv.window && !lv.hidden && lv.alpha > 0.01) {
                return lv;
            }
        }
    }
    Class listClass = NSClassFromString(@"SBIconListView");
    if (listClass) {
        UIView *found = [self findSubviewInView:podIconView matchingBlock:^BOOL(UIView *view) {
            return [view isKindOfClass:listClass] && !view.hidden && view.alpha > 0.01 && view.window != nil;
        }];
        if (found) return (SBIconListView *)found;
    }
    return nil;
}

- (BOOL)isLibraryAdditionalItemsIconView:(SBIconView *)iconView {
    if (!iconView) return NO;
    if ([iconView respondsToSelector:@selector(_iconImageView)]) {
        UIView *imgView = [iconView _iconImageView];
        if (imgView) {
            NSString *clsName = NSStringFromClass(imgView.class);
            if ([clsName containsString:@"AdditionalItemsIndicator"] ||
                [clsName containsString:@"FolderIconImageView"]) {
                return YES;
            }
        }
    }
    if ([iconView respondsToSelector:@selector(icon)] && iconView.icon) {
        NSString *iconCls = NSStringFromClass([iconView.icon class]);
        if ([iconCls containsString:@"AdditionalItemsIndicator"]) {
            return YES;
        }
    }
    return [iconView respondsToSelector:@selector(isFolderIcon)] && [iconView isFolderIcon];
}

- (CGFloat)librarySearchBarMaxYInView:(UIView *)containerView {
    if (!containerView) return 0.0;
    __block CGFloat foundMaxY = 0.0;
    NSMutableArray<UIView *> *queue = [NSMutableArray arrayWithObject:containerView];
    NSUInteger idx = 0;
    while (idx < queue.count) {
        UIView *curr = queue[idx++];
        if (curr != containerView && !curr.hidden && curr.alpha > 0.01) {
            NSString *clsName = NSStringFromClass(curr.class);
            if ([curr isKindOfClass:[UISearchBar class]] ||
                [clsName containsString:@"LibrarySearch"] ||
                [clsName containsString:@"SearchBar"]) {
                CGRect r = [curr convertRect:curr.bounds toView:containerView];
                if (CGRectGetWidth(r) > 120.0 && CGRectGetHeight(r) > 20.0 &&
                    CGRectGetMaxY(r) > 0.0 && CGRectGetMaxY(r) < 180.0) {
                    foundMaxY = MAX(foundMaxY, CGRectGetMaxY(r));
                    continue;
                }
            }
        }
        [queue addObjectsFromArray:curr.subviews];
    }
    return foundMaxY;
}

- (UIImage *)renderImageForView:(UIView *)view fallbackIconView:(SBIconView *)iconView {
    if (view && !CGRectIsEmpty(view.bounds)) {
        CGFloat scale = view.traitCollection.displayScale;
        if (scale <= 0.0) scale = GBScreenForView(view).scale;
        if (scale <= 0.0) scale = 2.0;
        UIGraphicsImageRendererFormat *format = [UIGraphicsImageRendererFormat defaultFormat];
        format.scale = scale;
        format.opaque = NO;
        UIGraphicsImageRenderer *renderer =
            [[UIGraphicsImageRenderer alloc] initWithSize:view.bounds.size format:format];
        UIImage *rendered = [renderer imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
            if (![view drawViewHierarchyInRect:view.bounds afterScreenUpdates:NO]) {
                [view.layer renderInContext:ctx.CGContext];
            }
        }];
        if (rendered && rendered.CGImage) {
            return rendered;
        }
    }
    if (iconView && [iconView respondsToSelector:@selector(iconImageSnapshot)]) {
        UIImage *snap = iconView.iconImageSnapshot;
        if (snap && snap.CGImage) return snap;
    }
    return nil;
}

- (NSArray<NSDictionary *> *)extractMiniAppPreparedItemsForIconView:(SBIconView *)iconView
                                                   inContainerView:(UIView *)containerView
                                                       stageBounds:(CGRect)stageBounds {
    if (!iconView || !containerView) return @[];
    UIView *imgView = ([iconView respondsToSelector:@selector(_iconImageView)] ? [iconView _iconImageView] : nil);
    if (!imgView || !imgView.window || imgView.hidden ||
        imgView.bounds.size.width < 16.0 || imgView.bounds.size.height < 16.0) {
        imgView = iconView;
    }

    NSMutableArray<NSDictionary *> *items = [NSMutableArray array];
    UIImage *clusterImage = [self renderImageForView:imgView fallbackIconView:iconView];
    CGImageRef clusterCG = clusterImage.CGImage;

    if (clusterCG) {
        int pxW = (int)CGImageGetWidth(clusterCG);
        int pxH = (int)CGImageGetHeight(clusterCG);
        if (pxW >= 16 && pxH >= 16) {
            int bytesPerRow = pxW * 4;
            uint8_t *pixels = (uint8_t *)calloc((size_t)pxH * (size_t)bytesPerRow, 1);
            if (pixels) {
                CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
                CGContextRef ctx = CGBitmapContextCreate(
                    pixels, (size_t)pxW, (size_t)pxH, 8, (size_t)bytesPerRow, cs,
                    (CGBitmapInfo)(kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big));
                if (ctx) {
                    CGContextDrawImage(ctx, CGRectMake(0.0, 0.0, (CGFloat)pxW, (CGFloat)pxH), clusterCG);
                    GBPixelRect rects[4];
                    size_t count = gb_extract_mini_icon_rects_rgba(
                        pixels, pxW, pxH, bytesPerRow, 24, rects);
                    CGFloat scaleX = (imgView.bounds.size.width > 0.0)
                        ? ((CGFloat)pxW / imgView.bounds.size.width)
                        : clusterImage.scale;
                    CGFloat scaleY = (imgView.bounds.size.height > 0.0)
                        ? ((CGFloat)pxH / imgView.bounds.size.height)
                        : clusterImage.scale;
                    if (scaleX <= 0.0) scaleX = 2.0;
                    if (scaleY <= 0.0) scaleY = 2.0;
                    CGFloat contentScale = MAX(scaleX, scaleY);

                    for (size_t k = 0; k < count; k++) {
                        GBPixelRect r = rects[k];
                        if (!r.valid) continue;
                        CGRect pxRect = CGRectMake((CGFloat)r.x, (CGFloat)r.y,
                                                   (CGFloat)r.width, (CGFloat)r.height);
                        CGImageRef miniCG = CGImageCreateWithImageInRect(clusterCG, pxRect);
                        if (!miniCG) continue;

                        CGRect ptRectInImg = CGRectMake((CGFloat)r.x / scaleX, (CGFloat)r.y / scaleY,
                                                        (CGFloat)r.width / scaleX, (CGFloat)r.height / scaleY);
                        CGRect ptRectInContainer = [imgView convertRect:ptRectInImg toView:containerView];
                        CGRect stageRect = CGRectOffset(ptRectInContainer,
                                                        -stageBounds.origin.x, -stageBounds.origin.y);
                        if (stageRect.size.width >= 6.0 && stageRect.size.height >= 6.0 &&
                            CGRectIntersectsRect((CGRect){CGPointZero, stageBounds.size}, stageRect)) {
                            UIView *miniSprite = [[UIView alloc] initWithFrame:stageRect];
                            miniSprite.userInteractionEnabled = NO;
                            miniSprite.layer.contents = (__bridge id)miniCG;
                            miniSprite.layer.contentsScale = contentScale;
                            miniSprite.layer.contentsGravity = kCAGravityResizeAspect;

                            [items addObject:@{
                                @"view": iconView,
                                @"originalAlpha": @(iconView.alpha),
                                @"sprite": miniSprite,
                                @"frame": [NSValue valueWithCGRect:stageRect],
                                @"widget": @NO,
                                @"dock": @NO,
                                @"mini": @YES,
                            }];
                        }
                        CGImageRelease(miniCG);
                    }
                    CGContextRelease(ctx);
                }
                if (cs) CGColorSpaceRelease(cs);
                free(pixels);
            }
        }
    }

    if (items.count == 0) {
        CGRect spriteFrame = CGRectZero;
        UIView *sprite = [self snapshotSpriteForIconView:iconView
                                                isWidget:NO
                                         inContainerView:containerView
                                                outFrame:&spriteFrame];
        if (sprite) {
            CGRect stageRect = CGRectOffset(spriteFrame, -stageBounds.origin.x, -stageBounds.origin.y);
            if (CGRectIntersectsRect((CGRect){CGPointZero, stageBounds.size}, stageRect)) {
                [items addObject:@{
                    @"view": iconView,
                    @"originalAlpha": @(iconView.alpha),
                    @"sprite": sprite,
                    @"frame": [NSValue valueWithCGRect:stageRect],
                    @"widget": @NO,
                    @"dock": @NO,
                    @"mini": @NO,
                }];
            }
        }
    }

    return items;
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

- (NSArray<SBIconView *> *)allIconViewsInListView:(SBIconListView *)listView {
    if (!listView) return @[];
    NSMutableArray<SBIconView *> *result = [NSMutableArray array];
    NSMutableSet<UIView *> *seen = [NSMutableSet set];
    Class iconViewClass = NSClassFromString(@"SBIconView");

    void (^addView)(SBIconView *) = ^(SBIconView *iconView) {
        if (iconView && ![seen containsObject:iconView]) {
            [seen addObject:iconView];
            [result addObject:iconView];
        }
    };

    if ([listView respondsToSelector:@selector(enumerateIconViewsUsingBlock:)]) {
        [listView enumerateIconViewsUsingBlock:^(SBIconView *iconView, BOOL *stop) {
            (void)stop;
            addView(iconView);
        }];
    }
    if ([listView respondsToSelector:@selector(enumerateDisplayedIconViewsUsingBlock:)]) {
        [listView enumerateDisplayedIconViewsUsingBlock:^(SBIconView *iconView, BOOL *stop) {
            (void)stop;
            addView(iconView);
        }];
    }
    for (UIView *subview in listView.subviews) {
        if (!iconViewClass || [subview isKindOfClass:iconViewClass]) {
            addView((SBIconView *)subview);
        }
    }
    return result;
}

- (BOOL)isIconViewWidget:(SBIconView *)iconView {
    if (!iconView) return NO;
    CGRect bounds = iconView.bounds;
    return (bounds.size.width > 115.0 || bounds.size.height > 130.0);
}

- (BOOL)isIconViewFolder:(SBIconView *)iconView {
    if (!iconView) return NO;
    if ([iconView respondsToSelector:@selector(isFolderIcon)] && [iconView isFolderIcon]) {
        return YES;
    }
    if ([iconView respondsToSelector:@selector(icon)] && iconView.icon) {
        id icon = iconView.icon;
        if ([icon respondsToSelector:@selector(isFolderIcon)] && [icon isFolderIcon]) {
            return YES;
        }
        if ([NSStringFromClass([icon class]) containsString:@"FolderIcon"]) {
            return YES;
        }
    }
    if ([iconView respondsToSelector:@selector(_iconImageView)]) {
        UIView *imgView = [iconView _iconImageView];
        if (imgView && [NSStringFromClass(imgView.class) containsString:@"FolderIconImageView"]) {
            return YES;
        }
    }
    return NO;
}

- (UIView *)iconImageViewForIconView:(SBIconView *)iconView {
    if (!iconView) return nil;
    if ([iconView respondsToSelector:@selector(_iconImageView)]) {
        UIView *imgView = [iconView _iconImageView];
        if (imgView && imgView.window && !imgView.hidden &&
            imgView.bounds.size.width > 20.0 && imgView.bounds.size.height > 20.0) {
            return imgView;
        }
    }
    UIView *found = [self findSubviewInView:iconView matchingBlock:^BOOL(UIView *view) {
        return view.window != nil && !view.hidden && view.alpha > 0.01 &&
               view.bounds.size.width > 20.0 && view.bounds.size.height > 20.0 &&
               [NSStringFromClass(view.class) containsString:@"IconImageView"];
    }];
    return found;
}

- (UIView *)folderGlassBackingViewWithFrame:(CGRect)frame traits:(UITraitCollection *)traits {
    CGFloat minSide = MIN(CGRectGetWidth(frame), CGRectGetHeight(frame));
    CGFloat cornerRadius = minSide * 0.225;

    UIVisualEffect *effect = nil;
    Class glassClass = NSClassFromString(@"UIGlassEffect");
    SEL effectSel = NSSelectorFromString(@"effectWithStyle:");
    if (glassClass && [glassClass respondsToSelector:effectSel]) {
        typedef UIVisualEffect *(*GBEffectWithStyleFn)(id, SEL, NSInteger);
        GBEffectWithStyleFn fn = (GBEffectWithStyleFn)[glassClass methodForSelector:effectSel];
        if (fn) {
            effect = fn(glassClass, effectSel, 0);
        }
    }
    if (!effect) {
        effect = [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemThinMaterial];
    }

    UIVisualEffectView *effectView = [[UIVisualEffectView alloc] initWithEffect:effect];
    effectView.frame = frame;
    effectView.userInteractionEnabled = NO;
    effectView.clipsToBounds = YES;
    effectView.layer.cornerRadius = cornerRadius;
    effectView.layer.cornerCurve = kCACornerCurveContinuous;

    BOOL isDark = (traits && traits.userInterfaceStyle == UIUserInterfaceStyleDark);
    UIView *tintView = [[UIView alloc] initWithFrame:effectView.bounds];
    tintView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    tintView.userInteractionEnabled = NO;
    tintView.backgroundColor = isDark
        ? [UIColor colorWithWhite:0.18 alpha:0.28]
        : [UIColor colorWithWhite:0.94 alpha:0.24];
    [effectView.contentView addSubview:tintView];

    CGFloat scale = (traits && traits.displayScale > 0.0) ? traits.displayScale : GBScreenForView(nil).scale;
    if (scale <= 0.0) scale = 2.0;
    effectView.layer.borderWidth = 1.0 / scale;
    effectView.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:(isDark ? 0.22 : 0.36)].CGColor;

    return effectView;
}

- (UIView *)snapshotSpriteForIconView:(SBIconView *)iconView
                             isWidget:(BOOL)isWidget
                      inContainerView:(UIView *)containerView
                             outFrame:(CGRect *)outFrame {
    BOOL isFolder = [self isIconViewFolder:iconView];
    UIView *imgView = [self iconImageViewForIconView:iconView];
    UIView *sourceView = iconView;
    BOOL usedImageRectCrop = NO;

    if (isWidget && _config.hide_labels &&
        [iconView respondsToSelector:@selector(customIconImageViewController)]) {
        UIViewController *widgetVC = iconView.customIconImageViewController;
        UIView *widgetView = widgetVC.viewIfLoaded;
        if (widgetView && widgetView.window && !widgetView.hidden &&
            widgetView.bounds.size.width > 60.0 && widgetView.bounds.size.height > 60.0) {
            sourceView = widgetView;
        }
    } else if (!isWidget && _config.hide_labels && imgView) {
        sourceView = imgView;
    }

    CGRect cropRectInSource = CGRectZero;
    CGRect frameInStage = CGRectZero;
    if (!isWidget && _config.hide_labels && sourceView == iconView &&
        [iconView respondsToSelector:@selector(iconImageFrame)]) {
        CGRect imgRect = iconView.iconImageFrame;
        if (!CGRectIsEmpty(imgRect) && imgRect.size.width > 20.0 && imgRect.size.height > 20.0) {
            usedImageRectCrop = YES;
            cropRectInSource = imgRect;
            frameInStage = [iconView convertRect:imgRect toView:containerView];
        }
    }
    if (!usedImageRectCrop) {
        frameInStage = [sourceView convertRect:sourceView.bounds toView:containerView];
    }

    if (CGRectIsEmpty(frameInStage) || frameInStage.size.width < 8.0 || frameInStage.size.height < 8.0) {
        return nil;
    }
    if (!CGRectIntersectsRect(containerView.bounds, frameInStage)) {
        return nil;
    }

    UIView *sprite = usedImageRectCrop
        ? [iconView resizableSnapshotViewFromRect:cropRectInSource
                               afterScreenUpdates:NO
                                    withCapInsets:UIEdgeInsetsZero]
        : [sourceView snapshotViewAfterScreenUpdates:NO];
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

    NSInteger majorVersion = NSProcessInfo.processInfo.operatingSystemVersion.majorVersion;
    if (isFolder && majorVersion >= 26) {
        UIView *wrapper = [[UIView alloc] initWithFrame:frameInStage];
        wrapper.userInteractionEnabled = NO;
        wrapper.backgroundColor = [UIColor clearColor];

        CGRect bgFrame = wrapper.bounds;
        if (sourceView == iconView && !usedImageRectCrop) {
            if (imgView) {
                bgFrame = [imgView convertRect:imgView.bounds toView:iconView];
            } else if ([iconView respondsToSelector:@selector(iconImageFrame)] &&
                       !CGRectIsEmpty(iconView.iconImageFrame) &&
                       iconView.iconImageFrame.size.width > 20.0) {
                bgFrame = iconView.iconImageFrame;
            } else {
                CGFloat side = MIN(CGRectGetWidth(wrapper.bounds), CGRectGetHeight(wrapper.bounds));
                bgFrame = CGRectMake((CGRectGetWidth(wrapper.bounds) - side) * 0.5, 0.0, side, side);
            }
        }

        UIView *glassBacking = [self folderGlassBackingViewWithFrame:bgFrame traits:iconView.traitCollection];
        [wrapper addSubview:glassBacking];
        sprite.frame = wrapper.bounds;
        [wrapper addSubview:sprite];
        if (outFrame) *outFrame = frameInStage;
        return wrapper;
    }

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

- (void)hideExtraSourceViewWhileActive:(UIView *)view {
    if (!view || [_extraHiddenViews containsObject:view]) return;
    [_extraHiddenViews addObject:view];
    [_extraHiddenAlphas addObject:@(view.alpha)];
    view.alpha = 0.0;
}

- (BOOL)viewContainsHomeScreenContent:(UIView *)view {
    if (!view) return NO;
    NSMutableArray<UIView *> *queue = [NSMutableArray arrayWithObject:view];
    NSMutableArray<NSNumber *> *depths = [NSMutableArray arrayWithObject:@0];
    NSUInteger idx = 0;
    NSUInteger visited = 0;
    while (idx < queue.count && visited < 64) {
        UIView *curr = queue[idx];
        NSInteger depth = [depths[idx] integerValue];
        idx++;
        visited++;

        NSString *clsName = NSStringFromClass(curr.class);
        if ([clsName containsString:@"SBIconListView"] ||
            [clsName containsString:@"SBIconView"] ||
            [clsName containsString:@"SBDockView"] ||
            [clsName containsString:@"SBRootFolderView"] ||
            [clsName containsString:@"GBPhysicsStageView"] ||
            [clsName containsString:@"ScenePresentation"] ||
            [clsName containsString:@"SceneLayerHost"] ||
            [clsName containsString:@"StaticWallpaper"] ||
            [clsName containsString:@"ProceduralWallpaper"] ||
            [clsName containsString:@"PosterWallpaper"] ||
            [clsName containsString:@"LivePhoto"] ||
            [clsName containsString:@"VideoWallpaper"]) {
            return YES;
        }
        if (depth < 4) {
            for (UIView *sub in curr.subviews) {
                [queue addObject:sub];
                [depths addObject:@(depth + 1)];
            }
        }
    }
    return NO;
}

- (BOOL)isAppLibraryBackdropView:(UIView *)view {
    if (!view) return NO;
    NSString *clsName = NSStringFromClass(view.class);
    if ([clsName containsString:@"SBIconListView"] ||
        [clsName containsString:@"SBIconView"] ||
        [clsName containsString:@"SBDock"] ||
        [clsName containsString:@"SBRootFolderView"] ||
        [clsName containsString:@"SBFolderView"] ||
        [clsName containsString:@"GBPhysicsStageView"] ||
        [clsName containsString:@"StaticWallpaper"] ||
        [clsName containsString:@"ProceduralWallpaper"] ||
        [clsName containsString:@"PosterWallpaper"] ||
        [clsName containsString:@"ScenePresentation"] ||
        [clsName containsString:@"SceneLayerHost"] ||
        [clsName containsString:@"LivePhoto"] ||
        [clsName containsString:@"VideoWallpaper"]) {
        return NO;
    }
    if ([view isKindOfClass:[UIVisualEffectView class]] ||
        [clsName containsString:@"MTMaterial"] ||
        [clsName containsString:@"Backdrop"] ||
        [clsName containsString:@"Blur"] ||
        [clsName containsString:@"Dimming"] ||
        [clsName containsString:@"WallpaperEffect"] ||
        [clsName containsString:@"FolderBackground"] ||
        [clsName containsString:@"OverlayBackground"] ||
        [clsName containsString:@"LibraryBackground"] ||
        [clsName containsString:@"MaterialView"] ||
        [clsName containsString:@"DarkTint"]) {
        return YES;
    }
    return NO;
}

- (void)addViewToLibraryFadeList:(UIView *)view {
    if (!view || view.hidden || view.alpha <= 0.01) return;
    if ([_fadedLibraryViews indexOfObjectIdenticalTo:view] != NSNotFound) return;
    [_fadedLibraryViews addObject:view];
    [_fadedLibraryAlphas addObject:@(view.alpha)];
}

- (void)fadeOutAppLibraryChromeAndBackdropForContainerView:(UIView *)containerView
                                               stageView:(UIView *)stageView {
    if (!containerView) return;
    [_fadedLibraryViews removeAllObjects];
    [_fadedLibraryAlphas removeAllObjects];
    _fadedContainerView = nil;
    _savedContainerBackgroundColor = nil;
    _hadSavedContainerBackgroundColor = NO;

    for (UIView *sub in containerView.subviews) {
        if (sub == stageView || sub == _hudView) continue;
        [self addViewToLibraryFadeList:sub];
    }

    UIColor *bgColor = containerView.backgroundColor;
    if (bgColor && CGColorGetAlpha(bgColor.CGColor) > 0.001) {
        _fadedContainerView = containerView;
        _savedContainerBackgroundColor = bgColor;
        _hadSavedContainerBackgroundColor = YES;
    }

    UIWindow *hostWin = containerView.window;
    if (hostWin) {
        CGRect winBounds = hostWin.bounds;
        CGFloat minBackdropW = CGRectGetWidth(winBounds) * 0.70;
        CGFloat minBackdropH = CGRectGetHeight(winBounds) * 0.70;
        UIView *child = containerView;
        UIView *parent = containerView.superview;

        while (parent != nil) {
            NSUInteger childIdx = [parent.subviews indexOfObjectIdenticalTo:child];
            if (childIdx != NSNotFound) {
                for (NSUInteger i = 0; i < childIdx; i++) {
                    UIView *sib = parent.subviews[i];
                    if (sib.hidden || sib.alpha <= 0.01 || sib == stageView || sib == _hudView) continue;
                    CGRect rInWin = [sib convertRect:sib.bounds toView:hostWin];
                    CGRect visRect = CGRectIntersection(winBounds, rInWin);
                    if (CGRectIsEmpty(visRect) ||
                        CGRectGetWidth(visRect) < minBackdropW ||
                        CGRectGetHeight(visRect) < minBackdropH) {
                        continue;
                    }
                    if ([self viewContainsHomeScreenContent:sib]) continue;

                    if ([self isAppLibraryBackdropView:sib]) {
                        [self addViewToLibraryFadeList:sib];
                    } else {
                        NSMutableArray<UIView *> *queue = [NSMutableArray array];
                        NSMutableArray<NSNumber *> *depths = [NSMutableArray array];
                        for (UIView *sub in sib.subviews) {
                            [queue addObject:sub];
                            [depths addObject:@1];
                        }
                        NSUInteger qIdx = 0;
                        while (qIdx < queue.count) {
                            UIView *sub = queue[qIdx];
                            NSInteger depth = [depths[qIdx] integerValue];
                            qIdx++;
                            if (sub.hidden || sub.alpha <= 0.01 || sub == stageView || sub == _hudView) {
                                continue;
                            }
                            CGRect subWin = [sub convertRect:sub.bounds toView:hostWin];
                            CGRect subVis = CGRectIntersection(winBounds, subWin);
                            if (CGRectIsEmpty(subVis) ||
                                CGRectGetWidth(subVis) < minBackdropW ||
                                CGRectGetHeight(subVis) < minBackdropH) {
                                continue;
                            }
                            if ([self isAppLibraryBackdropView:sub]) {
                                [self addViewToLibraryFadeList:sub];
                                continue;
                            }
                            if (depth < 4) {
                                for (UIView *nested in sub.subviews) {
                                    [queue addObject:nested];
                                    [depths addObject:@(depth + 1)];
                                }
                            }
                        }
                    }
                }
            }
            if (parent == hostWin) break;
            child = parent;
            parent = parent.superview;
        }
    }

    if (_config.diagnostic_logging) {
        NSMutableArray<NSString *> *names = [NSMutableArray arrayWithCapacity:_fadedLibraryViews.count];
        for (UIView *v in _fadedLibraryViews) {
            [names addObject:NSStringFromClass(v.class) ?: @"(unknown)"];
        }
        [self logDiagnostic:@"Fading %lu App Library views: %@",
         (unsigned long)_fadedLibraryViews.count, [names componentsJoinedByString:@", "]];
    }

    NSArray<UIView *> *viewsToFade = [_fadedLibraryViews copy];
    UIView *bgView = _hadSavedContainerBackgroundColor ? _fadedContainerView : nil;
    if (viewsToFade.count > 0 || bgView != nil) {
        [UIView animateWithDuration:0.22
                              delay:0.0
                            options:(UIViewAnimationOptionCurveEaseOut |
                                     UIViewAnimationOptionBeginFromCurrentState |
                                     UIViewAnimationOptionAllowUserInteraction)
                         animations:^{
            for (UIView *v in viewsToFade) {
                v.alpha = 0.0;
            }
            if (bgView) {
                bgView.backgroundColor = [UIColor clearColor];
            }
        }
                         completion:nil];
    }
}

- (void)restoreFadedLibraryViewsImmediately {
    NSUInteger count = MIN(_fadedLibraryViews.count, _fadedLibraryAlphas.count);
    for (NSUInteger i = 0; i < count; i++) {
        UIView *v = _fadedLibraryViews[i];
        [v.layer removeAnimationForKey:@"opacity"];
        v.alpha = [_fadedLibraryAlphas[i] doubleValue];
    }
    [_fadedLibraryViews removeAllObjects];
    [_fadedLibraryAlphas removeAllObjects];

    if (_hadSavedContainerBackgroundColor) {
        UIView *bgView = _fadedContainerView;
        if (bgView) {
            [bgView.layer removeAnimationForKey:@"backgroundColor"];
            bgView.backgroundColor = _savedContainerBackgroundColor;
        }
        _fadedContainerView = nil;
        _savedContainerBackgroundColor = nil;
        _hadSavedContainerBackgroundColor = NO;
    }
}

- (void)restoreAllSourceAlphasAndCleanupStage:(GBPhysicsStageView *)stageToRemove
                                       bodies:(NSArray<GBTrackedBody *> *)bodies {
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    for (GBTrackedBody *tracked in bodies) {
        if (tracked.isSynthetic) continue;
        UIView *source = tracked.sourceIconView;
        if (source) {
            source.alpha = tracked.originalAlpha;
        }
    }
    NSUInteger extraCount = MIN(_extraHiddenViews.count, _extraHiddenAlphas.count);
    for (NSUInteger i = 0; i < extraCount; i++) {
        _extraHiddenViews[i].alpha = [_extraHiddenAlphas[i] doubleValue];
    }
    [_extraHiddenViews removeAllObjects];
    [_extraHiddenAlphas removeAllObjects];
    [self restoreFadedLibraryViewsImmediately];
    [CATransaction commit];
    if (stageToRemove) {
        [stageToRemove removeFromSuperview];
    }
}

static NSString *GBBundleIDForIcon(id icon) {
    if (!icon) return nil;
    if ([icon respondsToSelector:@selector(applicationBundleID)]) {
        NSString *bid = ((SBIcon *)icon).applicationBundleID;
        if ([bid isKindOfClass:[NSString class]] && bid.length > 0) {
            return bid;
        }
    }
    return nil;
}

static NSString *GBIconKeyForIcon(id icon) {
    if (!icon) return @"";
    NSString *bid = GBBundleIDForIcon(icon);
    if (bid.length > 0) return bid;
    if ([icon respondsToSelector:@selector(leafIdentifier)]) {
        NSString *leaf = ((SBIcon *)icon).leafIdentifier;
        if ([leaf isKindOfClass:[NSString class]] && leaf.length > 0) {
            return leaf;
        }
    }
    return [NSString stringWithFormat:@"%p", icon];
}

static NSString *GBPointerKey(id obj) {
    return [NSString stringWithFormat:@"%p", (__bridge const void *)obj];
}

- (BOOL)isLaunchableAppIcon:(id)icon iconModel:(SBIconModel *)iconModel {
    if (!icon) return NO;
    if ([icon respondsToSelector:@selector(isFolderIcon)] && [icon isFolderIcon]) return NO;
    if ([icon respondsToSelector:@selector(isWidgetIcon)] && [icon isWidgetIcon]) return NO;
    NSString *clsName = NSStringFromClass([icon class]);
    if ([clsName containsString:@"AdditionalItemsIndicator"] ||
        [clsName containsString:@"Placeholder"] ||
        [clsName containsString:@"Widget"]) {
        return NO;
    }
    if ([icon respondsToSelector:@selector(isApplicationIcon)]) {
        if (![icon isApplicationIcon] && GBBundleIDForIcon(icon).length == 0) {
            return NO;
        }
    } else if (GBBundleIDForIcon(icon).length == 0) {
        return NO;
    }
    if (iconModel && [iconModel respondsToSelector:@selector(isIconVisible:)] &&
        ![iconModel isIconVisible:icon]) {
        return NO;
    }
    return YES;
}

- (BOOL)isHiddenLibraryCategory:(id)category {
    if (!category) return NO;
    NSString *clsName = NSStringFromClass([category class]);
    if ([clsName containsString:@"Hidden"]) return YES;
    if ([category respondsToSelector:@selector(categoryIdentifier)]) {
        SBHLibraryCategoryIdentifier *ident = ((SBHLibraryCategory *)category).categoryIdentifier;
        if (ident && [ident respondsToSelector:@selector(predictionCategoryID)] &&
            ident.predictionCategoryID == 7000) {
            return YES;
        }
    }
    return NO;
}

- (NSArray *)allIconsInFolder:(id)folder {
    if (!folder) return @[];
    NSMutableArray *result = [NSMutableArray array];
    if ([folder respondsToSelector:@selector(lists)]) {
        NSArray *lists = ((SBFolder *)folder).lists;
        if ([lists isKindOfClass:[NSArray class]]) {
            for (id list in lists) {
                if ([list respondsToSelector:@selector(icons)]) {
                    NSArray *icons = ((SBIconListModel *)list).icons;
                    if ([icons isKindOfClass:[NSArray class]]) {
                        [result addObjectsFromArray:icons];
                    }
                }
            }
        }
    }
    if (result.count == 0 && [folder respondsToSelector:@selector(icons)]) {
        id iconsObj = ((SBFolder *)folder).icons;
        if ([iconsObj isKindOfClass:[NSArray class]]) {
            [result addObjectsFromArray:(NSArray *)iconsObj];
        } else if ([iconsObj isKindOfClass:[NSSet class]]) {
            [result addObjectsFromArray:[(NSSet *)iconsObj allObjects]];
        } else if ([iconsObj respondsToSelector:@selector(allObjects)]) {
            [result addObjectsFromArray:[iconsObj allObjects]];
        }
    }
    return result;
}

- (void)collectCompactBigIcons:(NSMutableArray *)outBig
             overflowMiniIcons:(NSMutableArray *)outMini
               forCategoryIcon:(id)catIcon
                     iconModel:(SBIconModel *)iconModel {
    if (!catIcon) return;
    NSMutableSet<NSString *> *seen = [NSMutableSet set];
    id category = [catIcon respondsToSelector:@selector(category)] ? [catIcon category] : nil;

    if (category) {
        if ([self isHiddenLibraryCategory:category]) return;

        if ([category respondsToSelector:@selector(compactPodFolder)]) {
            for (id item in [self allIconsInFolder:((SBHLibraryCategory *)category).compactPodFolder]) {
                if (![self isLaunchableAppIcon:item iconModel:iconModel]) continue;
                NSString *key = GBIconKeyForIcon(item);
                if ([seen containsObject:key]) continue;
                [seen addObject:key];
                [outBig addObject:item];
            }
        }
        if ([category respondsToSelector:@selector(compactPodAdditionalItemsFolder)]) {
            for (id item in [self allIconsInFolder:((SBHLibraryCategory *)category).compactPodAdditionalItemsFolder]) {
                if (![self isLaunchableAppIcon:item iconModel:iconModel]) continue;
                NSString *key = GBIconKeyForIcon(item);
                if ([seen containsObject:key]) continue;
                [seen addObject:key];
                [outMini addObject:item];
            }
        }
        if ([category respondsToSelector:@selector(expandedPodFolder)]) {
            for (id item in [self allIconsInFolder:((SBHLibraryCategory *)category).expandedPodFolder]) {
                if (![self isLaunchableAppIcon:item iconModel:iconModel]) continue;
                NSString *key = GBIconKeyForIcon(item);
                if ([seen containsObject:key]) continue;
                [seen addObject:key];
                if (outBig.count < 3) {
                    [outBig addObject:item];
                } else {
                    [outMini addObject:item];
                }
            }
        }
    } else if ([catIcon respondsToSelector:@selector(folder)]) {
        for (id item in [self allIconsInFolder:[catIcon folder]]) {
            if ([item respondsToSelector:@selector(folder)] && [item folder] != nil) {
                for (id sub in [self allIconsInFolder:[item folder]]) {
                    if (![self isLaunchableAppIcon:sub iconModel:iconModel]) continue;
                    NSString *key = GBIconKeyForIcon(sub);
                    if ([seen containsObject:key]) continue;
                    [seen addObject:key];
                    [outMini addObject:sub];
                }
            } else if ([self isLaunchableAppIcon:item iconModel:iconModel]) {
                NSString *key = GBIconKeyForIcon(item);
                if ([seen containsObject:key]) continue;
                [seen addObject:key];
                [outBig addObject:item];
            }
        }
    }
}

- (UIImage *)iconImageForSBIcon:(id)icon
                     folderView:(SBFolderView *)folderView
                    iconManager:(SBHIconManager *)iconManager
                traitCollection:(UITraitCollection *)traits
                   displayScale:(CGFloat)scale {
    if (!icon) return nil;
    NSMutableArray<SBHIconImageCache *> *caches = [NSMutableArray array];
    if (folderView && [folderView respondsToSelector:@selector(iconImageCache)] && folderView.iconImageCache) {
        [caches addObject:folderView.iconImageCache];
    }
    if (iconManager && [iconManager respondsToSelector:@selector(iconImageCache)] && iconManager.iconImageCache &&
        ![caches containsObject:iconManager.iconImageCache]) {
        [caches addObject:iconManager.iconImageCache];
    }

    for (SBHIconImageCache *cache in caches) {
        UIImage *img = nil;
        if (traits && [cache respondsToSelector:@selector(imageForIcon:compatibleWithTraitCollection:options:)]) {
            img = [cache imageForIcon:icon compatibleWithTraitCollection:traits options:0];
        }
        if ((!img || !img.CGImage) && [cache respondsToSelector:@selector(imageForIcon:)]) {
            img = [cache imageForIcon:icon];
        }
        if ((!img || !img.CGImage) && [cache respondsToSelector:@selector(cachedImageForIcon:)]) {
            img = [cache cachedImageForIcon:icon];
        }
        if (img && img.CGImage) {
            return img;
        }
    }

    NSString *bundleID = GBBundleIDForIcon(icon);
    if (bundleID.length > 0 &&
        [UIImage respondsToSelector:@selector(_applicationIconImageForBundleIdentifier:format:scale:)]) {
        CGFloat targetScale = (scale > 0.0) ? scale : 2.0;
        UIImage *img = [UIImage _applicationIconImageForBundleIdentifier:bundleID format:2 scale:targetScale];
        if (!img || !img.CGImage) {
            img = [UIImage _applicationIconImageForBundleIdentifier:bundleID format:0 scale:targetScale];
        }
        if (img && img.CGImage) {
            return img;
        }
    }
    return nil;
}

- (NSDictionary *)makeSyntheticExtraItemForIcon:(id)appIcon
                                     folderView:(SBFolderView *)folderView
                                    iconManager:(SBHIconManager *)iconManager
                                traitCollection:(UITraitCollection *)traits
                                   displayScale:(CGFloat)scale
                                         center:(CGPoint)center
                                           size:(CGFloat)size
                                        impulse:(CGPoint)impulse
                                          omega:(CGFloat)omega {
    UIImage *img = [self iconImageForSBIcon:appIcon
                                 folderView:folderView
                                iconManager:iconManager
                            traitCollection:traits
                               displayScale:scale];
    if (!img || !img.CGImage) return nil;

    CGRect frame = CGRectMake(center.x - size * 0.5, center.y - size * 0.5, size, size);
    UIView *sprite = [[UIView alloc] initWithFrame:frame];
    sprite.userInteractionEnabled = NO;
    sprite.layer.contents = (__bridge id)img.CGImage;
    sprite.layer.contentsScale = (img.scale > 0.0) ? img.scale : scale;
    sprite.layer.contentsGravity = kCAGravityResizeAspect;

    NSString *bundleID = GBBundleIDForIcon(appIcon) ?: @"";
    return @{
        @"sprite": sprite,
        @"frame": [NSValue valueWithCGRect:frame],
        @"widget": @NO,
        @"dock": @NO,
        @"synthetic": @YES,
        @"hasImpulse": @YES,
        @"bundleID": bundleID,
        @"ivx": @(impulse.x),
        @"ivy": @(impulse.y),
        @"iomega": @(omega),
    };
}

- (CGPoint)nonOverlappingSpawnCenterForPreferredPoint:(CGPoint)preferred
                                              size:(CGFloat)size
                                            bounds:(CGRect)bounds
                                       placedRects:(NSMutableArray<NSValue *> *)placedRects {
    CGFloat half = size * 0.5;
    CGFloat minCx = CGRectGetMinX(bounds) + half + 1.0;
    CGFloat maxCx = CGRectGetMaxX(bounds) - half - 1.0;
    CGFloat minCy = CGRectGetMinY(bounds) + half + 1.0;
    CGFloat maxCy = CGRectGetMaxY(bounds) - half - 1.0;
    if (minCx > maxCx) {
        minCx = maxCx = CGRectGetMidX(bounds);
    }
    if (minCy > maxCy) {
        minCy = maxCy = CGRectGetMidY(bounds);
    }

    CGPoint (^clampCenter)(CGPoint) = ^CGPoint(CGPoint pt) {
        return CGPointMake(MIN(MAX(pt.x, minCx), maxCx), MIN(MAX(pt.y, minCy), maxCy));
    };
    double (^overlapAreaAt)(CGPoint) = ^double(CGPoint pt) {
        CGRect cand = CGRectMake(pt.x - half, pt.y - half, size, size);
        double total = 0.0;
        for (NSValue *val in placedRects) {
            CGRect r = [val CGRectValue];
            CGRect inter = CGRectIntersection(cand, r);
            if (!CGRectIsEmpty(inter)) {
                total += (double)inter.size.width * (double)inter.size.height;
            }
        }
        return total;
    };

    CGPoint start = clampCenter(preferred);
    CGPoint bestCenter = start;
    double bestOverlap = overlapAreaAt(start);
    if (bestOverlap <= 0.1) {
        [placedRects addObject:[NSValue valueWithCGRect:CGRectMake(start.x - half, start.y - half, size, size)]];
        return start;
    }

    CGFloat ringStep = MAX(size * 0.65, 16.0);
    for (int ring = 1; ring <= 4; ring++) {
        int steps = 8 * ring;
        CGFloat radius = (CGFloat)ring * ringStep;
        for (int s = 0; s < steps; s++) {
            double theta = ((double)s / (double)steps) * (2.0 * M_PI);
            CGPoint cand = clampCenter(CGPointMake(start.x + (CGFloat)(cos(theta) * radius),
                                                   start.y + (CGFloat)(sin(theta) * radius)));
            double ov = overlapAreaAt(cand);
            if (ov <= 0.1) {
                [placedRects addObject:[NSValue valueWithCGRect:CGRectMake(cand.x - half, cand.y - half, size, size)]];
                return cand;
            }
            if (ov < bestOverlap) {
                bestOverlap = ov;
                bestCenter = cand;
            }
        }
    }

    CGFloat gridStep = MAX(size * 0.85, 18.0);
    BOOL preferBottom = (start.y > CGRectGetMidY(bounds));
    int rows = MAX(1, (int)floor((maxCy - minCy) / gridStep) + 1);
    int cols = MAX(1, (int)floor((maxCx - minCx) / gridStep) + 1);
    for (int ri = 0; ri < rows; ri++) {
        CGFloat y = preferBottom ? (maxCy - (CGFloat)ri * gridStep) : (minCy + (CGFloat)ri * gridStep);
        if (y < minCy) y = minCy;
        if (y > maxCy) y = maxCy;
        CGFloat stagger = (ri % 2 == 1) ? (gridStep * 0.5) : 0.0;
        for (int ci = 0; ci < cols; ci++) {
            CGFloat x = minCx + stagger + (CGFloat)ci * gridStep;
            if (x > maxCx) continue;
            CGPoint cand = CGPointMake(x, y);
            double ov = overlapAreaAt(cand);
            if (ov <= 0.1) {
                [placedRects addObject:[NSValue valueWithCGRect:CGRectMake(cand.x - half, cand.y - half, size, size)]];
                return cand;
            }
            if (ov < bestOverlap) {
                bestOverlap = ov;
                bestCenter = cand;
            }
        }
    }

    [placedRects addObject:[NSValue valueWithCGRect:CGRectMake(bestCenter.x - half, bestCenter.y - half, size, size)]];
    return bestCenter;
}

- (BOOL)activateIfPossible {
    if (_active) return YES;

    GBGravitySurfaceMode mode = [self currentActivatableSurfaceMode];
    if (mode == GBGravitySurfaceNone) return NO;

    SBRootFolderView *rootView = [self activeRootFolderView];
    SBHLibraryViewController *libVC = (mode != GBGravitySurfaceHomeScreen)
        ? [self visibleLibraryViewController]
        : nil;

    UIView *containerView = nil;
    SBIconListView *pageListView = nil;
    SBHLibraryPodFolderView *podFolderView = nil;
    SBFolderView *expandedFolderView = nil;

    if (mode == GBGravitySurfaceHomeScreen) {
        pageListView = [self activeIconListViewWithRootFolderView:rootView];
        containerView = rootView ?: pageListView.superview ?: pageListView;
    } else {
        if (!libVC || !libVC.isViewLoaded) return NO;
        containerView = libVC.view;
        if (mode == GBGravitySurfaceAppLibraryPods) {
            podFolderView = [self podFolderViewForLibraryViewController:libVC];
            if (!podFolderView) return NO;
        } else {
            expandedFolderView = [self expandedCategoryFolderViewForLibraryViewController:libVC];
            if (!expandedFolderView) return NO;
        }
    }
    if (!containerView) return NO;

    if (_stageView || _trackedBodies.count > 0 || _extraHiddenViews.count > 0 ||
        _fadedLibraryViews.count > 0 || _hadSavedContainerBackgroundColor) {
        _stageGeneration++;
        [self restoreAllSourceAlphasAndCleanupStage:_stageView bodies:[_trackedBodies copy]];
        _stageView = nil;
        [_trackedBodies removeAllObjects];
    }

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
    CGFloat displayScale = (screen.scale > 0.0) ? screen.scale : 2.0;

    SBHIconManager *iconManager = [self activeIconManager];
    SBIconModel *iconModel = (iconManager && [iconManager respondsToSelector:@selector(iconModel)])
        ? iconManager.iconModel
        : nil;

    CGFloat sbHeight = [self actualStatusBarHeightForView:containerView];
    CGFloat minX = safeInsets.left;
    CGFloat maxX = CGRectGetWidth(stageBounds) - safeInsets.right;
    CGFloat minY = (CGFloat)gb_physics_top_border_y(sbHeight, safeInsets.top, displayCornerRadius);
    CGFloat maxY = CGRectGetHeight(stageBounds);
    CGFloat bottomCornerRadius = displayCornerRadius;

    NSMutableArray<NSDictionary *> *preparedSprites = [NSMutableArray array];
    NSMutableArray<UIView *> *allDrawerIconViews = [NSMutableArray array];
    NSUInteger miniCount = 0;
    NSUInteger extraBigCount = 0;
    NSUInteger extraMiniCount = 0;

    if (mode == GBGravitySurfaceHomeScreen) {
        SBIconListView *dockListView = nil;
        if (_config.include_dock) {
            dockListView = [self activeDockListViewWithRootFolderView:rootView];
        }

        if (!_config.include_dock && rootView && [rootView respondsToSelector:@selector(dockView)] &&
            rootView.dockView && !rootView.dockView.hidden) {
            CGRect dockFrame = [rootView.dockView convertRect:rootView.dockView.bounds toView:containerView];
            CGFloat dockMinY = CGRectGetMinY(dockFrame) - stageBounds.origin.y;
            if (dockMinY > minY + 140.0 && (dockMinY - 2.0) < maxY) {
                maxY = dockMinY - 2.0;
                bottomCornerRadius = 0.0;
            }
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

        for (NSDictionary *entry in entries) {
            if (preparedSprites.count >= GB_MAX_BODIES) break;
            SBIconView *iconView = entry[@"view"];
            BOOL isWidget = [entry[@"widget"] boolValue];
            BOOL isDock = [entry[@"dock"] boolValue];

            if (!isWidget && _config.folder_mini_icons && [self isIconViewFolder:iconView]) {
                id folder = ([iconView respondsToSelector:@selector(icon)] && iconView.icon &&
                             [iconView.icon respondsToSelector:@selector(folder)])
                    ? [iconView.icon folder]
                    : nil;
                NSMutableArray *folderApps = [NSMutableArray array];
                for (id appIcon in [self allIconsInFolder:folder]) {
                    if ([self isLaunchableAppIcon:appIcon iconModel:iconModel]) {
                        [folderApps addObject:appIcon];
                    }
                }

                if (folderApps.count > 0) {
                    UIView *imgView = [self iconImageViewForIconView:iconView];
                    CGRect folderRectInContainer = CGRectZero;
                    if (imgView) {
                        folderRectInContainer = [imgView convertRect:imgView.bounds toView:containerView];
                    } else if ([iconView respondsToSelector:@selector(iconImageFrame)] &&
                               !CGRectIsEmpty(iconView.iconImageFrame) &&
                               iconView.iconImageFrame.size.width > 20.0) {
                        folderRectInContainer = [iconView convertRect:iconView.iconImageFrame toView:containerView];
                    } else {
                        folderRectInContainer = [iconView convertRect:iconView.bounds toView:containerView];
                    }
                    CGRect folderRectInStage = CGRectOffset(folderRectInContainer,
                                                            -stageBounds.origin.x, -stageBounds.origin.y);
                    if (!CGRectIsEmpty(folderRectInStage) &&
                        CGRectIntersectsRect((CGRect){CGPointZero, stageBounds.size}, folderRectInStage)) {
                        UIView *shell = [self folderGlassBackingViewWithFrame:folderRectInStage
                                                                       traits:iconView.traitCollection];
                        CGRect folderBodyFrame = folderRectInStage;
                        UIView *folderBodySprite = shell;

                        if (!_config.hide_labels && [iconView respondsToSelector:@selector(labelView)]) {
                            UIView *labelView = iconView.labelView;
                            if (labelView && !labelView.hidden && labelView.alpha > 0.01 && labelView.window) {
                                UIView *labelSnap = [labelView snapshotViewAfterScreenUpdates:NO];
                                if (labelSnap) {
                                    CGRect lr = [labelView convertRect:labelView.bounds toView:containerView];
                                    CGRect labelRectInStage = CGRectOffset(lr, -stageBounds.origin.x, -stageBounds.origin.y);
                                    folderBodyFrame = CGRectUnion(folderRectInStage, labelRectInStage);

                                    UIView *wrapper = [[UIView alloc] initWithFrame:folderBodyFrame];
                                    wrapper.userInteractionEnabled = NO;
                                    wrapper.backgroundColor = [UIColor clearColor];

                                    shell.frame = CGRectOffset(folderRectInStage,
                                                               -folderBodyFrame.origin.x,
                                                               -folderBodyFrame.origin.y);
                                    labelSnap.frame = CGRectOffset(labelRectInStage,
                                                                   -folderBodyFrame.origin.x,
                                                                   -folderBodyFrame.origin.y);
                                    labelSnap.userInteractionEnabled = NO;
                                    [wrapper addSubview:shell];
                                    [wrapper addSubview:labelSnap];
                                    folderBodySprite = wrapper;
                                }
                            }
                        }

                        [preparedSprites addObject:@{
                            @"view": iconView,
                            @"originalAlpha": @(iconView.alpha),
                            @"sprite": folderBodySprite,
                            @"frame": [NSValue valueWithCGRect:folderBodyFrame],
                            @"widget": @NO,
                            @"dock": @(isDock),
                            @"synthetic": @NO,
                            @"bundleID": @"",
                        }];

                        CGFloat fw = CGRectGetWidth(folderRectInStage);
                        CGFloat fh = CGRectGetHeight(folderRectInStage);
                        CGFloat inset = fw * 0.09;
                        CGFloat gap = fw * 0.04;
                        CGFloat miniSize = MAX(14.5, (MIN(fw, fh) - 2.0 * inset - 2.0 * gap) / 3.0);
                        CGFloat half = miniSize * 0.5;
                        CGFloat pitch = miniSize + gap;
                        CGPoint folderCenter = CGPointMake(CGRectGetMidX(folderRectInStage),
                                                           CGRectGetMidY(folderRectInStage));

                        for (NSUInteger k = 0; k < folderApps.count; k++) {
                            if (preparedSprites.count >= GB_MAX_BODIES) break;
                            id appIcon = folderApps[k];
                            UIImage *img = [self iconImageForSBIcon:appIcon
                                                         folderView:rootView
                                                        iconManager:iconManager
                                                    traitCollection:containerView.traitCollection
                                                       displayScale:displayScale];
                            if (!img || !img.CGImage) continue;

                            CGPoint center = folderCenter;
                            BOOL isPage2Plus = (k >= 9);
                            if (!isPage2Plus) {
                                NSUInteger col = k % 3;
                                NSUInteger row = k / 3;
                                center = CGPointMake(
                                    CGRectGetMinX(folderRectInStage) + inset + half + (CGFloat)col * pitch,
                                    CGRectGetMinY(folderRectInStage) + inset + half + (CGFloat)row * pitch);
                            } else {
                                NSUInteger extraIdx = k - 9;
                                double radius = (double)fw * 0.62 + (double)(extraIdx / 6) * (double)pitch * 0.72;
                                double theta = (double)extraIdx * 2.3999632297;
                                CGFloat cx = folderCenter.x + (CGFloat)(cos(theta) * radius);
                                CGFloat cy = folderCenter.y + (CGFloat)(sin(theta) * radius);
                                center = CGPointMake(
                                    MIN(MAX(cx, minX + half), maxX - half),
                                    MIN(MAX(cy, minY + half), maxY - half));
                            }

                            CGFloat dx = center.x - folderCenter.x;
                            CGFloat dy = center.y - folderCenter.y;
                            double dist = hypot(dx, dy);
                            double angle = (dist > 1.0) ? atan2(dy, dx) : ((double)k * 2.3999632297);
                            double speed = 90.0 + (double)(k % 4) * 20.0;
                            CGPoint impulse = CGPointMake((CGFloat)(cos(angle) * speed),
                                                          (CGFloat)(sin(angle) * speed - 70.0));
                            CGFloat omega = ((k % 2 == 0) ? 1.0 : -1.0) * 3.5;

                            CGRect miniFrame = CGRectMake(center.x - half, center.y - half, miniSize, miniSize);
                            UIView *miniSprite = [[UIView alloc] initWithFrame:miniFrame];
                            miniSprite.userInteractionEnabled = NO;
                            miniSprite.layer.contents = (__bridge id)img.CGImage;
                            miniSprite.layer.contentsScale = (img.scale > 0.0) ? img.scale : displayScale;
                            miniSprite.layer.contentsGravity = kCAGravityResizeAspect;

                            [preparedSprites addObject:@{
                                @"view": iconView,
                                @"originalAlpha": @(iconView.alpha),
                                @"sprite": miniSprite,
                                @"frame": [NSValue valueWithCGRect:miniFrame],
                                @"widget": @NO,
                                @"dock": @(isDock),
                                @"synthetic": @(isPage2Plus),
                                @"hasImpulse": @YES,
                                @"bundleID": GBBundleIDForIcon(appIcon) ?: @"",
                                @"ivx": @(impulse.x),
                                @"ivy": @(impulse.y),
                                @"iomega": @(omega),
                            }];
                        }
                        continue;
                    }
                }
            }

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
                @"originalAlpha": @(iconView.alpha),
                @"sprite": sprite,
                @"frame": [NSValue valueWithCGRect:stageSpriteFrame],
                @"widget": @(isWidget),
                @"dock": @(isDock),
            }];
        }
    } else if (mode == GBGravitySurfaceAppLibraryPods) {
        CGFloat searchBarMaxY = [self librarySearchBarMaxYInView:containerView] - stageBounds.origin.y;
        CGFloat visibleClipTop = (searchBarMaxY > minY && searchBarMaxY < 180.0)
            ? MAX(minY, searchBarMaxY - 4.0)
            : minY;

        NSMutableArray<NSDictionary *> *fullItems = [NSMutableArray array];
        NSMutableArray<NSDictionary *> *miniItems = [NSMutableArray array];
        NSMutableSet<NSString *> *seenIconKeys = [NSMutableSet set];
        NSMutableDictionary<NSString *, NSValue *> *visiblePodClusterCenters = [NSMutableDictionary dictionary];
        NSMutableDictionary<NSString *, NSValue *> *podFramesInStage = [NSMutableDictionary dictionary];
        double occupiedArea = 0.0;
        double fullSizeSum = 0.0;
        NSUInteger fullSizeCount = 0;
        double miniSizeSum = 0.0;
        NSUInteger miniSizeCount = 0;

        NSArray<SBIconListView *> *outerLists = [self collectIconListViewsInFolderView:podFolderView];
        for (SBIconListView *outerList in outerLists) {
            for (SBIconView *podIconView in [self allIconViewsInListView:outerList]) {
                id podIcon = [podIconView respondsToSelector:@selector(icon)] ? podIconView.icon : nil;
                CGRect podFrame = [podIconView convertRect:podIconView.bounds toView:containerView];
                CGRect podStageFrame = CGRectOffset(podFrame, -stageBounds.origin.x, -stageBounds.origin.y);
                if (podIcon) {
                    podFramesInStage[GBPointerKey(podIcon)] = [NSValue valueWithCGRect:podStageFrame];
                }

                if (podIconView.hidden || podIconView.alpha <= 0.01) continue;
                SBIconListView *innerList = [self innerIconListViewForPodIconView:podIconView];
                if (!innerList) continue;

                for (SBIconView *itemIconView in [self allIconViewsInListView:innerList]) {
                    if (itemIconView.hidden || itemIconView.alpha <= 0.01) continue;
                    [allDrawerIconViews addObject:itemIconView];
                    id itemIcon = [itemIconView respondsToSelector:@selector(icon)] ? itemIconView.icon : nil;

                    if ([self isLibraryAdditionalItemsIconView:itemIconView]) {
                        NSArray<NSDictionary *> *extracted =
                            [self extractMiniAppPreparedItemsForIconView:itemIconView
                                                         inContainerView:containerView
                                                             stageBounds:stageBounds];
                        NSUInteger extractedMiniCount = 0;
                        CGRect clusterBounds = CGRectNull;
                        for (NSDictionary *item in extracted) {
                            CGRect f = [item[@"frame"] CGRectValue];
                            occupiedArea += (double)f.size.width * (double)f.size.height;
                            if ([item[@"mini"] boolValue]) {
                                [miniItems addObject:item];
                                miniCount++;
                                extractedMiniCount++;
                                miniSizeSum += (double)(f.size.width + f.size.height) * 0.5;
                                miniSizeCount++;
                                clusterBounds = CGRectIsNull(clusterBounds) ? f : CGRectUnion(clusterBounds, f);
                            } else {
                                [fullItems addObject:item];
                            }
                        }

                        if (extracted.count > 0) {
                            if (!CGRectIsNull(clusterBounds) && podIcon) {
                                CGPoint center = CGPointMake(CGRectGetMidX(clusterBounds),
                                                             CGRectGetMidY(clusterBounds));
                                visiblePodClusterCenters[GBPointerKey(podIcon)] = [NSValue valueWithCGPoint:center];
                            }

                            id clusterFolder = nil;
                            if (itemIcon && [itemIcon respondsToSelector:@selector(folder)]) {
                                clusterFolder = [itemIcon folder];
                            }
                            if (!clusterFolder && podIcon && [podIcon respondsToSelector:@selector(category)]) {
                                id cat = [podIcon category];
                                if (cat && [cat respondsToSelector:@selector(compactPodAdditionalItemsFolder)]) {
                                    clusterFolder = ((SBHLibraryCategory *)cat).compactPodAdditionalItemsFolder;
                                }
                            }
                            if (clusterFolder) {
                                NSUInteger markLimit = (extractedMiniCount > 0) ? extractedMiniCount : 4;
                                NSUInteger marked = 0;
                                for (id leaf in [self allIconsInFolder:clusterFolder]) {
                                    if (![self isLaunchableAppIcon:leaf iconModel:iconModel]) continue;
                                    [seenIconKeys addObject:GBIconKeyForIcon(leaf)];
                                    marked++;
                                    if (marked >= markLimit) break;
                                }
                            }
                        }
                    } else {
                        CGRect spriteFrame = CGRectZero;
                        UIView *sprite = [self snapshotSpriteForIconView:itemIconView
                                                                isWidget:NO
                                                         inContainerView:containerView
                                                                outFrame:&spriteFrame];
                        if (!sprite) continue;
                        CGRect stageSpriteFrame = CGRectOffset(spriteFrame,
                                                               -stageBounds.origin.x, -stageBounds.origin.y);
                        if (!CGRectIntersectsRect((CGRect){CGPointZero, stageBounds.size}, stageSpriteFrame)) {
                            continue;
                        }
                        occupiedArea += (double)stageSpriteFrame.size.width * (double)stageSpriteFrame.size.height;
                        fullSizeSum += (double)(stageSpriteFrame.size.width + stageSpriteFrame.size.height) * 0.5;
                        fullSizeCount++;
                        if (itemIcon) {
                            [seenIconKeys addObject:GBIconKeyForIcon(itemIcon)];
                        }
                        [fullItems addObject:@{
                            @"view": itemIconView,
                            @"originalAlpha": @(itemIconView.alpha),
                            @"sprite": sprite,
                            @"frame": [NSValue valueWithCGRect:stageSpriteFrame],
                            @"widget": @NO,
                            @"dock": @NO,
                        }];
                    }
                }
            }
        }

        // Pass 2 & 3: Collect remaining installed apps from visible category folders + off-screen pods
        NSMutableArray<NSDictionary *> *extraBigItems = [NSMutableArray array];
        NSMutableArray<NSDictionary *> *extraMiniItems = [NSMutableArray array];
        if (_config.app_library_all_apps) {
            SBFolder *podsFolder = nil;
            if ([podFolderView respondsToSelector:@selector(folder)]) {
                podsFolder = podFolderView.folder;
            }
            if (!podsFolder && [libVC respondsToSelector:@selector(podFolderViewController)]) {
                SBHLibraryPodFolderController *podCtrl = libVC.podFolderViewController;
                if (podCtrl && [podCtrl respondsToSelector:@selector(folder)]) {
                    podsFolder = podCtrl.folder;
                }
            }
            if (!podsFolder && outerLists.count > 0 && [outerLists[0] respondsToSelector:@selector(model)]) {
                SBIconListModel *m = outerLists[0].model;
                if (m && [m respondsToSelector:@selector(folder)]) {
                    podsFolder = m.folder;
                }
            }

            NSArray *categoryIcons = [self allIconsInFolder:podsFolder];
            NSUInteger minVisibleCatIdx = NSNotFound;
            for (NSUInteger i = 0; i < categoryIcons.count; i++) {
                id catIcon = categoryIcons[i];
                NSString *ptrKey = GBPointerKey(catIcon);
                NSValue *fVal = podFramesInStage[ptrKey];
                if (visiblePodClusterCenters[ptrKey] != nil ||
                    (fVal != nil && CGRectIntersectsRect((CGRect){CGPointZero, stageBounds.size}, [fVal CGRectValue]))) {
                    minVisibleCatIdx = i;
                    break;
                }
            }

            NSMutableArray<NSDictionary *> *extraBigSpecs = [NSMutableArray array];
            NSMutableArray<NSDictionary *> *extraMiniSpecs = [NSMutableArray array];
            NSUInteger bigBudget = (fullItems.count + miniItems.count < GB_MAX_BODIES)
                ? (GB_MAX_BODIES - fullItems.count - miniItems.count)
                : 0;

            for (NSUInteger i = 0; i < categoryIcons.count; i++) {
                id catIcon = categoryIcons[i];
                NSString *ptrKey = GBPointerKey(catIcon);
                NSValue *clusterVal = visiblePodClusterCenters[ptrKey];
                NSValue *frameVal = podFramesInStage[ptrKey];

                NSInteger originKind = 2; // 0 = Folder spill, 1 = Top edge, 2 = Bottom edge
                CGPoint anchor = CGPointZero;
                if (clusterVal) {
                    originKind = 0;
                    anchor = [clusterVal CGPointValue];
                } else if (frameVal) {
                    CGRect pf = [frameVal CGRectValue];
                    if (CGRectGetMidY(pf) < visibleClipTop) {
                        originKind = 1;
                    } else if (CGRectGetMidY(pf) <= maxY) {
                        originKind = 0;
                        anchor = CGPointMake(CGRectGetMaxX(pf) - CGRectGetWidth(pf) * 0.25,
                                             CGRectGetMaxY(pf) - CGRectGetHeight(pf) * 0.25);
                    } else {
                        originKind = 2;
                    }
                } else if (minVisibleCatIdx != NSNotFound && i < minVisibleCatIdx) {
                    originKind = 1;
                } else {
                    originKind = 2;
                }

                NSMutableArray *catBig = [NSMutableArray array];
                NSMutableArray *catMini = [NSMutableArray array];
                [self collectCompactBigIcons:catBig overflowMiniIcons:catMini forCategoryIcon:catIcon iconModel:iconModel];

                for (id appIcon in catBig) {
                    if (extraBigSpecs.count >= bigBudget) break;
                    NSString *key = GBIconKeyForIcon(appIcon);
                    if ([seenIconKeys containsObject:key]) continue;
                    [seenIconKeys addObject:key];
                    [extraBigSpecs addObject:@{
                        @"icon": appIcon,
                        @"originKind": @(originKind == 0 ? 2 : originKind),
                        @"anchor": [NSValue valueWithCGPoint:anchor],
                    }];
                }
                for (id appIcon in catMini) {
                    if (extraMiniSpecs.count >= GB_MAX_BODIES) break;
                    NSString *key = GBIconKeyForIcon(appIcon);
                    if ([seenIconKeys containsObject:key]) continue;
                    [seenIconKeys addObject:key];
                    [extraMiniSpecs addObject:@{
                        @"icon": appIcon,
                        @"originKind": @(originKind),
                        @"anchor": [NSValue valueWithCGPoint:anchor],
                    }];
                }
            }

            // Fallback sweep only if podsFolder returned no categories
            if (categoryIcons.count == 0 && iconModel && [iconModel respondsToSelector:@selector(leafIcons)]) {
                NSArray *sortedLeafs = [[iconModel.leafIcons allObjects]
                    sortedArrayUsingComparator:^NSComparisonResult(id a, id b) {
                        return [GBIconKeyForIcon(a) compare:GBIconKeyForIcon(b)];
                    }];
                BOOL useBig = (sortedLeafs.count <= 40);
                for (id appIcon in sortedLeafs) {
                    if (![self isLaunchableAppIcon:appIcon iconModel:iconModel]) continue;
                    NSString *key = GBIconKeyForIcon(appIcon);
                    if ([seenIconKeys containsObject:key]) continue;
                    [seenIconKeys addObject:key];
                    NSDictionary *spec = @{
                        @"icon": appIcon,
                        @"originKind": @2,
                        @"anchor": [NSValue valueWithCGPoint:CGPointZero],
                    };
                    if (useBig && extraBigSpecs.count < bigBudget) {
                        [extraBigSpecs addObject:spec];
                    } else if (extraMiniSpecs.count < GB_MAX_BODIES) {
                        [extraMiniSpecs addObject:spec];
                    }
                }
            }

            // Trim extraMiniSpecs so total bodies <= GB_MAX_BODIES (prioritizing big apps)
            NSUInteger usedByBigAndVisible = fullItems.count + miniItems.count + extraBigSpecs.count;
            NSUInteger miniBudget = (usedByBigAndVisible < GB_MAX_BODIES)
                ? (GB_MAX_BODIES - usedByBigAndVisible)
                : 0;
            if (extraMiniSpecs.count > miniBudget) {
                [extraMiniSpecs removeObjectsInRange:NSMakeRange(miniBudget, extraMiniSpecs.count - miniBudget)];
            }

            // Pass 3A & 3B: Unified airspace budget (~44% filled) + non-overlapping placement
            CGRect spawnBounds = CGRectMake(minX, minY, maxX - minX, maxY - minY);
            NSMutableArray<NSValue *> *placedRects =
                [NSMutableArray arrayWithCapacity:(fullItems.count + miniItems.count +
                                                   extraBigSpecs.count + extraMiniSpecs.count)];
            for (NSDictionary *item in fullItems) {
                if (item[@"frame"]) [placedRects addObject:item[@"frame"]];
            }
            for (NSDictionary *item in miniItems) {
                if (item[@"frame"]) [placedRects addObject:item[@"frame"]];
            }

            double stageArea = (double)(maxX - minX) * (double)(maxY - minY);
            double remainingArea = (stageArea > 0.0) ? fmax(0.0, stageArea * 0.44 - occupiedArea) : 0.0;
            double weightedCount = (double)extraBigSpecs.count * 2.2 + (double)extraMiniSpecs.count * 1.0;

            if (extraBigSpecs.count > 0) {
                double measuredFullSize = (fullSizeCount > 0) ? (fullSizeSum / (double)fullSizeCount) : 60.0;
                CGFloat extraBigSize = (CGFloat)fmin(68.0, fmax(44.0, measuredFullSize));
                if (stageArea > 0.0) {
                    double bigBudgetArea = remainingArea * (((double)extraBigSpecs.count * 2.2) / fmax(1.0, weightedCount));
                    if (bigBudgetArea > 0.0) {
                        double fitSize = sqrt(bigBudgetArea / (double)extraBigSpecs.count);
                        if (fitSize < (double)extraBigSize) {
                            extraBigSize = (CGFloat)fmax(32.0, fitSize);
                        }
                    } else {
                        extraBigSize = 32.0;
                    }
                }
                CGFloat half = extraBigSize * 0.5;
                CGFloat pitch = extraBigSize + 8.0;
                NSUInteger colsAcross = MAX((NSUInteger)3, (NSUInteger)floor((maxX - minX - 8.0) / pitch));
                NSUInteger topIdx = 0;
                NSUInteger bottomIdx = 0;

                for (NSDictionary *spec in extraBigSpecs) {
                    id appIcon = spec[@"icon"];
                    NSInteger originKind = [spec[@"originKind"] integerValue];
                    CGPoint preferred = CGPointZero;
                    CGPoint impulse = CGPointZero;
                    CGFloat omega = 0.0;

                    if (originKind == 1) {
                        NSUInteger col = topIdx % colsAcross;
                        NSUInteger row = topIdx / colsAcross;
                        topIdx++;
                        preferred = CGPointMake(minX + 6.0 + half + (CGFloat)col * pitch,
                                                minY + 4.0 + half + (CGFloat)row * pitch);
                        impulse = CGPointMake(
                            ((topIdx % 2 == 0) ? 1.0 : -1.0) * (30.0 + (CGFloat)(topIdx % 4) * 16.0),
                            60.0 + (CGFloat)(topIdx % 4) * 26.0);
                        omega = ((topIdx % 2 == 0) ? 1.0 : -1.0) * 1.8;
                    } else {
                        NSUInteger col = bottomIdx % colsAcross;
                        NSUInteger row = bottomIdx / colsAcross;
                        bottomIdx++;
                        preferred = CGPointMake(minX + 6.0 + half + (CGFloat)col * pitch,
                                                maxY - 4.0 - half - (CGFloat)row * pitch);
                        impulse = CGPointMake(
                            ((bottomIdx % 2 == 0) ? 1.0 : -1.0) * (30.0 + (CGFloat)(bottomIdx % 4) * 20.0),
                            -(140.0 + (CGFloat)(bottomIdx % 5) * 30.0));
                        omega = ((bottomIdx % 2 == 0) ? 1.0 : -1.0) * 1.8;
                    }

                    CGPoint center = [self nonOverlappingSpawnCenterForPreferredPoint:preferred
                                                                                size:extraBigSize
                                                                              bounds:spawnBounds
                                                                         placedRects:placedRects];
                    NSDictionary *item = [self makeSyntheticExtraItemForIcon:appIcon
                                                                 folderView:podFolderView
                                                                iconManager:iconManager
                                                            traitCollection:containerView.traitCollection
                                                               displayScale:displayScale
                                                                     center:center
                                                                       size:extraBigSize
                                                                    impulse:impulse
                                                                      omega:omega];
                    if (item) {
                        [extraBigItems addObject:item];
                        extraBigCount++;
                        occupiedArea += (double)extraBigSize * (double)extraBigSize;
                    }
                }
            }

            // Pass 3B: Adaptive sizing, non-overlapping layout, and gentler impulses for overflow mini-apps
            if (extraMiniSpecs.count > 0) {
                double baseMiniSize = (miniSizeCount > 0) ? (miniSizeSum / (double)miniSizeCount) : 26.0;
                CGFloat extraMiniSize = (CGFloat)gb_library_extra_icon_size(
                    maxX - minX, maxY - minY, occupiedArea, extraMiniSpecs.count, baseMiniSize);
                CGFloat half = extraMiniSize * 0.5;
                CGFloat pitch = extraMiniSize + 4.0;
                NSUInteger colsAcross = MAX((NSUInteger)4, (NSUInteger)floor((maxX - minX - 8.0) / pitch));

                NSUInteger topIdx = 0;
                NSUInteger bottomIdx = 0;
                NSMutableDictionary<NSValue *, NSNumber *> *folderCounts = [NSMutableDictionary dictionary];

                for (NSDictionary *spec in extraMiniSpecs) {
                    id appIcon = spec[@"icon"];
                    NSInteger originKind = [spec[@"originKind"] integerValue];
                    CGPoint preferred = CGPointZero;
                    CGPoint impulse = CGPointZero;
                    CGFloat omega = 0.0;

                    if (originKind == 0) {
                        NSValue *anchorVal = spec[@"anchor"];
                        CGPoint anchor = [anchorVal CGPointValue];
                        NSUInteger n = [folderCounts[anchorVal] unsignedIntegerValue];
                        folderCounts[anchorVal] = @(n + 1);

                        double radius = (n == 0)
                            ? 0.0
                            : (pitch * 0.85 + (double)((n - 1) / 6) * pitch * 0.85);
                        double theta = (double)n * 2.3999632297;
                        preferred = CGPointMake(anchor.x + (CGFloat)(cos(theta) * radius),
                                                anchor.y + (CGFloat)(sin(theta) * radius));
                        double speed = 110.0 + (double)(n % 4) * 32.0;
                        impulse = CGPointMake((CGFloat)(cos(theta) * speed),
                                              (CGFloat)(sin(theta) * speed - 60.0));
                        omega = ((n % 2 == 0) ? 1.0 : -1.0) * 2.4;
                    } else if (originKind == 1) {
                        NSUInteger col = topIdx % colsAcross;
                        NSUInteger row = topIdx / colsAcross;
                        topIdx++;
                        preferred = CGPointMake(minX + 4.0 + half + (CGFloat)col * pitch,
                                                minY + 4.0 + half + (CGFloat)row * pitch);
                        impulse = CGPointMake(
                            ((topIdx % 2 == 0) ? 1.0 : -1.0) * (30.0 + (CGFloat)(topIdx % 4) * 20.0),
                            70.0 + (CGFloat)(topIdx % 5) * 22.0);
                        omega = ((topIdx % 2 == 0) ? 1.0 : -1.0) * 2.0;
                    } else {
                        NSUInteger col = bottomIdx % colsAcross;
                        NSUInteger row = bottomIdx / colsAcross;
                        bottomIdx++;
                        preferred = CGPointMake(minX + 4.0 + half + (CGFloat)col * pitch,
                                                maxY - 4.0 - half - (CGFloat)row * pitch);
                        impulse = CGPointMake(
                            ((bottomIdx % 2 == 0) ? 1.0 : -1.0) * (30.0 + (CGFloat)(bottomIdx % 5) * 24.0),
                            -(150.0 + (CGFloat)(bottomIdx % 5) * 28.0));
                        omega = ((bottomIdx % 2 == 0) ? 1.0 : -1.0) * 2.2;
                    }

                    CGPoint center = [self nonOverlappingSpawnCenterForPreferredPoint:preferred
                                                                                size:extraMiniSize
                                                                              bounds:spawnBounds
                                                                         placedRects:placedRects];
                    NSDictionary *item = [self makeSyntheticExtraItemForIcon:appIcon
                                                                 folderView:podFolderView
                                                                iconManager:iconManager
                                                            traitCollection:containerView.traitCollection
                                                               displayScale:displayScale
                                                                     center:center
                                                                       size:extraMiniSize
                                                                    impulse:impulse
                                                                      omega:omega];
                    if (item) {
                        [extraMiniItems addObject:item];
                        extraMiniCount++;
                    }
                }
            }
        }

        [preparedSprites addObjectsFromArray:fullItems];
        [preparedSprites addObjectsFromArray:extraBigItems];
        [preparedSprites addObjectsFromArray:miniItems];
        [preparedSprites addObjectsFromArray:extraMiniItems];
    } else if (mode == GBGravitySurfaceAppLibraryFolder) {
        NSMutableSet<NSString *> *seenIconKeys = [NSMutableSet set];
        double occupiedArea = 0.0;
        double fullSizeSum = 0.0;
        NSUInteger fullSizeCount = 0;
        NSArray<SBIconListView *> *folderLists = [self collectIconListViewsInFolderView:expandedFolderView];

        for (SBIconListView *folderList in folderLists) {
            for (SBIconView *itemIconView in [self allIconViewsInListView:folderList]) {
                if (itemIconView.hidden || itemIconView.alpha <= 0.01) continue;
                [allDrawerIconViews addObject:itemIconView];
                id itemIcon = [itemIconView respondsToSelector:@selector(icon)] ? itemIconView.icon : nil;
                CGRect spriteFrame = CGRectZero;
                UIView *sprite = [self snapshotSpriteForIconView:itemIconView
                                                        isWidget:NO
                                                 inContainerView:containerView
                                                        outFrame:&spriteFrame];
                if (!sprite) continue;
                CGRect stageSpriteFrame = CGRectOffset(spriteFrame,
                                                       -stageBounds.origin.x, -stageBounds.origin.y);
                if (!CGRectIntersectsRect((CGRect){CGPointZero, stageBounds.size}, stageSpriteFrame)) {
                    continue;
                }
                occupiedArea += (double)stageSpriteFrame.size.width * (double)stageSpriteFrame.size.height;
                fullSizeSum += (double)(stageSpriteFrame.size.width + stageSpriteFrame.size.height) * 0.5;
                fullSizeCount++;
                if (itemIcon) {
                    [seenIconKeys addObject:GBIconKeyForIcon(itemIcon)];
                }
                [preparedSprites addObject:@{
                    @"view": itemIconView,
                    @"originalAlpha": @(itemIconView.alpha),
                    @"sprite": sprite,
                    @"frame": [NSValue valueWithCGRect:stageSpriteFrame],
                    @"widget": @NO,
                    @"dock": @NO,
                }];
            }
        }

        if (_config.app_library_all_apps) {
            SBFolder *expandedFolder = nil;
            if ([expandedFolderView respondsToSelector:@selector(folder)]) {
                expandedFolder = expandedFolderView.folder;
            }
            if (!expandedFolder && [libVC respondsToSelector:@selector(podFolderViewController)]) {
                SBFolderController *inner = libVC.podFolderViewController.innerFolderController;
                if (inner && [inner respondsToSelector:@selector(folder)]) {
                    expandedFolder = inner.folder;
                }
            }
            if (!expandedFolder && folderLists.count > 0 && [folderLists[0] respondsToSelector:@selector(model)]) {
                SBIconListModel *m = folderLists[0].model;
                if (m && [m respondsToSelector:@selector(folder)]) {
                    expandedFolder = m.folder;
                }
            }

            NSMutableArray *extraIcons = [NSMutableArray array];
            for (id appIcon in [self allIconsInFolder:expandedFolder]) {
                if (preparedSprites.count + extraIcons.count >= GB_MAX_BODIES) break;
                if (![self isLaunchableAppIcon:appIcon iconModel:iconModel]) continue;
                NSString *key = GBIconKeyForIcon(appIcon);
                if ([seenIconKeys containsObject:key]) continue;
                [seenIconKeys addObject:key];
                [extraIcons addObject:appIcon];
            }
            if (extraIcons.count > 0) {
                CGRect spawnBounds = CGRectMake(minX, minY, maxX - minX, maxY - minY);
                NSMutableArray<NSValue *> *placedRects =
                    [NSMutableArray arrayWithCapacity:(preparedSprites.count + extraIcons.count)];
                for (NSDictionary *item in preparedSprites) {
                    if (item[@"frame"]) [placedRects addObject:item[@"frame"]];
                }

                double measuredFullSize = (fullSizeCount > 0) ? (fullSizeSum / (double)fullSizeCount) : 60.0;
                CGFloat extraSize = (CGFloat)fmin(68.0, fmax(40.0, measuredFullSize));
                double stageArea = (double)(maxX - minX) * (double)(maxY - minY);
                if (stageArea > 0.0) {
                    double maxBigArea = stageArea * 0.44 - occupiedArea;
                    if (maxBigArea > 0.0) {
                        double fitSize = sqrt(maxBigArea / (double)extraIcons.count);
                        if (fitSize < (double)extraSize) {
                            extraSize = (CGFloat)fmax(34.0, fitSize);
                        }
                    } else {
                        extraSize = 34.0;
                    }
                }
                CGFloat half = extraSize * 0.5;
                CGFloat pitch = extraSize + 8.0;
                NSUInteger colsAcross = MAX((NSUInteger)3, (NSUInteger)floor((maxX - minX - 8.0) / pitch));
                for (NSUInteger k = 0; k < extraIcons.count; k++) {
                    NSUInteger col = k % colsAcross;
                    NSUInteger row = k / colsAcross;
                    CGPoint preferred = CGPointMake(minX + 6.0 + half + (CGFloat)col * pitch,
                                                    maxY - 4.0 - half - (CGFloat)row * pitch);
                    CGPoint center = [self nonOverlappingSpawnCenterForPreferredPoint:preferred
                                                                                size:extraSize
                                                                              bounds:spawnBounds
                                                                         placedRects:placedRects];
                    CGPoint impulse = CGPointMake(
                        ((k % 2 == 0) ? 1.0 : -1.0) * (30.0 + (CGFloat)(k % 5) * 20.0),
                        -(140.0 + (CGFloat)(k % 5) * 25.0));
                    CGFloat omega = ((k % 2 == 0) ? 1.0 : -1.0) * 1.8;
                    NSDictionary *item = [self makeSyntheticExtraItemForIcon:extraIcons[k]
                                                                 folderView:expandedFolderView
                                                                iconManager:iconManager
                                                            traitCollection:containerView.traitCollection
                                                               displayScale:displayScale
                                                                     center:center
                                                                       size:extraSize
                                                                    impulse:impulse
                                                                      omega:omega];
                    if (item) {
                        [preparedSprites addObject:item];
                        extraBigCount++;
                    }
                }
            }
        }
    }

    if (preparedSprites.count == 0) return NO;

    CGFloat topCornerRadius = (minY <= 1.0) ? displayCornerRadius : 0.0;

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
    NSMutableArray<NSDictionary *> *pendingImpulses = [NSMutableArray array];
    NSMutableSet<UIView *> *trackedSourceSet = [NSMutableSet set];

    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    [containerView addSubview:stageView];
    for (NSDictionary *item in preparedSprites) {
        BOOL isSynthetic = [item[@"synthetic"] boolValue];
        SBIconView *iconView = isSynthetic ? nil : item[@"view"];
        UIView *sprite = item[@"sprite"];
        CGRect spriteFrame = [item[@"frame"] CGRectValue];
        BOOL isWidget = [item[@"widget"] boolValue];
        BOOL isDock = [item[@"dock"] boolValue];
        CGFloat origAlpha = [item[@"originalAlpha"] doubleValue];
        sprite.frame = spriteFrame;

        uintptr_t bodyID = (!isSynthetic && iconView)
            ? (uintptr_t)(__bridge void *)iconView
            : (uintptr_t)(__bridge void *)sprite;
        size_t idx = gb_world_add_body(&_world,
                                       bodyID,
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
        tracked.originalAlpha = origAlpha;
        tracked.bodyIndex = idx;
        tracked.isSynthetic = isSynthetic;
        tracked.bundleIdentifier = item[@"bundleID"];
        [_trackedBodies addObject:tracked];

        if (!isSynthetic && iconView) {
            iconView.alpha = 0.0;
            [trackedSourceSet addObject:iconView];
        }
        if (isSynthetic || [item[@"hasImpulse"] boolValue]) {
            [pendingImpulses addObject:@{
                @"idx": @(idx),
                @"ivx": item[@"ivx"] ?: @0,
                @"ivy": item[@"ivy"] ?: @0,
                @"iomega": item[@"iomega"] ?: @0,
            }];
        }

        if (isDock) dockCount++;
        else pageCount++;
    }
    for (UIView *drawerView in allDrawerIconViews) {
        if (![trackedSourceSet containsObject:drawerView]) {
            [self hideExtraSourceViewWhileActive:drawerView];
        }
    }
    [CATransaction commit];

    if (_trackedBodies.count == 0) {
        [self restoreAllSourceAlphasAndCleanupStage:stageView bodies:@[]];
        return NO;
    }

    if (rootView && [rootView respondsToSelector:@selector(scrollView)]) {
        [self disableScrollViewWhileActive:rootView.scrollView];
    }
    if (podFolderView) {
        if ([podFolderView respondsToSelector:@selector(podScrollView)]) {
            [self disableScrollViewWhileActive:podFolderView.podScrollView];
        }
        if ([podFolderView respondsToSelector:@selector(scrollView)]) {
            [self disableScrollViewWhileActive:podFolderView.scrollView];
        }
    }
    if (expandedFolderView && [expandedFolderView respondsToSelector:@selector(scrollView)]) {
        [self disableScrollViewWhileActive:expandedFolderView.scrollView];
    }

    _stageView = stageView;
    _activeContainerView = containerView;
    _activeInLibrary = (mode != GBGravitySurfaceHomeScreen);
    _stageGeneration++;
    if (_activeInLibrary) {
        [self fadeOutAppLibraryChromeAndBackdropForContainerView:containerView stageView:stageView];
    }
    [self cancelCompetingLongPressRecognizersInView:containerView];

    if (_config.explosion_force > 1.0) {
        gb_world_apply_scatter_impulse(&_world, _config.explosion_force);
    }
    for (NSDictionary *imp in pendingImpulses) {
        gb_world_nudge_body(&_world,
                            [imp[@"idx"] unsignedIntegerValue],
                            [imp[@"ivx"] doubleValue],
                            [imp[@"ivy"] doubleValue],
                            [imp[@"iomega"] doubleValue]);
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

    if (mode == GBGravitySurfaceAppLibraryPods) {
        [self logDiagnostic:@"Activated App Library Pods stage (%lu visible big + %lu off-screen big + %lu visible mini + %lu extra mini) stage=%@ minY=%.1f maxY=%.1f in %@",
         (unsigned long)(pageCount - miniCount - extraBigCount - extraMiniCount),
         (unsigned long)extraBigCount,
         (unsigned long)miniCount,
         (unsigned long)extraMiniCount,
         NSStringFromCGRect(stageBounds), minY, maxY, NSStringFromClass(containerView.class)];
    } else if (mode == GBGravitySurfaceAppLibraryFolder) {
        [self logDiagnostic:@"Activated App Library Folder stage (%lu visible + %lu extra apps) stage=%@ minY=%.1f maxY=%.1f in %@",
         (unsigned long)(pageCount - extraBigCount), (unsigned long)extraBigCount,
         NSStringFromCGRect(stageBounds), minY, maxY, NSStringFromClass(containerView.class)];
    } else {
        [self logDiagnostic:@"Activated GPU stage (%lu page + %lu dock) stage=%@ minY=%.1f maxY=%.1f cornerR=%.1f in %@",
         (unsigned long)pageCount, (unsigned long)dockCount,
         NSStringFromCGRect(stageBounds), minY, maxY, bottomCornerRadius, NSStringFromClass(containerView.class)];
    }
    return YES;
}

- (void)deactivateAnimated:(BOOL)animated {
    if (!_active && !_stageView && _trackedBodies.count == 0 && _extraHiddenViews.count == 0 &&
        _fadedLibraryViews.count == 0 && !_hadSavedContainerBackgroundColor) {
        return;
    }

    UIView *hudParent = _activeContainerView;
    _active = NO;
    _activeInLibrary = NO;
    _stageGeneration++;
    NSUInteger cleanupGeneration = _stageGeneration;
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

    [self restoreDisabledScrollViews];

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

    NSArray<UIView *> *fadedViewsToRestore = [_fadedLibraryViews copy];
    NSArray<NSNumber *> *fadedAlphasToRestore = [_fadedLibraryAlphas copy];
    UIView *bgViewToRestore = _hadSavedContainerBackgroundColor ? _fadedContainerView : nil;
    UIColor *bgColorToRestore = _savedContainerBackgroundColor;

    if (fadedViewsToRestore.count > 0 || bgViewToRestore != nil) {
        [UIView animateWithDuration:0.34
                              delay:0.0
                            options:(UIViewAnimationOptionCurveEaseOut |
                                     UIViewAnimationOptionAllowUserInteraction |
                                     UIViewAnimationOptionBeginFromCurrentState)
                         animations:^{
            NSUInteger fCount = MIN(fadedViewsToRestore.count, fadedAlphasToRestore.count);
            for (NSUInteger i = 0; i < fCount; i++) {
                fadedViewsToRestore[i].alpha = [fadedAlphasToRestore[i] doubleValue];
            }
            if (bgViewToRestore) {
                bgViewToRestore.backgroundColor = bgColorToRestore;
            }
        }
                         completion:nil];
    }

    [UIView animateWithDuration:0.42
                          delay:0.0
         usingSpringWithDamping:0.82
          initialSpringVelocity:0.80
                        options:UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionBeginFromCurrentState
                     animations:^{
        for (GBTrackedBody *tracked in bodiesToReset) {
            tracked.spriteView.layer.affineTransform = CGAffineTransformIdentity;
            if (tracked.isSynthetic) {
                tracked.spriteView.alpha = 0.0;
            }
        }
    }
                     completion:^(__unused BOOL finished) {
        if (self->_stageGeneration == cleanupGeneration) {
            [self restoreAllSourceAlphasAndCleanupStage:stageToCleanup bodies:bodiesToReset];
        } else if (stageToCleanup) {
            [stageToCleanup removeFromSuperview];
        }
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

    if (_touchTracks.count > 0) {
        CFTimeInterval touchNow = CACurrentMediaTime();
        for (GBTouchTrack *track in _touchTracks.allValues) {
            if (track.isFieldActive) {
                gb_world_set_field_touch(&_world, track.touchId, true,
                                         track.lastPoint.x, track.lastPoint.y,
                                         [self fieldStrengthForTrack:track now:touchNow], 44.0);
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

- (double)fieldStrengthForTrack:(GBTouchTrack *)track now:(CFTimeInterval)now {
    CFTimeInterval holdSeconds = (track && now > track.startTime) ? (now - track.startTime) : 0.0;
    double forceScale = track
        ? gb_touch_force_scale(track.lastForce, track.maxForce, holdSeconds, track.majorRadius)
        : 1.30;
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
    track.lastForce = touch.force;
    track.maxForce = touch.maximumPossibleForce;
    track.majorRadius = touch.majorRadius;

    if (_config.touch_mode == GBTouchModeTapBlast) {
        double blastScale = gb_touch_blast_scale(touch.force, touch.maximumPossibleForce, touch.majorRadius);
        gb_world_apply_blast_at(&_world, point.x, point.y, 850.0 * _config.finger_force * blastScale);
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
            track.isFieldActive = YES;
            gb_world_set_field_touch(&_world, touchId, true, point.x, point.y,
                                     [self fieldStrengthForTrack:track now:now], 44.0);
        }
    } else {
        track.isFieldActive = YES;
        gb_world_set_field_touch(&_world, touchId, true, point.x, point.y,
                                 [self fieldStrengthForTrack:track now:now], 44.0);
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
    track.lastForce = touch.force;
    track.maxForce = touch.maximumPossibleForce;
    track.majorRadius = touch.majorRadius;

    if (track.isGrabbing) {
        gb_world_move_grab_touch(&_world, touchId, point.x, point.y, dt);
    } else if (_config.touch_mode == GBTouchModeAttract || _config.touch_mode == GBTouchModeRepel ||
               (_config.touch_mode == GBTouchModeGrab && _config.finger_gravity)) {
        track.isFieldActive = YES;
        gb_world_set_field_touch(&_world, touchId, true, point.x, point.y,
                                 [self fieldStrengthForTrack:track now:now], 44.0);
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
    track.isFieldActive = NO;

    if (track.isGrabbing) {
        gb_world_end_grab_touch(&_world, touchId);
    }
    gb_world_set_field_touch(&_world, touchId, false, 0.0, 0.0, 0.0, 44.0);

    if (!cancelled && _active &&
        _config.touch_mode == GBTouchModeGrab &&
        !track.isGrabbing &&
        track.grabbedBodyIndex == NSNotFound &&
        track.maxTravel < 12.0 &&
        (now - track.startTime) < 0.18 &&
        _config.wallpaper_tap_trigger == GBWallpaperTapOff) {
        double blastScale = gb_touch_blast_scale(track.lastForce, track.maxForce, track.majorRadius);
        gb_world_apply_blast_at(&_world, point.x, point.y, 460.0 * _config.finger_force * blastScale);
        if (_config.impact_haptics) {
            [_impactGenerator impactOccurredWithIntensity:0.35];
        }
        return;
    }

    if (!cancelled && _active &&
        (_config.touch_mode == GBTouchModeGrab || _config.touch_mode == GBTouchModeOff) &&
        track.grabbedBodyIndex != NSNotFound &&
        track.grabbedBodyIndex < _world.body_count &&
        track.maxTravel < 10.0 && (now - track.startTime) < 0.22) {
        GBTrackedBody *hitTracked = nil;
        for (GBTrackedBody *tracked in _trackedBodies) {
            if (tracked.bodyIndex == track.grabbedBodyIndex) {
                hitTracked = tracked;
                break;
            }
        }
        SBIconView *iconView = (SBIconView *)hitTracked.sourceIconView;
        if (hitTracked) {
            if (_config.allow_app_launch) {
                if (hitTracked.bundleIdentifier.length > 0 &&
                    (hitTracked.isSynthetic || [self isIconViewFolder:iconView])) {
                    NSString *bundleID = [hitTracked.bundleIdentifier copy];
                    [self deactivateAnimated:NO];
                    if ([UIApplication.sharedApplication respondsToSelector:@selector(launchApplicationWithIdentifier:suspended:)]) {
                        [UIApplication.sharedApplication launchApplicationWithIdentifier:bundleID suspended:NO];
                    }
                } else if (iconView) {
                    id delegate = [iconView respondsToSelector:@selector(delegate)] ? iconView.delegate : nil;
                    [self deactivateAnimated:NO];
                    if (delegate && [delegate respondsToSelector:@selector(iconTapped:)]) {
                        [delegate iconTapped:iconView];
                    }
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
        if (!_active && [self currentActivatableSurfaceMode] == GBGravitySurfaceNone) {
            return NO;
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

    if (!_active && host) {
        Class rootFolderViewClass = NSClassFromString(@"SBRootFolderView");
        BOOL hostIsRootFolder = rootFolderViewClass && [host isKindOfClass:rootFolderViewClass];
        BOOL libraryVisible = ([self visibleLibraryViewController] != nil);
        if (hostIsRootFolder && libraryVisible) {
            return NO;
        }
        if (!hostIsRootFolder && !libraryVisible) {
            return NO;
        }
        if (!hostIsRootFolder && [self currentActivatableSurfaceMode] == GBGravitySurfaceNone) {
            return NO;
        }
    }

    if (_active && _stageView) {
        if ([gestureRecognizer isKindOfClass:[UILongPressGestureRecognizer class]] &&
            ![self isStatusBarGestureRecognizer:gestureRecognizer]) {
            BOOL fieldModeActive = (_config.touch_mode == GBTouchModeAttract ||
                                    _config.touch_mode == GBTouchModeRepel ||
                                    (_config.touch_mode == GBTouchModeGrab && _config.finger_gravity));
            BOOL hasOtherTrigger = (_config.status_bar_trigger != GBStatusBarTriggerOff ||
                                    _config.shake_to_toggle ||
                                    _config.wallpaper_tap_trigger != GBWallpaperTapOff);
            if (fieldModeActive && hasOtherTrigger) {
                return NO;
            }
        }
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
                [cursor isKindOfClass:[UISearchBar class]] ||
                [cursor isKindOfClass:[UITextField class]] ||
                [clsName containsString:@"SearchPill"] ||
                [clsName containsString:@"SearchButton"] ||
                [clsName containsString:@"SearchBar"] ||
                [clsName containsString:@"SearchTextField"] ||
                [clsName containsString:@"PodBackground"] ||
                [clsName containsString:@"LibraryCategoryIcon"]) {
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
