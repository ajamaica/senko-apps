#import <TargetConditionals.h>
#if DEBUG && TARGET_OS_IOS
#import <UIKit/UIKit.h>
NS_ASSUME_NONNULL_BEGIN
/// In-process UI automation. Private UIKit calls are excluded from Release.
@interface AutoTouch : NSObject
+ (void)simulateTapAtPoint:(CGPoint)point inWindow:(nullable UIWindow *)window;
+ (void)simulateTapAtPoint:(CGPoint)point inView:(UIView *)view;
+ (BOOL)inputText:(NSString *)text;
+ (void)simulateScrollAtPoint:(CGPoint)startPoint deltaX:(CGFloat)deltaX deltaY:(CGFloat)deltaY inWindow:(nullable UIWindow *)window;
@end
NS_ASSUME_NONNULL_END
#endif
