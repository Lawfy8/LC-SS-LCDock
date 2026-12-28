#import <UIKit/UIKit.h>
#import "LCOrbitCore.h"
#import "LCOrbitMultitask.h"
#import "LCDockMultitaskAdapter.h"
#import "LCDockSettingsPanel.h"
#import "LCDockRuntime.h"
#import "LCDockGeometry.h"

@interface LCDockPassThroughView : UIView
@property (nonatomic, weak) UIView *surface;
@end
@implementation LCDockPassThroughView
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    if (!self.surface || self.surface.hidden) return nil;
    CGPoint local = [self convertPoint:point toView:self.surface];
    return [self.surface pointInside:local withEvent:event] ? self.surface : nil;
}
@end

@interface LCDockModule : NSObject <LCOrbitModule>
@property (nonatomic, strong, nullable) LCOrbitContext *context;
@property (nonatomic, strong, nullable) UIWindow *dockWindow;
@property (nonatomic, strong, nullable) UIView *surface;
@property (nonatomic, strong, nullable) NSArray<NSDictionary *> *tasks;
@property (nonatomic, strong, nullable) NSTimer *timer;
@property (nonatomic, strong, nullable) UIButton *settingsEntry;
@property (nonatomic) BOOL expanded;
@property (nonatomic) BOOL dragging;
@end

@implementation LCDockModule
- (NSString *)moduleIdentifier { return @"LCDock"; }

- (BOOL)isHost {
    Class host = NSClassFromString(@"LCOrbitHost");
    SEL sel = NSSelectorFromString(@"isHostUI");
    if (host && [host respondsToSelector:sel]) {
        return ((BOOL (*)(id, SEL))[host methodForSelector:sel])(host, sel);
    }
    return [NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.kdt.livecontainer"];
}

- (void)orbitDidStartWithContext:(LCOrbitContext *)context {
    self.context = context;
    if (![self isHost]) return;
    NSError *error = nil;
    BOOL enabled = [LCDockMultitaskAdapter enableDockMultitask:&error];
    NSLog(@"[LCDock] started enable=%d managed=%d error=%@", enabled,
          [LCDockMultitaskAdapter isDockMultitaskManaged], error.localizedDescription);
    [self installOverlay];
    self.timer = [NSTimer scheduledTimerWithTimeInterval:0.35 target:self
        selector:@selector(refresh) userInfo:nil repeats:YES];
}

- (void)orbitWillStop {
    [self.timer invalidate];
    self.timer = nil;
    self.dockWindow.hidden = YES;
    self.dockWindow = nil;
    [self.settingsEntry removeFromSuperview];
    self.settingsEntry = nil;
    self.surface = nil;
    self.context = nil;
}

- (UIWindowScene *)activeScene {
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if ([scene isKindOfClass:UIWindowScene.class] &&
            scene.activationState == UISceneActivationStateForegroundActive) return (UIWindowScene *)scene;
    }
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if ([scene isKindOfClass:UIWindowScene.class]) return (UIWindowScene *)scene;
    }
    return nil;
}

- (void)installOverlay {
    UIWindowScene *scene = [self activeScene];
    if (!scene) { dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.4*NSEC_PER_SEC)),
        dispatch_get_main_queue(), ^{ if (self.context) [self installOverlay]; }); return; }
    UIWindow *window = [[UIWindow alloc] initWithWindowScene:scene];
    window.windowLevel = UIWindowLevelAlert + 1;
    window.backgroundColor = UIColor.clearColor;
    UIViewController *root = [UIViewController new];
    LCDockPassThroughView *passView = [LCDockPassThroughView new];
    passView.backgroundColor = UIColor.clearColor;
    root.view = passView;
    root.view.backgroundColor = UIColor.clearColor;
    window.rootViewController = root;
    UIView *surface = [UIView new];
    surface.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.16];
    surface.layer.cornerRadius = 28;
    surface.layer.cornerCurve = kCACornerCurveContinuous;
    surface.layer.borderWidth = 1;
    surface.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.45].CGColor;
    surface.layer.shadowColor = UIColor.blackColor.CGColor;
    surface.layer.shadowOpacity = 0.28;
    surface.layer.shadowRadius = 12;
    surface.layer.shadowOffset = CGSizeMake(0, 5);
    [root.view addSubview:surface];
    UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(toggle)];
    [surface addGestureRecognizer:tap];
    self.surface = surface;
    passView.surface = surface;
    self.dockWindow = window;
    window.hidden = NO;
    [self refresh];
}

- (void)toggle {
    if (self.tasks.count == 0 && !self.expanded) {
        self.expanded = YES;
    } else {
        self.expanded = !self.expanded;
    }
    [self refresh];
}

- (void)refresh {
    if (!self.dockWindow || !self.surface) return;
    [self updateSettingsEntry];
    if (self.dragging) return;
    LCDockRuntime *runtime = [LCDockRuntime sharedRuntime];
    [runtime refresh];
    NSArray<NSDictionary *> *tasks = [runtime recentTasks];
    self.tasks = tasks;
    BOOL alwaysShow = [NSUserDefaults.standardUserDefaults boolForKey:@"box.dock.alwaysShow"];
    if (tasks.count == 0 && !self.expanded && !alwaysShow) {
        self.dockWindow.hidden = YES;
        return;
    }
    self.dockWindow.hidden = NO;
    [self.surface.subviews makeObjectsPerformSelector:@selector(removeFromSuperview)];
    UIWindowScene *scene = self.dockWindow.windowScene;
    LCDockEdge edge = [LCDockGeometry edgeFromDefaults];
    BOOL lightGlass = [NSUserDefaults.standardUserDefaults boolForKey:@"box.dock.liquidGlass"];
    self.surface.backgroundColor = lightGlass ? [UIColor colorWithWhite:0.92 alpha:0.26]
                                              : [UIColor colorWithWhite:0.12 alpha:0.48];
    BOOL side = edge != LCDockEdgeBottom;
    NSUserDefaults *dockDefaults = NSUserDefaults.standardUserDefaults;
    CGFloat fraction = [dockDefaults objectForKey:@"box.dock.fraction"] ? [dockDefaults doubleForKey:@"box.dock.fraction"] : 0.5;
    self.surface.frame = [LCDockGeometry frameForEdge:edge screen:scene.screen screenBounds:scene.screen.bounds
        safeInsets:self.dockWindow.safeAreaInsets expanded:self.expanded taskCount:tasks.count fraction:fraction];
    UIVisualEffectView *blur = [[UIVisualEffectView alloc] initWithEffect:
        [UIBlurEffect effectWithStyle:lightGlass ? UIBlurEffectStyleSystemThinMaterialLight
                                                 : UIBlurEffectStyleSystemThinMaterialDark]];
    blur.frame = self.surface.bounds;
    blur.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    blur.layer.cornerRadius = 28;
    blur.layer.cornerCurve = kCACornerCurveContinuous;
    blur.clipsToBounds = YES;
    blur.userInteractionEnabled = NO;
    [self.surface insertSubview:blur atIndex:0];
    if (!self.expanded) {
        UILabel *star = [UILabel new];
        star.text = @"✦";
        star.font = [UIFont systemFontOfSize:19 weight:UIFontWeightSemibold];
        star.textColor = UIColor.whiteColor;
        star.textAlignment = NSTextAlignmentCenter;
        star.frame = self.surface.bounds;
        [self.surface addSubview:star];
        id breathingValue = [NSUserDefaults.standardUserDefaults objectForKey:@"box.dock.breathing"];
        BOOL breathingEnabled = breathingValue ? [breathingValue boolValue] : YES;
        if (breathingEnabled) {
            CABasicAnimation *scale = [CABasicAnimation animationWithKeyPath:@"transform.scale"];
            scale.fromValue = @0.94;
            scale.toValue = @1.07;
            scale.duration = 1.9;
            scale.autoreverses = YES;
            scale.repeatCount = HUGE_VALF;
            scale.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
            [star.layer addAnimation:scale forKey:@"lcdock.breath.scale"];
            CABasicAnimation *glow = [CABasicAnimation animationWithKeyPath:@"opacity"];
            glow.fromValue = @0.72;
            glow.toValue = @1.0;
            glow.duration = 1.9;
            glow.autoreverses = YES;
            glow.repeatCount = HUGE_VALF;
            [star.layer addAnimation:glow forKey:@"lcdock.breath.glow"];
        }
        return;
    }
    if (tasks.count == 0) {
        UILabel *empty = [UILabel new];
        empty.text = @"暂无任务";
        empty.font = [UIFont systemFontOfSize:12 weight:UIFontWeightMedium];
        empty.textColor = [UIColor colorWithWhite:1 alpha:0.85];
        empty.textAlignment = NSTextAlignmentCenter;
        empty.frame = self.surface.bounds;
        [self.surface addSubview:empty];
        return;
    }
    UIButton *home = [UIButton buttonWithType:UIButtonTypeCustom];
    home.frame = side ? CGRectMake(10, 12, 48, 52) : CGRectMake(12, 9, 48, 52);
    home.backgroundColor = [UIColor colorWithWhite:1 alpha:0.16];
    home.layer.cornerRadius = 12;
    [home setTitle:@"⌂" forState:UIControlStateNormal];
    home.titleLabel.font = [UIFont systemFontOfSize:24 weight:UIFontWeightSemibold];
    [home addTarget:self action:@selector(goHome) forControlEvents:UIControlEventTouchUpInside];
    [self.surface addSubview:home];
    for (NSUInteger i = 0; i < tasks.count; i++) {
        NSDictionary *task = tasks[i];
        UIButton *button = [UIButton buttonWithType:UIButtonTypeCustom];
        button.frame = side ? CGRectMake(10, 12 + (i + 1) * 56.0, 48, 52)
                            : CGRectMake(12 + (i + 1) * 56.0, 9, 48, 52);
        button.backgroundColor = [UIColor colorWithWhite:1 alpha:0.20];
        button.layer.cornerRadius = 12;
        button.titleLabel.font = [UIFont systemFontOfSize:18 weight:UIFontWeightSemibold];
        NSString *title = task[@"title"];
        [button setTitle:(title.length ? [title substringToIndex:1] : @"?") forState:UIControlStateNormal];
        [button setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
        UIImage *appIcon = [LCDockGeometry iconForTask:task size:34];
        if (appIcon) {
            [button setTitle:@"" forState:UIControlStateNormal];
            [button setImage:appIcon forState:UIControlStateNormal];
            button.imageView.contentMode = UIViewContentModeScaleAspectFit;
            button.imageView.layer.cornerRadius = 8;
            button.imageView.clipsToBounds = YES;
        }
        button.tag = (NSInteger)i;
        [button addTarget:self action:@selector(tapTask:) forControlEvents:UIControlEventTouchUpInside];
        UILongPressGestureRecognizer *hold = [[UILongPressGestureRecognizer alloc]
            initWithTarget:self action:@selector(holdTask:)];
        [button addGestureRecognizer:hold];
        UIPanGestureRecognizer *drag = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(dragTask:)];
        [button addGestureRecognizer:drag];
        [self.surface addSubview:button];
        UIView *dot = [UIView new];
        dot.frame = CGRectMake(22, 57, 5, 5);
        dot.layer.cornerRadius = 2.5;
        if ([task[@"active"] boolValue]) {
            dot.backgroundColor = [UIColor colorWithRed:0.22 green:0.92 blue:0.52 alpha:1];
        } else if ([task[@"running"] boolValue]) {
            dot.backgroundColor = [UIColor colorWithWhite:1 alpha:0.82];
        } else {
            dot.backgroundColor = UIColor.clearColor;
            dot.layer.borderWidth = 1;
            dot.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.65].CGColor;
        }
        [button addSubview:dot];
    }
}

- (void)dragTask:(UIPanGestureRecognizer *)gesture {
    if (![gesture.view isKindOfClass:UIButton.class]) return;
    UIButton *button = (UIButton *)gesture.view;
    NSString *edge = [NSUserDefaults.standardUserDefaults stringForKey:@"box.dock.edge"] ?: @"bottom";
    BOOL side = [edge isEqualToString:@"left"] || [edge isEqualToString:@"right"];
    if (gesture.state == UIGestureRecognizerStateBegan) {
        self.dragging = YES;
        button.transform = CGAffineTransformMakeScale(1.12, 1.12);
    } else if (gesture.state == UIGestureRecognizerStateChanged) {
        CGPoint translation = [gesture translationInView:self.surface];
        CGFloat distance = side ? translation.y : translation.x;
        NSInteger delta = (NSInteger)llround(distance / 56.0);
        NSInteger target = button.tag + delta;
        target = MAX(0, MIN(target, (NSInteger)self.tasks.count - 1));
        if (target != button.tag) {
            NSMutableArray *reordered = [self.tasks mutableCopy];
            NSDictionary *moving = reordered[button.tag];
            [reordered removeObjectAtIndex:button.tag];
            [reordered insertObject:moving atIndex:target];
            self.tasks = reordered;
            button.tag = target;
            NSMutableArray *uuids = [NSMutableArray array];
            for (NSDictionary *task in self.tasks) if ([task[@"uuid"] isKindOfClass:NSString.class]) [uuids addObject:task[@"uuid"]];
            [NSUserDefaults.standardUserDefaults setObject:uuids forKey:@"box.dock.order.v1"];
        }
    } else if (gesture.state == UIGestureRecognizerStateEnded || gesture.state == UIGestureRecognizerStateCancelled) {
        self.dragging = NO;
        button.transform = CGAffineTransformIdentity;
        [self refresh];
    }
}

- (CGRect)multitaskRowRectInView:(UIView *)view window:(UIWindow *)window depth:(NSInteger)depth {
    if (depth > 24 || !view || view.hidden || view.alpha < 0.03) return CGRectNull;
    NSString *text = nil;
    if ([view isKindOfClass:UILabel.class]) text = ((UILabel *)view).text;
    if (text.length == 0) text = view.accessibilityLabel;
    if ([text isEqualToString:@"多任务"] || [text isEqualToString:@"Multitasking"]) {
        CGRect rect = [view convertRect:view.bounds toView:window];
        if (rect.size.width > 0 && rect.size.height > 0) return rect;
    }
    NSArray *elements = view.accessibilityElements;
    if ([elements isKindOfClass:NSArray.class]) {
        for (id element in elements) {
            if (![element respondsToSelector:@selector(accessibilityLabel)]) continue;
            NSString *label = [element accessibilityLabel];
            if (![label isKindOfClass:NSString.class]) continue;
            if (![label isEqualToString:@"多任务"] && ![label isEqualToString:@"Multitasking"]) continue;
            if ([element respondsToSelector:@selector(accessibilityFrame)]) {
                CGRect screenRect = [element accessibilityFrame];
                CGRect rect = [window convertRect:screenRect fromWindow:nil];
                if (rect.size.width > 0 && rect.size.height > 0) return rect;
            }
        }
    }
    for (UIView *sub in view.subviews) {
        CGRect rect = [self multitaskRowRectInView:sub window:window depth:depth + 1];
        if (!CGRectIsNull(rect)) return rect;
    }
    return CGRectNull;
}

- (void)updateSettingsEntry {
    UIWindow *host = nil;
    for (UIWindow *candidate in self.dockWindow.windowScene.windows) {
        if (!candidate.hidden && candidate.windowLevel == UIWindowLevelNormal && candidate.rootViewController) { host = candidate; break; }
    }
    if (!host) { self.settingsEntry.hidden = YES; return; }
    CGRect row = [self multitaskRowRectInView:host.rootViewController.view window:host depth:0];
    if (CGRectIsNull(row) || CGRectGetMaxY(row) < 0 || CGRectGetMinY(row) > CGRectGetHeight(host.bounds)) {
        self.settingsEntry.hidden = YES; return;
    }
    if (!self.settingsEntry) {
        UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
        button.backgroundColor = UIColor.secondarySystemGroupedBackgroundColor;
        button.layer.cornerRadius = 16;
        button.layer.cornerCurve = kCACornerCurveContinuous;
        [button setTitle:@"Dock 与星点        ›" forState:UIControlStateNormal];
        [button setTitleColor:UIColor.labelColor forState:UIControlStateNormal];
        button.titleLabel.font = [UIFont systemFontOfSize:17 weight:UIFontWeightMedium];
        button.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
        button.contentEdgeInsets = UIEdgeInsetsMake(0, 16, 0, 16);
        [button addTarget:self action:@selector(openDockSettings) forControlEvents:UIControlEventTouchUpInside];
        [host addSubview:button];
        self.settingsEntry = button;
    }
    self.settingsEntry.hidden = NO;
    CGFloat y = CGRectGetMaxY(row) + 8;
    self.settingsEntry.frame = CGRectMake(16, y, CGRectGetWidth(host.bounds) - 32, 52);
}

- (void)openDockSettings {
    UIViewController *top = self.dockWindow.rootViewController;
    while (top.presentedViewController) top = top.presentedViewController;
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:[LCDockSettingsPanel new]];
    nav.modalPresentationStyle = UIModalPresentationPageSheet;
    if (@available(iOS 15.0, *)) nav.sheetPresentationController.detents = @[[UISheetPresentationControllerDetent largeDetent]];
    [top presentViewController:nav animated:YES completion:nil];
}

- (void)goHome {
    [LCDockMultitaskAdapter returnDockHome];
    self.expanded = NO;
    [self refresh];
}

- (void)holdTask:(UILongPressGestureRecognizer *)gesture {
    if (gesture.state != UIGestureRecognizerStateBegan) return;
    UIView *button = gesture.view;
    if (![button isKindOfClass:UIButton.class]) return;
    NSInteger index = ((UIButton *)button).tag;
    if (index < 0 || index >= (NSInteger)self.tasks.count) return;
    NSDictionary *task = self.tasks[index];
    UIAlertController *menu = [UIAlertController alertControllerWithTitle:task[@"title"]
        message:nil preferredStyle:UIAlertControllerStyleActionSheet];
    __weak typeof(self) weakSelf = self;
    BOOL running = [task[@"running"] boolValue];
    [menu addAction:[UIAlertAction actionWithTitle:(running ? @"切换到此任务" : @"重新启动") style:UIAlertActionStyleDefault
        handler:^(UIAlertAction *action) {
            NSError *error = nil;
            if (running) [LCDockRuntime.sharedRuntime activateTask:task error:&error];
            else [LCDockRuntime.sharedRuntime restartTaskForRecord:task error:&error];
            weakSelf.expanded = NO;
            [weakSelf refresh];
        }]];
    if (running) {
    [menu addAction:[UIAlertAction actionWithTitle:@"结束运行" style:UIAlertActionStyleDestructive
        handler:^(UIAlertAction *action) {
            NSError *error = nil;
            [LCDockRuntime.sharedRuntime closeTask:task error:&error];
            [weakSelf refresh];
        }]];
    }
    [menu addAction:[UIAlertAction actionWithTitle:@"从 Dock 隐藏" style:UIAlertActionStyleDefault
        handler:^(UIAlertAction *action) {
            [LCDockRuntime.sharedRuntime hideUUID:task[@"uuid"]];
            [weakSelf refresh];
        }]];
    [menu addAction:[UIAlertAction actionWithTitle:@"Dock 位置：左/底/右循环" style:UIAlertActionStyleDefault
        handler:^(UIAlertAction *action) {
            NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
            NSString *edge = [defaults stringForKey:@"box.dock.edge"] ?: @"bottom";
            NSString *next = [edge isEqualToString:@"bottom"] ? @"left" :
                ([edge isEqualToString:@"left"] ? @"right" : @"bottom");
            [defaults setObject:next forKey:@"box.dock.edge"];
            [weakSelf refresh];
        }]];
    [menu addAction:[UIAlertAction actionWithTitle:@"切换 Dock 玻璃/磨砂外观" style:UIAlertActionStyleDefault
        handler:^(UIAlertAction *action) {
            NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
            [defaults setBool:![defaults boolForKey:@"box.dock.liquidGlass"] forKey:@"box.dock.liquidGlass"];
            [weakSelf refresh];
        }]];
    [menu addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    UIViewController *host = self.dockWindow.rootViewController;
    if (UIDevice.currentDevice.userInterfaceIdiom == UIUserInterfaceIdiomPad) {
        menu.popoverPresentationController.sourceView = button;
        menu.popoverPresentationController.sourceRect = button.bounds;
    }
    [host presentViewController:menu animated:YES completion:nil];
}

- (void)tapTask:(UIButton *)sender {
    if (sender.tag < 0 || sender.tag >= (NSInteger)self.tasks.count) return;
    NSDictionary *task = self.tasks[sender.tag];
    NSError *error = nil;
    BOOL running = [task[@"running"] boolValue];
    BOOL ok = running ? [LCDockRuntime.sharedRuntime activateTask:task error:&error]
                      : [LCDockRuntime.sharedRuntime restartTaskForRecord:task error:&error];
    NSLog(@"[LCDock] activate %@ ok=%d error=%@", task[@"title"], ok, error.localizedDescription);
    self.expanded = NO;
    [self refresh];
}
@end

void LCDockModuleRegisterWithOrbit(LCOrbitCore *core) {
    [core registerModule:[LCDockModule new]];
}
