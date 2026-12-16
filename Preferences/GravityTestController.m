#import <CoreFoundation/CoreFoundation.h>
#import <CoreMotion/CoreMotion.h>
#import <Preferences/PSViewController.h>
#import <QuartzCore/QuartzCore.h>
#import <UIKit/UIKit.h>

#include <math.h>
#include <string.h>

#include "../Core/GravityConfig.h"
#include "../Core/PhysicsWorld.h"
#include "../Core/Preferences.h"

@protocol GBSandboxViewTouchDelegate <NSObject>
- (void)sandboxBeganTouch:(UITouch *)touch atPoint:(CGPoint)point;
- (void)sandboxMovedTouch:(UITouch *)touch atPoint:(CGPoint)point;
- (void)sandboxEndedTouch:(UITouch *)touch;
@end

@interface GBSandboxView : UIView
@property (nonatomic, weak) id<GBSandboxViewTouchDelegate> touchDelegate;
@end

@implementation GBSandboxView

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.multipleTouchEnabled = YES;
    }
    return self;
}

- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    (void)event;
    for (UITouch *touch in touches) {
        [self.touchDelegate sandboxBeganTouch:touch atPoint:[touch locationInView:self]];
    }
}

- (void)touchesMoved:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    (void)event;
    for (UITouch *touch in touches) {
        [self.touchDelegate sandboxMovedTouch:touch atPoint:[touch locationInView:self]];
    }
}

- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    (void)event;
    for (UITouch *touch in touches) {
        [self.touchDelegate sandboxEndedTouch:touch];
    }
}

- (void)touchesCancelled:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    (void)event;
    for (UITouch *touch in touches) {
        [self.touchDelegate sandboxEndedTouch:touch];
    }
}

@end

@interface GBSandboxScrollView : UIScrollView
@end

@implementation GBSandboxScrollView

- (BOOL)touchesShouldCancelInContentView:(UIView *)view {
    for (UIView *cursor = view; cursor && cursor != self; cursor = cursor.superview) {
        if ([cursor isKindOfClass:[GBSandboxView class]]) return NO;
    }
    return [super touchesShouldCancelInContentView:view];
}

@end

@interface GBGravityTestController : PSViewController <GBSandboxViewTouchDelegate>
@end

@implementation GBGravityTestController {
    GBSandboxView *_sandboxView;
    NSMutableArray<UIView *> *_tileViews;
    CALayer * __unsafe_unretained _renderLayers[GB_MAX_BODIES];
    NSMutableDictionary<NSNumber *, NSNumber *> *_touchLastTimestamps;
    NSMutableDictionary<NSNumber *, NSMutableDictionary *> *_touchStates;
    NSMutableSet<NSNumber *> *_grabbingTouches;
    UILabel *_statusLabel;
    UIButton *_toggleButton;

    GBPhysicsWorld _world;
    GBConfig _config;
    BOOL _simulationRunning;
    BOOL _layoutBuilt;

    CMMotionManager *_motionManager;
    CADisplayLink *_displayLink;
    CFTimeInterval _lastTimestamp;
    CFTimeInterval _lastHapticTimestamp;
    UIImpactFeedbackGenerator *_impactGenerator;
}

static BOOL GBSandboxBoolPref(CFStringRef key, BOOL fallback) {
    CFPropertyListRef value = CFPreferencesCopyAppValue(key, GBPreferencesDomain);
    if (!value) return fallback;
    BOOL result = (CFGetTypeID(value) == CFBooleanGetTypeID())
        ? CFBooleanGetValue((CFBooleanRef)value)
        : fallback;
    CFRelease(value);
    return result;
}

static NSInteger GBSandboxIntPref(CFStringRef key, NSInteger fallback) {
    CFPropertyListRef value = CFPreferencesCopyAppValue(key, GBPreferencesDomain);
    if (!value) return fallback;
    NSInteger result = fallback;
    if (CFGetTypeID(value) == CFNumberGetTypeID()) {
        CFNumberGetValue((CFNumberRef)value, kCFNumberNSIntegerType, &result);
    }
    CFRelease(value);
    return result;
}

static double GBSandboxDoublePref(CFStringRef key, double fallback) {
    CFPropertyListRef value = CFPreferencesCopyAppValue(key, GBPreferencesDomain);
    if (!value) return fallback;
    double result = fallback;
    if (CFGetTypeID(value) == CFNumberGetTypeID()) {
        CFNumberGetValue((CFNumberRef)value, kCFNumberDoubleType, &result);
    }
    CFRelease(value);
    return result;
}

- (void)loadLiveConfig {
    CFPreferencesAppSynchronize(GBPreferencesDomain);
    GBConfig cfg = gb_config_default();
    cfg.gravity_mode = (GBGravityMode)GBSandboxIntPref(GBKeyGravityMode, cfg.gravity_mode);
    cfg.gravity_strength = GBSandboxDoublePref(GBKeyGravityStrength, cfg.gravity_strength);
    cfg.bounciness = GBSandboxDoublePref(GBKeyBounciness, cfg.bounciness);
    cfg.friction = GBSandboxDoublePref(GBKeyFriction, cfg.friction);
    cfg.air_resistance = GBSandboxDoublePref(GBKeyAirResistance, cfg.air_resistance);
    cfg.explosion_force = GBSandboxDoublePref(GBKeyExplosionForce, cfg.explosion_force);
    cfg.allow_rotation = GBSandboxBoolPref(GBKeyAllowRotation, cfg.allow_rotation);
    cfg.finger_gravity = GBSandboxBoolPref(GBKeyFingerGravity, cfg.finger_gravity);
    cfg.finger_force = GBSandboxDoublePref(GBKeyFingerForce, cfg.finger_force);
    cfg.touch_mode = (GBTouchMode)GBSandboxIntPref(GBKeyTouchMode, cfg.touch_mode);
    cfg.impact_haptics = GBSandboxBoolPref(GBKeyImpactHaptics, cfg.impact_haptics);
    _config = gb_config_clamp(cfg);
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Test Gravity";
    self.view.backgroundColor = UIColor.systemGroupedBackgroundColor;

    [self loadLiveConfig];
    _tileViews = [NSMutableArray array];
    _touchLastTimestamps = [NSMutableDictionary dictionary];
    _touchStates = [NSMutableDictionary dictionary];
    _grabbingTouches = [NSMutableSet set];
    _motionManager = [[CMMotionManager alloc] init];
    _lastHapticTimestamp = -10.0;

    GBSandboxScrollView *scroll = [[GBSandboxScrollView alloc] initWithFrame:CGRectZero];
    scroll.translatesAutoresizingMaskIntoConstraints = NO;
    scroll.alwaysBounceVertical = YES;
    [self.view addSubview:scroll];

    UIStackView *stack = [[UIStackView alloc] init];
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = 14.0;
    [scroll addSubview:stack];

    UILabel *intro = [[UILabel alloc] init];
    intro.numberOfLines = 0;
    intro.font = [UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];
    intro.textColor = UIColor.secondaryLabelColor;
    intro.text = @"Tap Drop Icons (or tilt/jolt your device) to preview your live Gravity Mode, bounciness, air resistance, explosion force, and Touch Mode settings.";

    _sandboxView = [[GBSandboxView alloc] initWithFrame:CGRectZero];
    _sandboxView.translatesAutoresizingMaskIntoConstraints = NO;
    _sandboxView.touchDelegate = self;
    _sandboxView.backgroundColor = [UIColor colorWithRed:0.11 green:0.12 blue:0.14 alpha:1.0];
    _sandboxView.layer.cornerRadius = 24.0;
    _sandboxView.layer.cornerCurve = kCACornerCurveContinuous;
    CGFloat displayScale = self.traitCollection.displayScale;
    if (displayScale <= 0.0) displayScale = 2.0;
    _sandboxView.layer.borderWidth = 1.0 / displayScale;
    _sandboxView.layer.borderColor = UIColor.separatorColor.CGColor;
    _sandboxView.clipsToBounds = YES;

    UIStackView *buttons = [[UIStackView alloc] init];
    buttons.axis = UILayoutConstraintAxisHorizontal;
    buttons.spacing = 12.0;
    buttons.distribution = UIStackViewDistributionFillEqually;

    UIButtonConfiguration *toggleCfg = [UIButtonConfiguration filledButtonConfiguration];
    toggleCfg.title = @"Drop Icons";
    toggleCfg.baseBackgroundColor = [UIColor colorWithRed:1.0 green:0.54 blue:0.24 alpha:1.0];
    toggleCfg.baseForegroundColor = UIColor.whiteColor;
    toggleCfg.cornerStyle = UIButtonConfigurationCornerStyleLarge;
    __weak typeof(self) weakSelf = self;
    _toggleButton = [UIButton buttonWithConfiguration:toggleCfg
                                        primaryAction:[UIAction actionWithHandler:^(__unused UIAction *a) {
        [weakSelf toggleSimulation];
    }]];

    UIButtonConfiguration *resetCfg = [UIButtonConfiguration tintedButtonConfiguration];
    resetCfg.title = @"Reset Grid";
    resetCfg.cornerStyle = UIButtonConfigurationCornerStyleLarge;
    UIButton *resetButton = [UIButton buttonWithConfiguration:resetCfg
                                                primaryAction:[UIAction actionWithHandler:^(__unused UIAction *a) {
        [weakSelf stopSimulationAnimated:YES];
    }]];

    [buttons addArrangedSubview:_toggleButton];
    [buttons addArrangedSubview:resetButton];

    _statusLabel = [[UILabel alloc] init];
    _statusLabel.font = [UIFont monospacedDigitSystemFontOfSize:13.0 weight:UIFontWeightMedium];
    _statusLabel.textColor = UIColor.secondaryLabelColor;
    _statusLabel.textAlignment = NSTextAlignmentCenter;
    _statusLabel.text = @"Resting grid — tap Drop Icons to simulate";

    [stack addArrangedSubview:intro];
    [stack addArrangedSubview:_sandboxView];
    [stack addArrangedSubview:buttons];
    [stack addArrangedSubview:_statusLabel];

    [NSLayoutConstraint activateConstraints:@[
        [scroll.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [scroll.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [scroll.topAnchor constraintEqualToAnchor:self.view.topAnchor],
        [scroll.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],

        [stack.leadingAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.leadingAnchor constant:16.0],
        [stack.trailingAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.trailingAnchor constant:-16.0],
        [stack.topAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.topAnchor constant:16.0],
        [stack.bottomAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.bottomAnchor constant:-24.0],
        [stack.widthAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.widthAnchor constant:-32.0],

        [_sandboxView.heightAnchor constraintEqualToConstant:380.0],
    ]];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    if (!_layoutBuilt && CGRectGetWidth(_sandboxView.bounds) > 100.0) {
        _layoutBuilt = YES;
        [self buildSampleTiles];
    }
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self loadLiveConfig];
    gb_world_set_material(&_world, _config.bounciness, _config.friction, _config.allow_rotation);
    gb_world_set_damping(&_world, _config.air_resistance);
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    [self stopSimulationAnimated:NO];
}

- (void)buildSampleTiles {
    for (UIView *v in _tileViews) [v removeFromSuperview];
    [_tileViews removeAllObjects];
    memset(_renderLayers, 0, sizeof(_renderLayers));

    CGFloat w = CGRectGetWidth(_sandboxView.bounds);
    CGFloat h = CGRectGetHeight(_sandboxView.bounds);
    gb_world_init(&_world, (GBWorldBounds){6.0, 6.0, w - 6.0, h - 6.0});
    gb_world_set_corner_radii(&_world, 18.0, 18.0);
    gb_world_set_material(&_world, _config.bounciness, _config.friction, _config.allow_rotation);
    gb_world_set_damping(&_world, _config.air_resistance);

    NSArray<UIColor *> *palette = @[
        [UIColor colorWithRed:1.00 green:0.54 blue:0.24 alpha:1.0],
        [UIColor colorWithRed:0.29 green:0.58 blue:1.00 alpha:1.0],
        [UIColor colorWithRed:0.20 green:0.78 blue:0.47 alpha:1.0],
        [UIColor colorWithRed:0.96 green:0.32 blue:0.42 alpha:1.0],
        [UIColor colorWithRed:0.68 green:0.44 blue:0.98 alpha:1.0],
        [UIColor colorWithRed:0.98 green:0.75 blue:0.22 alpha:1.0],
        [UIColor colorWithRed:0.22 green:0.78 blue:0.86 alpha:1.0],
        [UIColor colorWithRed:0.96 green:0.45 blue:0.72 alpha:1.0],
    ];

    CGFloat pad = 20.0;
    CGFloat cols = 4.0;
    CGFloat cellW = (w - pad * 2.0) / cols;
    CGFloat iconSize = MIN(52.0, cellW - 14.0);
    CGFloat widgetSize = iconSize * 2.0 + (cellW - iconSize);

    UIView *widget = [[UIView alloc] initWithFrame:CGRectMake(0, 0, widgetSize, widgetSize)];
    widget.center = CGPointMake(pad + cellW, pad + cellW * 0.85);
    widget.backgroundColor = [UIColor colorWithWhite:0.22 alpha:1.0];
    widget.layer.cornerRadius = 18.0;
    widget.layer.cornerCurve = kCACornerCurveContinuous;
    widget.layer.borderWidth = 1.0;
    widget.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.12].CGColor;
    UILabel *wLabel = [[UILabel alloc] initWithFrame:widget.bounds];
    wLabel.text = @"Widget";
    wLabel.textAlignment = NSTextAlignmentCenter;
    wLabel.font = [UIFont systemFontOfSize:13.0 weight:UIFontWeightSemibold];
    wLabel.textColor = [UIColor colorWithWhite:0.88 alpha:1.0];
    [widget addSubview:wLabel];
    [_sandboxView addSubview:widget];
    [_tileViews addObject:widget];
    size_t wIdx = gb_world_add_body(&_world, (uintptr_t)(__bridge void *)widget,
                                    widget.center.x, widget.center.y,
                                    widgetSize * 0.49, widgetSize * 0.49, true, false);
    if (wIdx != SIZE_MAX) _renderLayers[wIdx] = widget.layer;

    int colorIdx = 0;
    for (int r = 0; r < 3; r++) {
        for (int c = 0; c < 4; c++) {
            if (r < 2 && c < 2) continue;
            UIView *tile = [[UIView alloc] initWithFrame:CGRectMake(0, 0, iconSize, iconSize)];
            tile.center = CGPointMake(pad + (c + 0.5) * cellW, pad + (r + 0.35) * cellW);
            tile.backgroundColor = palette[(NSUInteger)(colorIdx++ % palette.count)];
            tile.layer.cornerRadius = iconSize * 0.24;
            tile.layer.cornerCurve = kCACornerCurveContinuous;
            [_sandboxView addSubview:tile];
            [_tileViews addObject:tile];
            size_t idx = gb_world_add_body(&_world, (uintptr_t)(__bridge void *)tile,
                                           tile.center.x, tile.center.y,
                                           iconSize * 0.49, iconSize * 0.49, false, false);
            if (idx != SIZE_MAX) _renderLayers[idx] = tile.layer;
        }
    }
}

- (void)toggleSimulation {
    if (_simulationRunning) {
        [self stopSimulationAnimated:YES];
    } else {
        [self startSimulation];
    }
}

- (void)startSimulation {
    if (_simulationRunning) return;
    [self loadLiveConfig];
    [self buildSampleTiles];

    double scale = gb_gravity_accel_pts_per_sec2(_config.gravity_strength);
    if (_config.gravity_mode == GBGravityModeFixedUp) {
        gb_world_set_gravity(&_world, 0.0, -scale);
    } else if (_config.gravity_mode == GBGravityModeZeroG) {
        gb_world_set_gravity(&_world, 0.0, 0.0);
    } else {
        gb_world_set_gravity(&_world, 0.0, scale);
    }
    if (_config.explosion_force > 1.0) {
        gb_world_apply_scatter_impulse(&_world, _config.explosion_force);
    }

    _simulationRunning = YES;
    _lastTimestamp = 0.0;

    UIButtonConfiguration *cfg = _toggleButton.configuration;
    cfg.title = @"Reset";
    _toggleButton.configuration = cfg;
    _statusLabel.text = @"Simulating — tilt, drag, or fling tiles";

    if ((_config.gravity_mode == GBGravityModeMotion || _config.gravity_mode == GBGravityModeTiltOnly) &&
        _motionManager.isDeviceMotionAvailable) {
        _motionManager.deviceMotionUpdateInterval = 1.0 / 60.0;
        [_motionManager startDeviceMotionUpdates];
    }

    if (_config.impact_haptics && !_impactGenerator) {
        _impactGenerator = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight];
    }

    _displayLink = [CADisplayLink displayLinkWithTarget:self selector:@selector(step:)];
    if (@available(iOS 15.0, *)) {
        _displayLink.preferredFrameRateRange = CAFrameRateRangeMake(60.0, 120.0, 120.0);
    }
    [_displayLink addToRunLoop:[NSRunLoop mainRunLoop] forMode:NSRunLoopCommonModes];
}

- (void)stopSimulationAnimated:(BOOL)animated {
    _simulationRunning = NO;
    if (_displayLink) {
        [_displayLink invalidate];
        _displayLink = nil;
    }
    if (_motionManager.isDeviceMotionActive) {
        [_motionManager stopDeviceMotionUpdates];
    }
    gb_world_clear_grabs(&_world);
    gb_world_clear_fields(&_world);
    [_touchLastTimestamps removeAllObjects];
    [_touchStates removeAllObjects];
    [_grabbingTouches removeAllObjects];

    UIButtonConfiguration *cfg = _toggleButton.configuration;
    cfg.title = @"Drop Icons";
    _toggleButton.configuration = cfg;
    _statusLabel.text = @"Resting grid — tap Drop Icons to simulate";

    void (^reset)(void) = ^{
        for (UIView *v in self->_tileViews) {
            v.layer.affineTransform = CGAffineTransformIdentity;
        }
    };
    if (animated) {
        [UIView animateWithDuration:0.50
                              delay:0.0
             usingSpringWithDamping:0.80
              initialSpringVelocity:0.75
                            options:UIViewAnimationOptionBeginFromCurrentState
                         animations:reset
                         completion:nil];
    } else {
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        reset();
        [CATransaction commit];
    }
}

- (void)step:(CADisplayLink *)link {
    if (!_simulationRunning) return;
    CFTimeInterval now = link.timestamp;
    if (_lastTimestamp <= 0.0) {
        _lastTimestamp = now;
        return;
    }
    double dt = now - _lastTimestamp;
    _lastTimestamp = now;
    if (dt <= 0.0) return;

    if (_motionManager.isDeviceMotionActive) {
        CMDeviceMotion *m = _motionManager.deviceMotion;
        if (m) {
            double scale = gb_gravity_accel_pts_per_sec2(_config.gravity_strength);
            if (_config.gravity_mode == GBGravityModeTiltOnly) {
                gb_world_set_gravity(&_world, m.gravity.x * scale, -m.gravity.y * scale);
            } else if (_config.gravity_mode == GBGravityModeMotion) {
                double ax = m.gravity.x + m.userAcceleration.x * 0.70;
                double ay = m.gravity.y + m.userAcceleration.y * 0.70;
                gb_world_set_gravity(&_world, ax * scale, -ay * scale);
            }
        }
    }

    if (_touchStates.count > 0) {
        CFTimeInterval touchNow = CACurrentMediaTime();
        for (NSNumber *tid in [_touchStates allKeys]) {
            NSDictionary *state = _touchStates[tid];
            if ([state[@"fieldActive"] boolValue]) {
                CGPoint pt = [state[@"point"] CGPointValue];
                gb_world_set_field_touch(&_world, (uintptr_t)tid.unsignedLongLongValue, true,
                                         pt.x, pt.y,
                                         [self fieldStrengthForTouchState:state now:touchNow], 40.0);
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
        if (!gb_body_consume_render_pose(&_world.bodies[i], &tx, &ty, &c, &s)) continue;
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

    if (_config.impact_haptics && result.max_impact_speed > 520.0 &&
        (now - _lastHapticTimestamp) > 0.25) {
        _lastHapticTimestamp = now;
        [_impactGenerator impactOccurredWithIntensity:fmin(1.0, (result.max_impact_speed - 450.0) / 1400.0)];
    }
}

#pragma mark - GBSandboxViewTouchDelegate

- (double)fieldStrengthForTouchState:(NSDictionary *)state now:(CFTimeInterval)now {
    double startTime = [state[@"startTime"] doubleValue];
    double holdSeconds = (now > startTime) ? (now - startTime) : 0.0;
    double forceScale = state
        ? gb_touch_force_scale([state[@"force"] doubleValue],
                               [state[@"maxForce"] doubleValue],
                               holdSeconds,
                               [state[@"radius"] doubleValue])
        : 1.30;
    double scale = _config.finger_force * forceScale;
    if (_config.touch_mode == GBTouchModeRepel) return -5500.0 * scale;
    if (_config.touch_mode == GBTouchModeAttract) return 5000.0 * scale;
    return 4500.0 * scale;
}

- (void)sandboxBeganTouch:(UITouch *)touch atPoint:(CGPoint)point {
    if (!_simulationRunning) {
        [self startSimulation];
    }
    uintptr_t touchId = (uintptr_t)(__bridge void *)touch;
    CFTimeInterval now = CACurrentMediaTime();
    _touchLastTimestamps[@(touchId)] = @(now);
    NSMutableDictionary *state = [@{
        @"startTime": @(now),
        @"point": [NSValue valueWithCGPoint:point],
        @"force": @(touch.force),
        @"maxForce": @(touch.maximumPossibleForce),
        @"radius": @(touch.majorRadius),
        @"fieldActive": @NO,
    } mutableCopy];
    _touchStates[@(touchId)] = state;

    if (_config.touch_mode == GBTouchModeTapBlast) {
        double blastScale = gb_touch_blast_scale(touch.force, touch.maximumPossibleForce, touch.majorRadius);
        gb_world_apply_blast_at(&_world, point.x, point.y, 850.0 * _config.finger_force * blastScale);
        _statusLabel.text = @"Tap Blast!";
    } else if (_config.touch_mode == GBTouchModeGrab) {
        size_t hit = gb_world_hit_test(&_world, point.x, point.y);
        if (hit != SIZE_MAX) {
            if (gb_world_begin_grab_touch(&_world, touchId, hit, point.x, point.y)) {
                [_grabbingTouches addObject:@(touchId)];
            }
            _statusLabel.text = @"Grabbing tile — drag and release to fling";
        } else if (_config.finger_gravity) {
            state[@"fieldActive"] = @YES;
            gb_world_set_field_touch(&_world, touchId, true, point.x, point.y,
                                     [self fieldStrengthForTouchState:state now:now], 40.0);
            _statusLabel.text = (touch.maximumPossibleForce > 0.0 && touch.force > 0.0)
                ? [NSString stringWithFormat:@"Finger gravity — force %.2f", touch.force]
                : @"Finger gravity active — hold to charge";
        }
    } else if (_config.touch_mode != GBTouchModeOff) {
        state[@"fieldActive"] = @YES;
        gb_world_set_field_touch(&_world, touchId, true, point.x, point.y,
                                 [self fieldStrengthForTouchState:state now:now], 40.0);
        _statusLabel.text = (_config.touch_mode == GBTouchModeRepel)
            ? @"Repel field active" : @"Attract field active";
    }
}

- (void)sandboxMovedTouch:(UITouch *)touch atPoint:(CGPoint)point {
    if (!_simulationRunning) return;
    uintptr_t touchId = (uintptr_t)(__bridge void *)touch;
    CFTimeInterval now = CACurrentMediaTime();
    NSNumber *prev = _touchLastTimestamps[@(touchId)];
    double dt = prev ? (now - prev.doubleValue) : (1.0 / 60.0);
    _touchLastTimestamps[@(touchId)] = @(now);

    NSMutableDictionary *state = _touchStates[@(touchId)];
    if (state) {
        state[@"point"] = [NSValue valueWithCGPoint:point];
        state[@"force"] = @(touch.force);
        state[@"maxForce"] = @(touch.maximumPossibleForce);
        state[@"radius"] = @(touch.majorRadius);
    }

    if ([_grabbingTouches containsObject:@(touchId)]) {
        gb_world_move_grab_touch(&_world, touchId, point.x, point.y, dt);
    } else if (_config.touch_mode == GBTouchModeAttract || _config.touch_mode == GBTouchModeRepel ||
               (_config.touch_mode == GBTouchModeGrab && _config.finger_gravity)) {
        if (state) state[@"fieldActive"] = @YES;
        gb_world_set_field_touch(&_world, touchId, true, point.x, point.y,
                                 [self fieldStrengthForTouchState:state now:now], 40.0);
        if (touch.maximumPossibleForce > 0.0 && touch.force > 0.0) {
            _statusLabel.text = [NSString stringWithFormat:@"%@ — force %.2f",
                                 (_config.touch_mode == GBTouchModeRepel) ? @"Repel" : @"Attract",
                                 touch.force];
        }
    }
}

- (void)sandboxEndedTouch:(UITouch *)touch {
    uintptr_t touchId = (uintptr_t)(__bridge void *)touch;
    [_touchLastTimestamps removeObjectForKey:@(touchId)];
    [_touchStates removeObjectForKey:@(touchId)];
    if ([_grabbingTouches containsObject:@(touchId)]) {
        [_grabbingTouches removeObject:@(touchId)];
        gb_world_end_grab_touch(&_world, touchId);
    }
    gb_world_set_field_touch(&_world, touchId, false, 0.0, 0.0, 0.0, 40.0);
    if (_simulationRunning) {
        _statusLabel.text = @"Simulating — tilt, drag, or fling tiles";
    }
}

@end
