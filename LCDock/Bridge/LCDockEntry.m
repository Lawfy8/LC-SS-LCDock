#import <UIKit/UIKit.h>
#import "../../LCOrbit/Core/LCOrbitMultitask.h"
#import "../../LCOrbit/Core/LCOrbitHost.h"
#import "../../LCOrbit/Core/LCOrbitStorage.h"
#import "LCDockOrbitBridge.h"

static BOOL LCDockHooksRetryScheduled = NO;
extern void LCDockPluginStart(void);

static void LCDockRetryEnable(void) {
    if (![LCOrbitHost isHostUI]) return;
    NSError *error = nil;
    // The reused LCOrbit engine keeps its historical module gate. LCDock is
    // the only UI module in this dylib, so keep that gate open without
    // compiling or registering LCFloatingMenuModule.
    LCOrbitPreferences *prefs = [LCOrbitStorage preferences];
    [prefs setObject:@YES forKey:@"LCOrbit.module.FloatingMenu.enabled"];
    if (![LCOrbitMultitask isEnabled]) {
        if (![LCOrbitMultitask setEnabled:YES error:&error]) {
            NSLog(@"[LCDock] multitask enable failed: %@", error.localizedDescription);
        }
    } else {
        [LCOrbitMultitask installHooksWithError:&error];
    }
    error = nil;
    if (![LCOrbitMultitask setUseAdaptiveSwitcher:YES error:&error]) {
        NSLog(@"[LCDock] adaptive switcher failed: %@", error.localizedDescription);
    }
    [LCOrbitMultitask refreshPresentation];
    NSLog(@"[LCDock] engine enabled=%d managed=%d", [LCOrbitMultitask isEnabled],
          [LCOrbitMultitask isManagingWindows]);
}

__attribute__((constructor)) static void LCDockEntry(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        LCDockOrbitLog(@"[LCDock] LCDockEntry constructor on main");
        LCDockRetryEnable();
        // Start the Swift controller from this second ObjC constructor too;
        // LCDPController.start() is idempotent. This keeps startup working even
        // if the other constructor's Swift symbol binding is stripped.
        LCDockPluginStart();
        if (!LCDockHooksRetryScheduled) {
            LCDockHooksRetryScheduled = YES;
            [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationDidBecomeActiveNotification
                object:nil queue:NSOperationQueue.mainQueue usingBlock:^(__unused NSNotification *note) {
                    [LCOrbitStorage reloadWithError:nil];
                    LCDockRetryEnable();
                }];
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.8 * NSEC_PER_SEC)),
                dispatch_get_main_queue(), ^{ LCDockRetryEnable(); });
        }
    });
}
