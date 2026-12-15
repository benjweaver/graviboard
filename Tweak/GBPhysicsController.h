#import <UIKit/UIKit.h>

#include "../Core/GravityConfig.h"

NS_ASSUME_NONNULL_BEGIN

@class SBIconListView;
@class SBRootFolderView;
@class SBRootFolderController;
@class SBHLibraryViewController;
@class SBHLibraryPodFolderView;

@interface GBPhysicsController : NSObject

+ (instancetype)sharedController;

@property (nonatomic, readonly, getter=isActive) BOOL active;
@property (nonatomic, readonly, getter=isMonitoringShake) BOOL monitoringShake;
@property (nonatomic, readonly, getter=isHomeScreenVisible) BOOL homeScreenVisible;
@property (nonatomic, readonly) GBConfig config;

- (void)reloadPreferences;
- (void)logDiagnostic:(NSString *)format, ... NS_FORMAT_FUNCTION(1, 2);

- (void)registerIconListView:(SBIconListView *)listView;
- (void)registerRootFolderView:(SBRootFolderView *)rootFolderView;
- (void)registerLibraryPodFolderView:(SBHLibraryPodFolderView *)podFolderView;
- (void)registerStatusBarWindow:(UIWindow *)statusBarWindow;
- (BOOL)shouldInterceptStatusBarHitTestInWindow:(UIWindow *)window atPoint:(CGPoint)point;
- (BOOL)isOwnedGestureRecognizer:(UIGestureRecognizer *)recognizer;
- (void)noteHomeScreenAppeared:(SBRootFolderController *)controller;
- (void)noteHomeScreenDisappeared;
- (void)noteLibraryViewLoaded:(SBHLibraryViewController *)controller;
- (void)noteLibraryViewAppeared:(SBHLibraryViewController *)controller;
- (void)noteLibraryViewDisappeared:(SBHLibraryViewController *)controller;
- (void)noteRootFolderPageDidChange;
- (void)noteScreenLockedOrBlanked;
- (void)noteCoverSheetDismissed;

- (void)toggle;
- (BOOL)activateIfPossible;
- (void)deactivateAnimated:(BOOL)animated;

// Returns YES if Graviboard consumed the tap (e.g. AllowAppLaunch is OFF)
// and the original icon tap should be suppressed.
- (BOOL)handleTapOnIconView:(UIView *)iconView gesture:(UIGestureRecognizer *)gesture;

@end

NS_ASSUME_NONNULL_END
