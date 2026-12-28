#import "LCDockMultitaskAdapter.h"
#import "LCOrbitMultitask.h"

@implementation LCDockMultitaskAdapter

+ (BOOL)enableDockMultitask:(NSError **)error {
    if (![LCOrbitMultitask setEnabled:YES error:error]) return NO;
    // The Dock is drawn by LCOrbit, so use the adaptive/virtual window
    // backend that exposes task windows and the existing task switcher.
    return [LCOrbitMultitask setUseAdaptiveSwitcher:YES error:error];
}

+ (BOOL)isDockMultitaskManaged {
    return [LCOrbitMultitask isEnabled] && [LCOrbitMultitask isManagingWindows];
}

+ (NSArray<NSDictionary *> *)dockTaskSnapshots {
    if (![self isDockMultitaskManaged]) return @[];
    return [LCOrbitMultitask runningTasks] ?: @[];
}

+ (BOOL)activateDockTask:(NSDictionary *)task error:(NSError **)error {
    return [LCOrbitMultitask activateTask:task error:error];
}

+ (BOOL)closeDockTask:(NSDictionary *)task error:(NSError **)error {
    return [LCOrbitMultitask closeTask:task error:error];
}

+ (BOOL)launchDockGuest:(NSDictionary *)guest error:(NSError **)error {
    return [LCOrbitMultitask launchGuest:guest error:error];
}

+ (void)returnDockHome {
    [LCOrbitMultitask showHome];
}

@end
