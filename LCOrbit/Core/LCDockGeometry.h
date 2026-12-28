#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, LCDockEdge) {
    LCDockEdgeBottom = 0,
    LCDockEdgeLeft,
    LCDockEdgeRight
};

@interface LCDockGeometry : NSObject

/// Reads box.dock.edge ("bottom", "left" or "right"); defaults to Bottom.
+ (LCDockEdge)edgeFromDefaults;

/// Returns the Dock surface frame in screenBounds' coordinate space.
/// fraction is clamped to 0...1 (0 is the start of the edge, 1 the far end).
+ (CGRect)frameForEdge:(LCDockEdge)edge
                screen:(nullable UIScreen *)screen
          screenBounds:(CGRect)screenBounds
            safeInsets:(UIEdgeInsets)safeInsets
              expanded:(BOOL)expanded
             taskCount:(NSUInteger)taskCount
              fraction:(CGFloat)fraction;

/// Loads an icon from task[@"folder"]. `size` is the intended display edge
/// in points; the returned image keeps the bundle's native scale.
/// Returns nil on a missing bundle/icon or any loading failure.
+ (nullable UIImage *)iconForTask:(NSDictionary<NSString *, id> *)task size:(CGFloat)size;

@end

NS_ASSUME_NONNULL_END
