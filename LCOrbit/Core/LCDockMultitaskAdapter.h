#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Thin Dock-facing adapter over LCFloatingMenu's real multitask engine.
/// Dock never reflects LiveContainer's Swift MultitaskDockManager.
@interface LCDockMultitaskAdapter : NSObject
+ (BOOL)enableDockMultitask:(NSError * _Nullable * _Nullable)error;
+ (BOOL)isDockMultitaskManaged;
+ (NSArray<NSDictionary *> *)dockTaskSnapshots;
+ (BOOL)activateDockTask:(NSDictionary *)task error:(NSError * _Nullable * _Nullable)error;
+ (BOOL)closeDockTask:(NSDictionary *)task error:(NSError * _Nullable * _Nullable)error;
+ (BOOL)launchDockGuest:(NSDictionary *)guest error:(NSError * _Nullable * _Nullable)error;
+ (void)returnDockHome;
@end

NS_ASSUME_NONNULL_END
