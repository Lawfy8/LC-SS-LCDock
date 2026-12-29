#import "LCDockOrbitBridge.h"

#import "../../LCOrbit/Core/LCOrbitGuestService.h"
#import "../../LCOrbit/Core/LCOrbitHost.h"
#import "../../LCOrbit/Core/LCOrbitLog.h"
#import "../../LCOrbit/Core/LCOrbitMultitask.h"
#import "../../LCOrbit/Core/LCOrbitStorage.h"
#import <objc/message.h>

// These values mirror the constants exported by LCOrbitMultitask.m.
NSNotificationName const LCDockOrbitConfigChangedNotification = @"LCOrbitMultitaskConfigurationChanged";
NSNotificationName const LCDockOrbitMenuRequestedNotification = @"LCOrbitMultitaskMenuRequested";
NSNotificationName const LCDockOrbitLaunchFailedNotification = @"LCOrbitMultitaskLaunchFailed";

static NSString *const LCDockOrbitModuleEnabledKey = @"LCOrbit.module.FloatingMenu.enabled";

static BOOL LCDockOrbitFail(NSError * _Nullable * _Nullable error, NSString *message) {
    if (error) {
        *error = [NSError errorWithDomain:@"LCDockOrbitBridge"
                                     code:1
                                 userInfo:@{NSLocalizedDescriptionKey: message}];
    }
    return NO;
}

BOOL LCDockOrbitHost(void) {
    return [LCOrbitHost isHostUI];
}

BOOL LCDockOrbitEnsureEnabled(NSError * _Nullable * _Nullable error) {
    if (error) *error = nil;
    if (!NSThread.isMainThread) {
        return LCDockOrbitFail(error, @"只能在主线程启用 Dock 多任务。");
    }
    if (![LCOrbitHost isHostUI]) {
        return LCDockOrbitFail(error, @"只能在 LiveContainer 宿主中启用 Dock 多任务。");
    }

    LCOrbitPreferences *preferences = [LCOrbitStorage preferences];
    [preferences setObject:@YES forKey:LCDockOrbitModuleEnabledKey];
    NSError *writeError = [LCOrbitStorage lastError];
    if (writeError) {
        if (error) *error = writeError;
        return NO;
    }

    NSError *operationError = nil;
    if ([LCOrbitMultitask isEnabled]) {
        if (![LCOrbitMultitask installHooksWithError:&operationError]) {
            if (error) *error = operationError;
            return NO;
        }
    } else if (![LCOrbitMultitask setEnabled:YES error:&operationError]) {
        if (error) *error = operationError;
        return NO;
    }

    BOOL adaptive = [LCOrbitMultitask setUseAdaptiveSwitcher:YES error:&operationError];
    [LCOrbitMultitask refreshPresentation];
    if (!adaptive) {
        if (error) *error = operationError;
        return NO;
    }
    return YES;
}

BOOL LCDockOrbitIsManaged(void) {
    return [LCOrbitMultitask isEnabled] && [LCOrbitMultitask isManagingWindows];
}

BOOL LCDockOrbitIsEnabled(void) {
    return [LCOrbitMultitask isEnabled];
}

NSArray<NSDictionary *> *LCDockOrbitRunningTasks(void) {
    return [LCOrbitMultitask runningTasks] ?: @[];
}

BOOL LCDockOrbitActivateTask(NSDictionary *task, NSError * _Nullable * _Nullable error) {
    if (error) *error = nil;
    return [LCOrbitMultitask activateTask:task error:error];
}

BOOL LCDockOrbitCloseTask(NSDictionary *task, NSError * _Nullable * _Nullable error) {
    if (error) *error = nil;
    return [LCOrbitMultitask closeTask:task error:error];
}

BOOL LCDockOrbitLaunchGuest(NSDictionary *guest, NSError * _Nullable * _Nullable error) {
    if (error) *error = nil;
    return [LCOrbitMultitask launchGuest:guest error:error];
}

void LCDockOrbitShowHome(void) {
    [LCOrbitMultitask showHome];
}

NSArray<NSDictionary *> *LCDockOrbitInstalledApps(void) {
    Class service = NSClassFromString(@"LCOrbitGuestService");
    SEL selector = NSSelectorFromString(@"installedApps");
    @try {
        if (service && [service respondsToSelector:selector]) {
            id apps = ((id (*)(id, SEL))objc_msgSend)((id)service, selector);
            if ([apps isKindOfClass:NSArray.class]) {
                return (NSArray<NSDictionary *> *)apps;
            }
        }
    } @catch (__unused NSException *exception) {
    }
    return @[];
}

static void LCDockOrbitAddIconName(NSMutableArray<NSString *> *names, id value) {
    if (![value isKindOfClass:NSString.class] || [(NSString *)value length] == 0) return;
    NSString *name = (NSString *)value;
    if (![names containsObject:name]) [names addObject:name];
}

static void LCDockOrbitAddIconFiles(NSMutableArray<NSString *> *names, id files) {
    if (![files isKindOfClass:NSArray.class]) return;
    for (id value in [(NSArray *)files reverseObjectEnumerator]) {
        LCDockOrbitAddIconName(names, value);
    }
}

UIImage * _Nullable LCDockOrbitIconForTask(NSDictionary *task, CGFloat size) {
    (void)size;
    if (![task isKindOfClass:NSDictionary.class]) return nil;
    id folderValue = task[@"folder"];
    if (![folderValue isKindOfClass:NSString.class] || [(NSString *)folderValue length] == 0) return nil;
    NSString *folder = (NSString *)folderValue;

    for (NSString *file in @[@"LCAppIconLight.png", @"LCAppIconDark.png"]) {
        UIImage *icon = [UIImage imageWithContentsOfFile:[folder stringByAppendingPathComponent:file]];
        if (icon) return icon;
    }

    NSDictionary *info = [NSDictionary dictionaryWithContentsOfFile:
        [folder stringByAppendingPathComponent:@"Info.plist"]];
    if (![info isKindOfClass:NSDictionary.class]) return nil;

    id iconsValue = info[@"CFBundleIcons"];
    if (!iconsValue) iconsValue = info[@"CFBundleIcons~ipad"];
    NSDictionary *icons = [iconsValue isKindOfClass:NSDictionary.class] ? iconsValue : nil;
    id primaryValue = icons[@"CFBundlePrimaryIcon"];
    NSDictionary *primary = [primaryValue isKindOfClass:NSDictionary.class] ? primaryValue : nil;

    NSMutableArray<NSString *> *names = [NSMutableArray array];
    LCDockOrbitAddIconName(names, primary[@"CFBundleIconName"]);
    LCDockOrbitAddIconName(names, info[@"CFBundleIconFile"]);
    LCDockOrbitAddIconFiles(names, primary[@"CFBundleIconFiles"]);
    LCDockOrbitAddIconFiles(names, info[@"CFBundleIconFiles"]);
    LCDockOrbitAddIconName(names, info[@"CFBundleIconName"]);

    NSBundle *bundle = [NSBundle bundleWithPath:folder];
    for (NSString *name in names) {
        UIImage *icon = nil;
        @try {
            if (bundle) {
                icon = [UIImage imageNamed:name
                                  inBundle:bundle
              compatibleWithTraitCollection:nil];
            }
        } @catch (__unused NSException *exception) {
            icon = nil;
        }
        if (icon) return icon;

        NSString *base = name.stringByDeletingPathExtension;
        for (NSString *variant in @[
            name,
            [base stringByAppendingString:@"@3x.png"],
            [base stringByAppendingString:@"@2x.png"],
            [base stringByAppendingString:@".png"]
        ]) {
            icon = [UIImage imageWithContentsOfFile:
                [folder stringByAppendingPathComponent:variant]];
            if (icon) return icon;
        }
    }
    return nil;
}

NSString * _Nullable LCDockOrbitDisplayName(NSDictionary *task) {
    if (![task isKindOfClass:NSDictionary.class]) return nil;
    id title = task[@"title"];
    if ([title isKindOfClass:NSString.class] && [(NSString *)title length] > 0) {
        return (NSString *)title;
    }
    id path = task[@"path"];
    if ([path isKindOfClass:NSString.class] && [(NSString *)path length] > 0) {
        NSString *name = [(NSString *)path lastPathComponent];
        return name.length > 0 ? name : nil;
    }
    return nil;
}

void LCDockOrbitLog(NSString *message) {
    NSLog(@"%@", message);
    @try {
        NSString *docs = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject;
        if (docs.length) {
            NSString *path = [docs stringByAppendingPathComponent:@"LCDock.log"];
            if (![NSFileManager.defaultManager fileExistsAtPath:path])
                [NSFileManager.defaultManager createFileAtPath:path contents:nil attributes:nil];
            NSFileHandle *handle = [NSFileHandle fileHandleForWritingAtPath:path];
            [handle seekToEndOfFile];
            NSString *line = [NSString stringWithFormat:@"%@ %@\n", NSDate.date, message ?: @""];
            [handle writeData:[line dataUsingEncoding:NSUTF8StringEncoding]];
            [handle closeFile];
        }
    } @catch (__unused NSException *exception) {
    }
    Class logClass = NSClassFromString(@"LCOrbitLog");
    SEL selector = NSSelectorFromString(@"appendEvent:details:kind:");
    if (!logClass || ![logClass respondsToSelector:selector]) return;
    @try {
        ((void (*)(id, SEL, NSString *, id, NSString *))objc_msgSend)(
            (id)logClass, selector, message, nil, @"runtime");
    } @catch (__unused NSException *exception) {
    }
}

static BOOL LCDockFindLabelRecursive(UIView *view, UIWindow *window, NSSet<NSString *> *labels,
                                     NSUInteger *remaining, CGRect *outRect) {
    if (!view || !*remaining || view.hidden || view.alpha < 0.03) return NO;
    --*remaining;
    NSString *text = nil;
    if ([view isKindOfClass:UILabel.class]) text = ((UILabel *)view).text;
    if (text.length == 0) text = view.accessibilityLabel;
    if (text.length && [labels containsObject:text]) {
        CGRect rect = [view convertRect:view.bounds toView:window];
        if (!CGRectIsNull(rect) && rect.size.width > 20 && rect.size.height > 0 &&
            rect.size.height <= 140 && rect.origin.y >= -rect.size.height &&
            rect.origin.y <= CGRectGetHeight(window.bounds)) {
            *outRect = rect;
            return YES;
        }
    }
    NSArray *elements = view.accessibilityElements;
    if ([elements isKindOfClass:NSArray.class]) {
        for (id element in elements) {
            if (!*remaining) break;
            --*remaining;
            if (![element respondsToSelector:@selector(accessibilityLabel)] ||
                ![element respondsToSelector:@selector(accessibilityFrame)]) continue;
            NSString *name = [element accessibilityLabel];
            if (![name isKindOfClass:NSString.class] || ![labels containsObject:name]) continue;
            CGRect screenRect = [element accessibilityFrame];
            CGRect rect = [window convertRect:screenRect fromWindow:nil];
            if (!CGRectIsNull(rect) && rect.size.width > 20 && rect.size.height > 0) {
                *outRect = rect;
                return YES;
            }
        }
    }
    for (UIView *child in view.subviews) {
        if (LCDockFindLabelRecursive(child, window, labels, remaining, outRect)) return YES;
    }
    return NO;
}

BOOL LCDockOrbitFindLabelRect(UIWindow *window, NSArray<NSString *> *labels, CGRect *outRect) {
    if (!window.rootViewController.view || labels.count == 0 || !outRect) return NO;
    NSUInteger remaining = 2200;
    return LCDockFindLabelRecursive(window.rootViewController.view, window,
                                    [NSSet setWithArray:labels], &remaining, outRect);
}
