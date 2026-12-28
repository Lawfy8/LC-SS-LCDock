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
    // The full Dock UI layer will be attached here in the next integration
    // stage. Keep activation idempotent and let FloatingMenu own the actual
    // adaptive switcher when the user has not explicitly enabled Dock.
    NSLog(@"[LCDock] Orbit module started; multitask managed=%d",
          [LCDockMultitaskAdapter isDockMultitaskManaged]);
}

- (void)orbitWillStop {
    self.context = nil;
}
@end

void LCDockModuleRegisterWithOrbit(LCOrbitCore *core) {
    [core registerModule:[LCDockModule new]];
}
