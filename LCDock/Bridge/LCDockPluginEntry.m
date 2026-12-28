#import <Foundation/Foundation.h>
#import "LCDockOrbitBridge.h"

extern void LCDockPluginStart(void);

__attribute__((constructor))
static void LCDockPluginConstructor(void) {
    LCDockOrbitLog(@"[LCDock] dylib constructor");
    LCDockPluginStart();
}
