#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <sys/sysctl.h>

#import "GBPhysicsController.h"
#import "SpringBoardPrivate.h"
#include "../Core/GravityConfig.h"

#pragma mark - SBIconListView & SBRootFolderView Tracking

%group IconListTracking

%hook SBIconListView

- (void)didMoveToWindow {
    %orig;
    if (self.window) {
        [[GBPhysicsController sharedController] registerIconListView:self];
    }
}

- (void)setEditing:(BOOL)editing {
    %orig;
    if (editing && [GBPhysicsController sharedController].isActive) {
        [[GBPhysicsController sharedController] deactivateAnimated:YES];
    }
}

%end

%end

%group RootFolderTracking

%hook SBRootFolderView

- (void)didMoveToWindow {
    %orig;
    if (self.window) {
        [[GBPhysicsController sharedController] registerRootFolderView:self];
    }
}

%end

%end

%group FolderScrollTracking

%hook SBFolderView

- (void)scrollViewWillBeginDragging:(UIScrollView *)scrollView {
    if ([GBPhysicsController sharedController].isActive) {
        [[GBPhysicsController sharedController] deactivateAnimated:YES];
    }
    %orig;
}

%end

%end

#pragma mark - Root Folder Lifecycle

%group RootFolderLifecycle

%hook SBRootFolderController

- (void)viewDidAppear:(BOOL)animated {
    %orig;
    [[GBPhysicsController sharedController] noteHomeScreenAppeared:self];
}

- (void)viewWillDisappear:(BOOL)animated {
    %orig;
    [[GBPhysicsController sharedController] noteHomeScreenDisappeared];
}

- (void)viewWillTransitionToSize:(CGSize)size
       withTransitionCoordinator:(id<UIViewControllerTransitionCoordinator>)coordinator {
    if ([GBPhysicsController sharedController].isActive) {
        [[GBPhysicsController sharedController] deactivateAnimated:NO];
    }
    %orig;
}

%end

%end

#pragma mark - Icon Manager Events

%group IconManagerEvents

%hook SBIconController

- (void)iconManagerEditingDidChange:(id)manager {
    %orig;
    if ([GBPhysicsController sharedController].isActive) {
        [[GBPhysicsController sharedController] deactivateAnimated:YES];
    }
}

- (void)iconManager:(id)manager didOpenFolder:(id)folder {
    %orig;
    if ([GBPhysicsController sharedController].isActive) {
        [[GBPhysicsController sharedController] deactivateAnimated:NO];
    }
}

- (void)iconManager:(id)manager
         launchIcon:(id)icon
           location:(id)location
           animated:(BOOL)animated
  completionHandler:(id)handler {
    if ([GBPhysicsController sharedController].isActive) {
        [[GBPhysicsController sharedController] deactivateAnimated:NO];
    }
    %orig;
}

%end

%end

%group HomeScreenIconManagerEvents

%hook SBHomeScreenController

- (void)iconManagerEditingDidChange:(id)manager {
    %orig;
    if ([GBPhysicsController sharedController].isActive) {
        [[GBPhysicsController sharedController] deactivateAnimated:YES];
    }
}

- (void)iconManager:(id)manager didOpenFolder:(id)folder {
    %orig;
    if ([GBPhysicsController sharedController].isActive) {
        [[GBPhysicsController sharedController] deactivateAnimated:NO];
    }
}

- (void)iconManager:(id)manager
         launchIcon:(id)icon
           location:(id)location
           animated:(BOOL)animated
  completionHandler:(id)handler {
    if ([GBPhysicsController sharedController].isActive) {
        [[GBPhysicsController sharedController] deactivateAnimated:NO];
    }
    %orig;
}

%end

%end

#pragma mark - Lock Screen & Cover Sheet Events

%group LockScreenEvents

%hook SBLockScreenManager

- (void)lockUIFromSource:(int)source withOptions:(id)options completion:(id)completion {
    if ([GBPhysicsController sharedController].isActive) {
        [[GBPhysicsController sharedController] deactivateAnimated:NO];
    }
    %orig;
}

%end

%end

%group CoverSheetEvents

%hook SBCoverSheetPresentationManager

- (void)setCoverSheetPresented:(BOOL)presented
                      animated:(BOOL)animated
                       options:(unsigned long long)options
                withCompletion:(id)completion {
    if (presented && [GBPhysicsController sharedController].isActive) {
        [[GBPhysicsController sharedController] deactivateAnimated:NO];
    }
    %orig;
    if (!presented) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [[GBPhysicsController sharedController] noteCoverSheetDismissed];
        });
    }
}

%end

%end

#pragma mark - Icon Tap Guard & Shake Backup

%group IconTapGuard

%hook SBIconView

- (void)tapGestureDidChange:(id)gesture {
    UIGestureRecognizer *recognizer = [gesture isKindOfClass:[UIGestureRecognizer class]]
        ? (UIGestureRecognizer *)gesture : nil;
    if (recognizer &&
        [[GBPhysicsController sharedController] handleTapOnIconView:self gesture:recognizer]) {
        return;
    }
    %orig;
}

%end

%end

%group ShakeBackup

%hook SBHomeScreenWindow

- (void)motionEnded:(UIEventSubtype)motion withEvent:(UIEvent *)event {
    %orig;
    if (motion == UIEventSubtypeMotionShake) {
        GBPhysicsController *controller = [GBPhysicsController sharedController];
        if (!controller.isActive && !controller.isMonitoringShake &&
            controller.config.enabled && controller.config.shake_to_toggle) {
            [controller toggle];
        }
    }
}

%end

%end

%group ShakeToUndoGuard

%hook UIApplication

- (BOOL)_shakeToUndoEnabledForWindow:(UIWindow *)window {
    GBPhysicsController *controller = [GBPhysicsController sharedController];
    if (controller.isActive ||
        (controller.config.enabled && controller.config.shake_to_toggle && controller.isHomeScreenVisible)) {
        return NO;
    }
    return %orig;
}

%end

%end

%group PageChangeGuard

%hook SBRootFolderController

- (void)folderView:(id)folderView currentPageIndexWillChange:(NSInteger)pageIndex {
    if ([GBPhysicsController sharedController].isActive) {
        [[GBPhysicsController sharedController] deactivateAnimated:NO];
    }
    %orig;
    [[GBPhysicsController sharedController] noteRootFolderPageDidChange];
}

%end

%end

#pragma mark - App Library Tracking & Guards

%group LibraryViewControllerLifecycle

%hook SBHLibraryViewController

- (void)viewDidLoad {
    %orig;
    [[GBPhysicsController sharedController] noteLibraryViewLoaded:self];
}

- (void)viewDidAppear:(BOOL)animated {
    %orig;
    [[GBPhysicsController sharedController] noteLibraryViewAppeared:self];
}

- (void)viewWillDisappear:(BOOL)animated {
    %orig;
    [[GBPhysicsController sharedController] noteLibraryViewDisappeared:self];
}

- (void)viewWillTransitionToSize:(CGSize)size
       withTransitionCoordinator:(id<UIViewControllerTransitionCoordinator>)coordinator {
    if ([GBPhysicsController sharedController].isActive) {
        [[GBPhysicsController sharedController] deactivateAnimated:NO];
    }
    %orig;
}

%end

%end

%group LibraryFolderPresentGuard

%hook SBHLibraryViewController

- (void)presentFolderForCategory:(id)category animated:(BOOL)animated completion:(id)completion {
    if ([GBPhysicsController sharedController].isActive) {
        [[GBPhysicsController sharedController] deactivateAnimated:NO];
    }
    %orig;
}

%end

%end

%group LibraryFolderDismissGuard

%hook SBHLibraryViewController

- (void)dismissFolderAnimated:(BOOL)animated completion:(id)completion {
    if ([GBPhysicsController sharedController].isActive) {
        [[GBPhysicsController sharedController] deactivateAnimated:NO];
    }
    %orig;
}

%end

%end

%group LibraryPodFolderTracking

%hook SBHLibraryPodFolderView

- (void)didMoveToWindow {
    %orig;
    if (self.window) {
        [[GBPhysicsController sharedController] registerLibraryPodFolderView:self];
    }
}

%end

%end

%group LibraryPodFolderScroll

%hook SBHLibraryPodFolderView

- (void)scrollViewWillBeginDragging:(UIScrollView *)scrollView {
    if ([GBPhysicsController sharedController].isActive) {
        [[GBPhysicsController sharedController] deactivateAnimated:YES];
    }
    %orig;
}

%end

%end

%group LibrarySearchActivation

%hook SBHLibrarySearchController

- (void)setActive:(BOOL)active {
    if (active && [GBPhysicsController sharedController].isActive) {
        [[GBPhysicsController sharedController] deactivateAnimated:NO];
    }
    %orig;
}

%end

%end

%group LibrarySearchAnimatedActivation

%hook SBHLibrarySearchController

- (void)setActive:(BOOL)active animated:(BOOL)animated {
    if (active && [GBPhysicsController sharedController].isActive) {
        [[GBPhysicsController sharedController] deactivateAnimated:NO];
    }
    %orig;
}

%end

%end

%group StatusBarWindowTracking

%hook SBStatusBarWindow

- (void)setStatusBar:(UIView *)statusBar {
    %orig;
    [[GBPhysicsController sharedController] registerStatusBarWindow:self];
}

- (void)windowSceneDidConnect:(id)scene {
    %orig;
    [[GBPhysicsController sharedController] registerStatusBarWindow:self];
}

- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *hit = %orig;
    if (!hit &&
        [[GBPhysicsController sharedController] shouldInterceptStatusBarHitTestInWindow:self atPoint:point]) {
        UIView *sb = [self respondsToSelector:@selector(statusBar)] ? self.statusBar : nil;
        return sb ?: self;
    }
    return hit;
}

%end

%end

%group UIStatusBarWindowFallback

%hook UIStatusBarWindow

- (void)setStatusBar:(UIView *)statusBar {
    %orig;
    [[GBPhysicsController sharedController] registerStatusBarWindow:self];
}

- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *hit = %orig;
    if (!hit &&
        [[GBPhysicsController sharedController] shouldInterceptStatusBarHitTestInWindow:self atPoint:point]) {
        UIView *sb = [self respondsToSelector:@selector(statusBar)] ? self.statusBar : nil;
        return sb ?: self;
    }
    return hit;
}

%end

%end

#pragma mark - Edit Mode Guards While Active

%group IconEditGestureGuard

%hook SBIconView

- (void)editingModeGestureRecognizerDidFire:(id)gesture {
    if ([GBPhysicsController sharedController].isActive) {
        return;
    }
    %orig;
}

%end

%end

%group IconControllerEditGuard

%hook SBIconController

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer
       shouldReceiveTouch:(UITouch *)touch {
    if ([GBPhysicsController sharedController].isActive &&
        [gestureRecognizer isKindOfClass:[UILongPressGestureRecognizer class]]) {
        return NO;
    }
    return %orig;
}

- (void)_handleEditingGesture:(UIGestureRecognizer *)gesture {
    if ([GBPhysicsController sharedController].isActive) {
        return;
    }
    %orig;
}

%end

%end

%group HomeScreenControllerEditGuard

%hook SBHomeScreenController

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer
       shouldReceiveTouch:(UITouch *)touch {
    if ([GBPhysicsController sharedController].isActive &&
        [gestureRecognizer isKindOfClass:[UILongPressGestureRecognizer class]]) {
        return NO;
    }
    return %orig;
}

- (void)_handleEditingGesture:(UIGestureRecognizer *)gesture {
    if ([GBPhysicsController sharedController].isActive) {
        return;
    }
    %orig;
}

%end

%end

#pragma mark - Constructor

static BOOL GBHasMethod(Class cls, SEL selector) {
    return cls != Nil && class_getInstanceMethod(cls, selector) != NULL;
}

%ctor {
    NSInteger majorVersion = NSProcessInfo.processInfo.operatingSystemVersion.majorVersion;
    if (!gb_os_version_supported((int)majorVersion)) return;

    [GBPhysicsController sharedController];

    Class listClass = NSClassFromString(@"SBIconListView");
    if (GBHasMethod(listClass, @selector(didMoveToWindow)) &&
        GBHasMethod(listClass, @selector(setEditing:))) {
        %init(IconListTracking);
    }

    Class rootFolderViewClass = NSClassFromString(@"SBRootFolderView");
    if (GBHasMethod(rootFolderViewClass, @selector(didMoveToWindow))) {
        %init(RootFolderTracking);
    }

    Class folderViewClass = NSClassFromString(@"SBFolderView");
    if (GBHasMethod(folderViewClass, @selector(scrollViewWillBeginDragging:))) {
        %init(FolderScrollTracking);
    }

    Class rootFolderControllerClass = NSClassFromString(@"SBRootFolderController");
    if (GBHasMethod(rootFolderControllerClass, @selector(viewDidAppear:)) &&
        GBHasMethod(rootFolderControllerClass, @selector(viewWillDisappear:)) &&
        GBHasMethod(rootFolderControllerClass, @selector(viewWillTransitionToSize:withTransitionCoordinator:))) {
        %init(RootFolderLifecycle);
    }

    Class iconControllerClass = NSClassFromString(@"SBIconController");
    if (GBHasMethod(iconControllerClass, @selector(iconManagerEditingDidChange:)) &&
        GBHasMethod(iconControllerClass, @selector(iconManager:didOpenFolder:)) &&
        GBHasMethod(iconControllerClass, @selector(iconManager:launchIcon:location:animated:completionHandler:))) {
        %init(IconManagerEvents);
    }

    Class lockScreenClass = NSClassFromString(@"SBLockScreenManager");
    if (GBHasMethod(lockScreenClass, @selector(lockUIFromSource:withOptions:completion:))) {
        %init(LockScreenEvents);
    }

    Class coverSheetClass = NSClassFromString(@"SBCoverSheetPresentationManager");
    if (GBHasMethod(coverSheetClass, @selector(setCoverSheetPresented:animated:options:withCompletion:))) {
        %init(CoverSheetEvents);
    }

    Class iconViewClass = NSClassFromString(@"SBIconView");
    if (GBHasMethod(iconViewClass, @selector(tapGestureDidChange:))) {
        %init(IconTapGuard);
    }
    if (GBHasMethod(iconViewClass, @selector(editingModeGestureRecognizerDidFire:))) {
        %init(IconEditGestureGuard);
    }

    if (GBHasMethod(iconControllerClass, @selector(_handleEditingGesture:)) &&
        GBHasMethod(iconControllerClass, @selector(gestureRecognizer:shouldReceiveTouch:))) {
        %init(IconControllerEditGuard);
    }

    Class homeScreenControllerClass = NSClassFromString(@"SBHomeScreenController");
    if (GBHasMethod(homeScreenControllerClass, @selector(iconManagerEditingDidChange:)) &&
        GBHasMethod(homeScreenControllerClass, @selector(iconManager:didOpenFolder:)) &&
        GBHasMethod(homeScreenControllerClass, @selector(iconManager:launchIcon:location:animated:completionHandler:))) {
        %init(HomeScreenIconManagerEvents);
    }
    if (GBHasMethod(homeScreenControllerClass, @selector(_handleEditingGesture:)) &&
        GBHasMethod(homeScreenControllerClass, @selector(gestureRecognizer:shouldReceiveTouch:))) {
        %init(HomeScreenControllerEditGuard);
    }

    Class homeWindowClass = NSClassFromString(@"SBHomeScreenWindow");
    if (GBHasMethod(homeWindowClass, @selector(motionEnded:withEvent:))) {
        %init(ShakeBackup);
    }

    if (GBHasMethod([UIApplication class], @selector(_shakeToUndoEnabledForWindow:))) {
        %init(ShakeToUndoGuard);
    }

    if (GBHasMethod(rootFolderControllerClass, @selector(folderView:currentPageIndexWillChange:))) {
        %init(PageChangeGuard);
    }

    Class sbStatusBarWindowClass = NSClassFromString(@"SBStatusBarWindow");
    if (GBHasMethod(sbStatusBarWindowClass, @selector(hitTest:withEvent:))) {
        %init(StatusBarWindowTracking);
    } else if (GBHasMethod(NSClassFromString(@"UIStatusBarWindow"), @selector(hitTest:withEvent:))) {
        %init(UIStatusBarWindowFallback);
    }

    Class libraryVCClass = NSClassFromString(@"SBHLibraryViewController");
    if (GBHasMethod(libraryVCClass, @selector(viewDidLoad)) &&
        GBHasMethod(libraryVCClass, @selector(viewDidAppear:)) &&
        GBHasMethod(libraryVCClass, @selector(viewWillDisappear:)) &&
        GBHasMethod(libraryVCClass, @selector(viewWillTransitionToSize:withTransitionCoordinator:))) {
        %init(LibraryViewControllerLifecycle);
    }
    if (GBHasMethod(libraryVCClass, @selector(presentFolderForCategory:animated:completion:))) {
        %init(LibraryFolderPresentGuard);
    }
    if (GBHasMethod(libraryVCClass, @selector(dismissFolderAnimated:completion:))) {
        %init(LibraryFolderDismissGuard);
    }

    Class podFolderViewClass = NSClassFromString(@"SBHLibraryPodFolderView");
    if (GBHasMethod(podFolderViewClass, @selector(didMoveToWindow))) {
        %init(LibraryPodFolderTracking);
    }
    if (GBHasMethod(podFolderViewClass, @selector(scrollViewWillBeginDragging:))) {
        %init(LibraryPodFolderScroll);
    }

    Class librarySearchClass = NSClassFromString(@"SBHLibrarySearchController");
    if (GBHasMethod(librarySearchClass, @selector(setActive:))) {
        %init(LibrarySearchActivation);
    }
    if (GBHasMethod(librarySearchClass, @selector(setActive:animated:))) {
        %init(LibrarySearchAnimatedActivation);
    }
}
