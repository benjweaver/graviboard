#import <UIKit/UIKit.h>

@protocol GBLayoutPauseAssertion <NSObject>
- (void)invalidate;
@end

@interface SBIcon : NSObject
@property (readonly, copy, nonatomic) NSString *applicationBundleID;
@property (readonly, copy, nonatomic) NSString *leafIdentifier;
- (BOOL)isApplicationIcon;
- (BOOL)isFolderIcon;
- (BOOL)isWidgetIcon;
- (id)folder;
- (id)category;
@end

@interface SBIconListModel : NSObject
@property (readonly, copy, nonatomic) NSArray *icons;
@property (readonly, nonatomic) id folder;
@end

@interface SBFolder : NSObject
@property (readonly, copy, nonatomic) NSArray *lists;
@property (readonly, nonatomic) id icons;
@end

@interface SBHLibraryCategoryIdentifier : NSObject
@property (readonly, nonatomic) NSUInteger predictionCategoryID;
@property (readonly, copy, nonatomic) NSString *localizedDisplayName;
@end

@interface SBHLibraryCategory : NSObject
@property (readonly, nonatomic) SBFolder *expandedPodFolder;
@property (readonly, nonatomic) SBFolder *compactPodFolder;
@property (readonly, nonatomic) SBFolder *compactPodAdditionalItemsFolder;
@property (readonly, nonatomic) SBHLibraryCategoryIdentifier *categoryIdentifier;
@end

@interface SBHIconImageCache : NSObject
- (UIImage *)imageForIcon:(id)icon compatibleWithTraitCollection:(UITraitCollection *)traitCollection options:(NSUInteger)options;
- (UIImage *)imageForIcon:(id)icon;
- (UIImage *)cachedImageForIcon:(id)icon;
@end

@interface SBIconModel : NSObject
@property (readonly, copy, nonatomic) NSSet *leafIcons;
- (BOOL)isIconVisible:(id)icon;
@end

@interface SBIconView : UIView
@property (weak, nonatomic) id delegate;
@property (readonly, nonatomic) id icon;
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
@property (readonly, nonatomic) SBIconListModel *model;
@property (readonly, nonatomic) SBHIconImageCache *iconImageCache;
- (SBIconView *)iconViewForIcon:(id)icon;
- (void)enumerateDisplayedIconViewsUsingBlock:(void (^)(SBIconView *iconView, BOOL *stop))block;
- (void)enumerateIconViewsUsingBlock:(void (^)(SBIconView *iconView, BOOL *stop))block;
- (id)pauseLayoutForIconView:(SBIconView *)iconView forReason:(NSString *)reason;
- (void)setEditing:(BOOL)editing;
@end

@interface SBFolderView : UIView
@property (readonly, nonatomic) UIScrollView *scrollView;
@property (readonly, nonatomic) SBIconListView *currentIconListView;
@property (readonly, copy, nonatomic) NSArray<SBIconListView *> *iconListViews;
@property (readonly, nonatomic) SBFolder *folder;
@property (readonly, nonatomic) SBHIconImageCache *iconImageCache;
@property (readonly, nonatomic, getter=isScrolling) BOOL scrolling;
@property (readonly, nonatomic, getter=isEditing) BOOL editing;
@end

@interface SBFolderController : UIViewController
@property (readonly, nonatomic) SBFolderView *folderView;
@property (readonly, nonatomic) SBFolder *folder;
@property (readonly, nonatomic) SBFolderController *innerFolderController;
@end

@interface SBHLibraryPodFolderView : SBFolderView
@property (readonly, nonatomic) UIScrollView *podScrollView;
- (void)scrollViewWillBeginDragging:(UIScrollView *)scrollView;
@end

@interface SBHLibraryPodFolderController : SBFolderController
@end

@interface SBHLibraryCategoryIconViewController : UIViewController
@property (readonly, nonatomic) SBIconListView *iconListView;
@end

@interface SBHLibrarySearchController : UIViewController
@property (nonatomic, getter=isActive) BOOL active;
- (void)setActive:(BOOL)active;
- (void)setActive:(BOOL)active animated:(BOOL)animated;
@end

@interface SBHLibraryViewController : UIViewController
@property (readonly, nonatomic) SBHLibraryPodFolderController *podFolderViewController;
@property (readonly, nonatomic) SBHLibrarySearchController *containerViewController;
@property (readonly, nonatomic) SBHLibrarySearchController *searchController;
@property (readonly, nonatomic, getter=isPresentingFolder) BOOL presentingFolder;
@property (readonly, nonatomic, getter=isPresentingSearch) BOOL presentingSearch;
- (void)presentFolderForCategory:(id)category animated:(BOOL)animated completion:(id)completion;
- (void)dismissFolderAnimated:(BOOL)animated completion:(id)completion;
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
@property (readonly, nonatomic) UIViewController *trailingCustomViewController;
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
@property (readonly, nonatomic) SBIconModel *iconModel;
@property (readonly, nonatomic) SBHIconImageCache *iconImageCache;
@property (readonly, nonatomic) SBHLibraryViewController *overlayLibraryViewController;
@property (readonly, nonatomic) SBHLibraryViewController *libraryViewController;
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
@property (readonly, nonatomic) SBHLibraryViewController *overlayLibraryViewController;
@property (readonly, nonatomic) SBHLibraryViewController *libraryViewController;
- (void)_handleEditingGesture:(UIGestureRecognizer *)gesture;
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer shouldReceiveTouch:(UITouch *)touch;
@end

@interface SBHomeScreenController : NSObject
@property (readonly, nonatomic) SBHIconManager *iconManager;
@property (readonly, nonatomic) SBHLibraryViewController *overlayLibraryViewController;
@property (readonly, nonatomic) SBHLibraryViewController *libraryViewController;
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

@interface UIImage (GBApplicationIconPrivate)
+ (UIImage *)_applicationIconImageForBundleIdentifier:(NSString *)bundleID format:(int)format scale:(CGFloat)scale;
@end

@interface UIApplication (GBLaunchApplicationPrivate)
- (BOOL)launchApplicationWithIdentifier:(NSString *)identifier suspended:(BOOL)suspended;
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
