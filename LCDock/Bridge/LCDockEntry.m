#import <UIKit/UIKit.h>
#import "../../LCOrbit/Core/LCOrbitCore.h"
#import "../../LCOrbit/Core/LCOrbitMultitask.h"
#import "../../LCOrbit/Core/LCOrbitHost.h"
#import "../../LCOrbit/Core/LCOrbitStorage.h"
#import "LCDockOrbitBridge.h"

static BOOL LCDockHooksRetryScheduled = NO;
static CFTimeInterval LCDockLastNotificationRetry = 0.0;
extern void LCDockPluginStart(void);

// LCOrbitCore.m's constructor calls this C symbol. LCDock is the only UI
// module in this dylib: leave the Orbit registry empty so no original
// FloatingMenu UI is ever registered or shown.
void LCFloatingMenuRegisterWithOrbit(LCOrbitCore *core) {
    (void)core;
}

static void LCDockRetryEnable(void) {
    if (![LCOrbitHost isHostUI]) return;
    NSError *error = nil;
    // The reused LCOrbit engine keeps its historical module gate. LCDock is
    // the only UI module in this dylib, so keep that gate open without
    // compiling or registering LCFloatingMenuModule.
    LCOrbitPreferences *prefs = [LCOrbitStorage preferences];
    [prefs setObject:@YES forKey:@"LCOrbit.module.FloatingMenu.enabled"];
    if (!LCDockOrbitEnsureEnabled(&error)) {
        NSLog(@"[LCDock] multitask enable failed: %@", error.localizedDescription);
        return;
    }
    NSLog(@"[LCDock] engine enabled=%d managed=%d", [LCOrbitMultitask isEnabled],
          [LCOrbitMultitask isManagingWindows]);
}

static void LCDockReloadAndRetry(void) {
    if (![LCOrbitHost isHostUI]) return;
    NSError *reloadError = nil;
    if (![LCOrbitStorage reloadWithError:&reloadError]) {
        NSLog(@"[LCDock] storage reload failed: %@", reloadError.localizedDescription);
    }
    LCDockRetryEnable();
}

static void LCDockInstallRetryObservers(void) {
    if (LCDockHooksRetryScheduled) return;
    LCDockHooksRetryScheduled = YES;
    NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
    NSOperationQueue *mainQueue = NSOperationQueue.mainQueue;
    void (^onLifecycle)(NSNotification *) = ^(__unused NSNotification *note) {
        CFTimeInterval now = CFAbsoluteTimeGetCurrent();
        if (now - LCDockLastNotificationRetry < 1.0) return;
        LCDockLastNotificationRetry = now;
        LCDockReloadAndRetry();
    };
    for (NSString *name in @[UIApplicationDidBecomeActiveNotification,
                             UIApplicationWillEnterForegroundNotification,
                             UIWindowDidBecomeVisibleNotification]) {
        [center addObserverForName:name object:nil queue:mainQueue usingBlock:onLifecycle];
    }
    // LCOrbitCore's own constructor runs its bootstrap and 0.7s retry cycle.
    // Repeat enable after the host scene/window exists so multitask hooks land.
    for (NSNumber *delay in @[@0.3, @0.8, @1.6, @3.0]) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
                                     (int64_t)(delay.doubleValue * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{ LCDockReloadAndRetry(); });
    }
}

__attribute__((constructor)) static void LCDockEntry(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        LCDockOrbitLog(@"[LCDock] LCDockEntry constructor on main");
        if ([LCOrbitHost isHostUI]) {
            // Idempotent with LCOrbitCore's constructor; ensures the Core
            // lifecycle (bootstrap/retry notifications) is active before
            // installing LCDock's multitask hooks.
            LCOrbitCore *core = [LCOrbitCore sharedCore];
            LCFloatingMenuRegisterWithOrbit(core);
            [core start];
        }
        LCDockReloadAndRetry();
        // This is the sole LCDock constructor enabling the engine and starting
        // the Swift controller. LCDockPluginEntry.m and LCDPController.start()
        // remain safe and idempotent if both are linked.
        LCDockPluginStart();
        LCDockInstallRetryObservers();
    });
}
