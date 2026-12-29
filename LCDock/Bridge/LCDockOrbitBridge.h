#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

FOUNDATION_EXPORT NSNotificationName const LCDockOrbitConfigChangedNotification;
FOUNDATION_EXPORT NSNotificationName const LCDockOrbitMenuRequestedNotification;
FOUNDATION_EXPORT NSNotificationName const LCDockOrbitLaunchFailedNotification;

BOOL LCDockOrbitHost(void);
/// Must be called on the main thread in the LiveContainer host process.
BOOL LCDockOrbitEnsureEnabled(NSError * _Nullable * _Nullable error);
BOOL LCDockOrbitIsManaged(void);
BOOL LCDockOrbitIsEnabled(void);
NSArray<NSDictionary *> *LCDockOrbitRunningTasks(void);
BOOL LCDockOrbitActivateTask(NSDictionary *task, NSError * _Nullable * _Nullable error);
BOOL LCDockOrbitCloseTask(NSDictionary *task, NSError * _Nullable * _Nullable error);
BOOL LCDockOrbitLaunchGuest(NSDictionary *guest, NSError * _Nullable * _Nullable error);
void LCDockOrbitShowHome(void);
NSArray<NSDictionary *> *LCDockOrbitInstalledApps(void);
UIImage * _Nullable LCDockOrbitIconForTask(NSDictionary *task, CGFloat size);
NSString * _Nullable LCDockOrbitDisplayName(NSDictionary *task);
void LCDockOrbitLog(NSString *message);
BOOL LCDockOrbitFindLabelRect(UIWindow *window, NSArray<NSString *> *labels, CGRect *outRect);

NS_ASSUME_NONNULL_END
