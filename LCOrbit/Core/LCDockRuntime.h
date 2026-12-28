#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Dock-facing task state backed by LCOrbitMultitask's live task handles.
/// All methods are intended to be used on the main thread.
@interface LCDockRuntime : NSObject

+ (instancetype)sharedRuntime;

/// Running tasks in the saved user order, excluding hidden and built-in tasks.
- (NSArray<NSDictionary *> *)visibleRunningTasks;

/// Up to 24 recent task records in the saved user order, excluding hidden and
/// built-in tasks. Each record contains title, uuid, folder, path, lastSeen,
/// running and active.
- (NSArray<NSDictionary *> *)recentTasks;

- (BOOL)activateTask:(NSDictionary *)task
               error:(NSError * _Nullable * _Nullable)error;
- (BOOL)closeTask:(NSDictionary *)task
            error:(NSError * _Nullable * _Nullable)error;

/// Rebuilds a launchable guest dictionary from a recent record and asks the
/// real multitask engine to restart it.
- (BOOL)restartTaskForRecord:(NSDictionary *)record
                       error:(NSError * _Nullable * _Nullable)error;

- (void)hideUUID:(NSString *)uuid;
- (void)restoreHidden;

/// Moves an item in the current recentTasks order and persists the resulting
/// UUID order. Invalid or no-op ranges are ignored.
- (void)moveTaskFromIndex:(NSInteger)from toIndex:(NSInteger)to;

/// Reconciles the live snapshots with the persisted recent records.
- (void)refresh;

@end

NS_ASSUME_NONNULL_END
