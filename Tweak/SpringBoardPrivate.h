#import <UIKit/UIKit.h>

@protocol GBLayoutPauseAssertion <NSObject>
- (void)invalidate;
@end

@interface SBIconView : UIView
@property (weak, nonatomic) id delegate;
@property (readonly, nonatomic) struct CGRect iconImageFrame;
@property (readonly, nonatomic) struct CGPoint iconImageCenter;
@property (readonly, nonatomic) struct CGSize iconImageVisibleSize;
@property (readonly, nonatomic) UIImage *iconImageSnapshot;
@property (readonly, nonatomic) UIView *labelView;
@property (readonly, nonatomic) UIViewController *customIconImageViewController;
@property (readonly, nonatomic) UITapGestureRecognizer *tapGestureRecognizer;
- (UIView *)_iconImageView;
- (BOOL)isFolderIcon;
- (BOOL)isEditing;
- (BOOL)isDragging;
- (BOOL)isShowingContextMenu;
- (void)tapGestureDidChange:(id)gesture;
- (void)editingModeGestureRecognizerDidFire:(id)gesture;
@end

@interface NSObject (GBIconViewActionDelegate)
- (void)iconTapped:(id)iconView;
@end

@interface SBIconListView : UIView
@property (nonatomic, getter=isEditing) BOOL editing;
@property (readonly, copy, nonatomic) NSString *iconLocation;
- (void)enumerateDisplayedIconViewsUsingBlock:(void (^)(SBIconView *iconView, BOOL *stop))block;
- (void)enumerateIconViewsUsingBlock:(void (^)(SBIconView *iconView, BOOL *stop))block;
- (id)pauseLayoutForIconView:(SBIconView *)iconView forReason:(NSString *)reason;
- (void)setEditing:(BOOL)editing;
@end

@interface SBFolderView : UIView
@property (readonly, nonatomic) UIScrollView *scrollView;
@property (readonly, nonatomic) SBIconListView *currentIconListView;
@property (readonly, nonatomic, getter=isScrolling) BOOL scrolling;
@property (readonly, nonatomic, getter=isEditing) BOOL editing;
@end

@interface SBDockView : UIView
@property (readonly, nonatomic) SBIconListView *dockListView;
@end

@interface SBRootFolderView : SBFolderView
@property (readonly, nonatomic) SBDockView *dockView;
@property (readonly, nonatomic) SBIconListView *dockListView;
- (BOOL)isOnLeadingCustomPage;
@end

@interface SBRootFolderController : UIViewController
@property (readonly, nonatomic) SBRootFolderView *rootFolderView;
@property (readonly, nonatomic) SBIconListView *currentIconListView;
@property (readonly, nonatomic, getter=isEditing) BOOL editing;
@property (readonly, nonatomic, getter=isPageManagementUIVisible) BOOL pageManagementUIVisible;
@property (readonly, nonatomic, getter=isAnySearchVisibleOrTransitioning) BOOL anySearchVisibleOrTransitioning;
- (BOOL)isOnLeadingCustomPage;
- (BOOL)isLeadingCustomViewVisibleOrTransitionDestination;
- (BOOL)isTrailingCustomViewVisibleOrTransitionDestination;
- (void)folderView:(id)folderView currentPageIndexWillChange:(NSInteger)pageIndex;
@end

@interface SBHIconManager : NSObject
@property (retain, nonatomic) SBRootFolderController *rootFolderController;
@property (readonly, nonatomic) SBIconListView *dockListView;
@property (readonly, nonatomic) BOOL hasOpenFolder;
@property (readonly, nonatomic, getter=isEditing) BOOL editing;
@property (readonly, nonatomic, getter=isOverlayTodayViewVisible) BOOL overlayTodayViewVisible;
@property (readonly, nonatomic, getter=isMainDisplayLibraryViewVisible) BOOL mainDisplayLibraryViewVisible;
- (BOOL)isTodayViewEffectivelyVisible;
- (BOOL)isShowingOrTransitioningToTrailingCustomView;
@end

@interface SBIconController : NSObject
+ (instancetype)sharedInstanceIfExists;
@property (readonly, nonatomic) SBHIconManager *iconManager;
@property (readonly, nonatomic) SBRootFolderController *rootFolderController;
- (void)_handleEditingGesture:(UIGestureRecognizer *)gesture;
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer shouldReceiveTouch:(UITouch *)touch;
@end

@interface SBHomeScreenController : NSObject
@property (readonly, nonatomic) SBHIconManager *iconManager;
- (SBRootFolderController *)_rootFolderController;
- (void)_handleEditingGesture:(UIGestureRecognizer *)gesture;
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer shouldReceiveTouch:(UITouch *)touch;
- (void)iconManagerEditingDidChange:(id)manager;
- (void)iconManager:(id)manager didOpenFolder:(id)folder;
- (void)iconManager:(id)manager
         launchIcon:(id)icon
           location:(id)location
           animated:(BOOL)animated
  completionHandler:(id)handler;
@end

@interface SBHomeScreenWindow : UIWindow
@end

@interface SBCoverSheetPresentationManager : NSObject
+ (instancetype)sharedInstanceIfExists;
+ (instancetype)sharedInstanceForMainDisplayIfExists;
- (BOOL)isPresented;
@end

@interface SBLockScreenManager : NSObject
+ (instancetype)sharedInstanceIfExists;
+ (instancetype)sharedInstanceForMainDisplayIfExists;
@property (readonly) BOOL isUILocked;
@end

@interface UIApplication (GBShakeToUndoPrivate)
- (BOOL)_shakeToUndoEnabledForWindow:(UIWindow *)window;
@end

@interface SBStatusBarWindow : UIWindow
@property (readonly, nonatomic) UIView *statusBar;
- (void)setStatusBar:(UIView *)statusBar;
- (void)windowSceneDidConnect:(id)scene;
@end

@interface UIStatusBarWindow : UIWindow
@property (readonly, nonatomic) UIView *statusBar;
- (void)setStatusBar:(UIView *)statusBar;
@end

@interface SBWindowSceneStatusBarManager : NSObject
+ (instancetype)windowSceneStatusBarManagerForEmbeddedDisplay;
@property (readonly, nonatomic) UIWindow *statusBarWindow;
@property (readonly, nonatomic) UIView *statusBar;
@property (readonly, nonatomic) CGRect statusBarFrame;
@property (readonly, nonatomic) CGFloat statusBarHeight;
@end

@interface SBHomeScreenViewController : UIViewController
@property (readonly, nonatomic, getter=isIconContentHidden) BOOL iconContentHidden;
@end

@interface SBSwitcherController : NSObject
@property (readonly, nonatomic) NSInteger unlockedEnvironmentMode;
@end

@interface SBWindowScene : UIWindowScene
@property (readonly, nonatomic) SBSwitcherController *switcherController;
@property (readonly, nonatomic) SBHomeScreenController *homeScreenController;
@property (readonly, nonatomic) SBIconController *iconController;
@end

@interface UIWindow (GBSpringBoardWindowPrivate)
- (SBWindowScene *)_sbWindowScene;
- (SBHomeScreenViewController *)homeScreenViewController;
@end

@interface UIScreen (GBDisplayCornerRadiusPrivate)
- (CGFloat)_displayCornerRadius;
@end
