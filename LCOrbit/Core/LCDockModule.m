#import <UIKit/UIKit.h>
#import "LCOrbitCore.h"
#import "LCOrbitMultitask.h"
#import "LCDockMultitaskAdapter.h"

@interface LCDockModule : NSObject <LCOrbitModule>
@property (nonatomic, strong, nullable) LCOrbitContext *context;
@end

@implementation LCDockModule
- (NSString *)moduleIdentifier { return @"LCDock"; }

- (void)orbitDidStartWithContext:(LCOrbitContext *)context {
    self.context = context;
    NSError *enableError = nil;
    BOOL enabled = [LCDockMultitaskAdapter enableDockMultitask:&enableError];
    NSLog(@"[LCDock] Orbit module started; enable=%d managed=%d error=%@",
          enabled, [LCDockMultitaskAdapter isDockMultitaskManaged],
          enableError.localizedDescription);
    // Stage 2 attaches the Seal-style surface to this runtime. At this point
    // the real LCF adaptive task switcher owns task windows and switching.
}

- (void)orbitWillStop {
    self.context = nil;
}
@end

void LCDockModuleRegisterWithOrbit(LCOrbitCore *core) {
    [core registerModule:[LCDockModule new]];
}
