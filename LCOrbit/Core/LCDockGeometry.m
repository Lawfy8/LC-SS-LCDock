#import "LCDockGeometry.h"

#import <math.h>

static const CGFloat kLCDockIconStride = 56.0;
static const CGFloat kLCDockPadding = 12.0;
static const CGFloat kLCDockBottomMaxInset = 16.0;
static const CGFloat kLCDockBottomGap = 18.0;
static const CGFloat kLCDockSideGap = 8.0;
static const CGFloat kLCDockBottomExpandedHeight = 70.0;

static CGFloat LCDockClamp01(CGFloat value) {
    if (!isfinite(value)) return 0.5;
    return fmin(1.0, fmax(0.0, value));
}

static UIEdgeInsets LCDockSafeInsets(UIEdgeInsets insets, CGFloat width, CGFloat height) {
    insets.top = isfinite(insets.top) ? fmin(fmax(0.0, insets.top), height) : 0.0;
    insets.bottom = isfinite(insets.bottom) ? fmin(fmax(0.0, insets.bottom), height) : 0.0;
    insets.left = isfinite(insets.left) ? fmin(fmax(0.0, insets.left), width) : 0.0;
    insets.right = isfinite(insets.right) ? fmin(fmax(0.0, insets.right), width) : 0.0;
    return insets;
}

static void LCDockAddIconName(NSMutableArray<NSString *> *names, id value) {
    if (![value isKindOfClass:NSString.class] || [(NSString *)value length] == 0) return;
    if (![names containsObject:value]) [names addObject:value];
}

static void LCDockAddIconFiles(NSMutableArray<NSString *> *names, id value) {
    if (![value isKindOfClass:NSArray.class]) return;
    for (id item in [(NSArray *)value reverseObjectEnumerator]) LCDockAddIconName(names, item);
}

@implementation LCDockGeometry

+ (LCDockEdge)edgeFromDefaults {
    id stored = [NSUserDefaults.standardUserDefaults objectForKey:@"box.dock.edge"];
    if (![stored isKindOfClass:NSString.class]) return LCDockEdgeBottom;
    NSString *edge = [[(NSString *)stored lowercaseString]
        stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if ([edge isEqualToString:@"bottom"]) return LCDockEdgeBottom;
    if ([edge isEqualToString:@"left"]) return LCDockEdgeLeft;
    if ([edge isEqualToString:@"right"]) return LCDockEdgeRight;
    return LCDockEdgeBottom;
}

+ (CGRect)frameForEdge:(LCDockEdge)edge
                screen:(UIScreen *)screen
          screenBounds:(CGRect)screenBounds
            safeInsets:(UIEdgeInsets)safeInsets
              expanded:(BOOL)expanded
             taskCount:(NSUInteger)taskCount
              fraction:(CGFloat)fraction {
    CGRect bounds = CGRectIsEmpty(screenBounds) && screen ? screen.bounds : screenBounds;
    CGFloat width = bounds.size.width;
    CGFloat height = bounds.size.height;
    if (!isfinite(width) || !isfinite(height) || width <= 0.0 || height <= 0.0) return CGRectZero;

    UIEdgeInsets safe = LCDockSafeInsets(safeInsets, width, height);
    BOOL side = edge == LCDockEdgeLeft || edge == LCDockEdgeRight;
    CGFloat natural = ((CGFloat)taskCount + 1.0) * kLCDockIconStride + 2.0 * kLCDockPadding;
    CGFloat surfaceWidth = 0.0;
    CGFloat surfaceHeight = 0.0;

    if (!expanded) {
        surfaceWidth = side ? 68.0 : 84.0;
        surfaceHeight = side ? 72.0 : 34.0;
    } else if (!side) {
        surfaceWidth = fmin(fmax(0.0, width - 2.0 * kLCDockBottomMaxInset), natural);
        surfaceHeight = kLCDockBottomExpandedHeight;
    } else {
        surfaceWidth = 68.0;
        surfaceHeight = fmin(fmax(0.0, height - 80.0), natural);
    }

    CGFloat f = LCDockClamp01(fraction);
    CGFloat x = 0.0;
    CGFloat y = 0.0;
    if (!side) {
        CGFloat usableWidth = fmax(0.0, width - safe.left - safe.right);
        CGFloat travel = fmax(0.0, usableWidth - surfaceWidth);
        // Keep the 16pt horizontal breathing room when there is space; on a
        // narrow usable width, center instead of producing a negative range.
        CGFloat margin = fmin(kLCDockBottomMaxInset, travel * 0.5);
        x = safe.left + margin + (travel - 2.0 * margin) * f;
        y = fmax(safe.top, height - safe.bottom - surfaceHeight - kLCDockBottomGap);
    } else {
        CGFloat usableHeight = fmax(0.0, height - safe.top - safe.bottom);
        CGFloat travel = fmax(0.0, usableHeight - surfaceHeight);
        x = edge == LCDockEdgeLeft ? safe.left + kLCDockSideGap
                                   : width - safe.right - surfaceWidth - kLCDockSideGap;
        x = fmin(fmax(x, safe.left), fmax(safe.left, width - safe.right - surfaceWidth));
        y = safe.top + travel * f;
    }
    return CGRectMake(bounds.origin.x + x, bounds.origin.y + y, surfaceWidth, surfaceHeight);
}

+ (UIImage *)iconForTask:(NSDictionary<NSString *, id> *)task size:(CGFloat)size {
    (void)size; // The image view owns display sizing; preserve bundle scale here.
    @try {
        id folder = task[@"folder"];
        if (![folder isKindOfClass:NSString.class] || [(NSString *)folder length] == 0) return nil;
        NSBundle *bundle = [NSBundle bundleWithPath:folder];
        NSDictionary *info = bundle.infoDictionary;
        if (!bundle || ![info isKindOfClass:NSDictionary.class]) return nil;

        NSMutableArray<NSString *> *names = [NSMutableArray array];
        BOOL pad = UITraitCollection.currentTraitCollection.userInterfaceIdiom == UIUserInterfaceIdiomPad;
        NSArray<NSString *> *containerKeys = pad
            ? @[@"CFBundleIcons~ipad", @"CFBundleIcons"]
            : @[@"CFBundleIcons", @"CFBundleIcons~ipad"];
        for (NSString *key in containerKeys) {
            id icons = info[key];
            if (![icons isKindOfClass:NSDictionary.class]) continue;
            id primary = icons[@"CFBundlePrimaryIcon"];
            if (![primary isKindOfClass:NSDictionary.class]) continue;
            LCDockAddIconName(names, primary[@"CFBundleIconName"]);
            LCDockAddIconFiles(names, primary[@"CFBundleIconFiles"]);
        }
        LCDockAddIconFiles(names, info[@"CFBundleIconFiles"]);
        LCDockAddIconName(names, info[@"CFBundleIconFile"]);
        LCDockAddIconName(names, info[@"CFBundleIconName"]);

        for (NSString *name in names) {
            UIImage *image = nil;
            @try {
                image = [UIImage imageNamed:name inBundle:bundle compatibleWithTraitCollection:nil];
            } @catch (NSException *exception) {
                (void)exception;
                image = nil;
            }
            if (image) return image;
        }
        return nil;
    } @catch (NSException *exception) {
        (void)exception;
        return nil;
    }
}

@end
