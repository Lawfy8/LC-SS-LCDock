#import <UIKit/UIKit.h>
#import "../../LCOrbit/Core/LCOrbitMultitask.h"
#import "../../LCOrbit/Core/LCOrbitHost.h"
#import "../../LCOrbit/Core/LCOrbitStorage.h"
#import "LCDockOrbitBridge.h"

static BOOL LCDockHooksRetryScheduled = NO;
static UIWindow *LCDockDiagnosticWindow = nil;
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
        if (!LCDockDiagnosticWindow) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.2 * NSEC_PER_SEC)),
                dispatch_get_main_queue(), ^{
                if (LCDockDiagnosticWindow) return;
                UIWindowScene *scene = nil;
                for (UIScene *candidate in UIApplication.sharedApplication.connectedScenes) {
                    if ([candidate isKindOfClass:UIWindowScene.class] &&
                        candidate.activationState == UISceneActivationStateForegroundActive) { scene = (UIWindowScene *)candidate; break; }
                }
                if (!scene) return;
                UIWindow *w = [[UIWindow alloc] initWithWindowScene:scene];
                w.windowLevel = UIWindowLevelAlert + 3;
                w.backgroundColor = UIColor.clearColor;
                UIViewController *vc = [UIViewController new];
                vc.view.backgroundColor = UIColor.clearColor;
                UILabel *label = [UILabel new];
                label.text = @"✦ LCDock 已加载";
                label.font = [UIFont systemFontOfSize:12 weight:UIFontWeightSemibold];
                label.textColor = UIColor.whiteColor;
                label.textAlignment = NSTextAlignmentCenter;
                label.backgroundColor = [UIColor colorWithRed:0.05 green:0.45 blue:0.95 alpha:0.9];
                label.layer.cornerRadius = 12;
                label.clipsToBounds = YES;
                CGRect bounds = scene.screen.bounds;
                label.frame = CGRectMake((bounds.size.width-140)/2, bounds.size.height-92, 140, 26);
                vc.view.userInteractionEnabled = NO;
                [vc.view addSubview:label];
                w.rootViewController = vc;
                w.hidden = NO;
                LCDockDiagnosticWindow = w;
                LCDockOrbitLog(@"[LCDock] ObjC diagnostic badge visible");
            });
        }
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
