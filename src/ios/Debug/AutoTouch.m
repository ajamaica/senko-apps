#import <TargetConditionals.h>
#if DEBUG && TARGET_OS_IOS
#import "AutoTouch.h"
#import <objc/message.h>
#import <math.h>

static UIWindow *automationWindow(void) {
    UIWindow *fallback = nil;
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class] || (scene.activationState != UISceneActivationStateForegroundActive && scene.activationState != UISceneActivationStateForegroundInactive)) continue;
        for (UIWindow *window in ((UIWindowScene *)scene).windows) {
            if (window.isKeyWindow) return window;
            if (!window.hidden && !fallback) fallback = window;
        }
    }
    return fallback;
}
static SEL availableSelector(id receiver, NSString *name) {
    SEL selector = NSSelectorFromString(name);
    return [receiver respondsToSelector:selector] ? selector : NULL;
}
static BOOL setObject(id receiver, NSString *name, id value) {
    SEL selector = availableSelector(receiver, name);
    if (!selector) return NO;
    ((void (*)(id, SEL, id))objc_msgSend)(receiver, selector, value); return YES;
}
static BOOL setInteger(id receiver, NSString *name, NSInteger value) {
    SEL selector = availableSelector(receiver, name);
    if (!selector) return NO;
    ((void (*)(id, SEL, NSInteger))objc_msgSend)(receiver, selector, value); return YES;
}
static void setTimestamp(UITouch *touch) {
    SEL selector = availableSelector(touch, @"setTimestamp:") ?: availableSelector(touch, @"_setTimestamp:");
    if (selector) ((void (*)(id, SEL, NSTimeInterval))objc_msgSend)(touch, selector, NSProcessInfo.processInfo.systemUptime);
}
static void setLocation(UITouch *touch, CGPoint point, BOOL reset) {
    SEL selector = availableSelector(touch, @"_setLocationInWindow:resetPrevious:");
    if (selector) ((void (*)(id, SEL, CGPoint, BOOL))objc_msgSend)(touch, selector, point, reset);
}
static UITouch *newTouch(CGPoint point, UIWindow *window, BOOL tap) {
    if (!window || !isfinite(point.x) || !isfinite(point.y)) return nil;
    UIView *view = [window hitTest:point withEvent:nil];
    if (!view) return nil;
    UITouch *touch = [UITouch new];
    if (!setObject(touch, @"setWindow:", window)) setObject(touch, @"_setWindow:", window);
    if (!setObject(touch, @"setView:", view)) setObject(touch, @"_setView:", view);
    if (!setInteger(touch, @"setTapCount:", 1)) setInteger(touch, @"_setTapCount:", 1);
    SEL flag = availableSelector(touch, @"_setIsTap:") ?: availableSelector(touch, @"setIsTap:");
    if (flag) ((void (*)(id, SEL, BOOL))objc_msgSend)(touch, flag, tap);
    SEL first = availableSelector(touch, @"_setIsFirstTouchForView:");
    if (first) ((void (*)(id, SEL, BOOL))objc_msgSend)(touch, first, YES);
    setLocation(touch, point, YES); setTimestamp(touch);
    return touch;
}
static void deliver(UITouch *touch, UITouchPhase phase, CGPoint point) {
    @try {
        if (!setInteger(touch, @"setPhase:", phase)) setInteger(touch, @"_setPhase:", phase);
        setLocation(touch, point, phase == UITouchPhaseBegan); setTimestamp(touch);
        UIApplication *application = UIApplication.sharedApplication;
        SEL selector = availableSelector(application, @"_touchesEvent");
        if (!selector) return;
        UIEvent *event = ((id (*)(id, SEL))objc_msgSend)(application, selector);
        SEL clear = availableSelector(event, @"_clearTouches");
        SEL add = availableSelector(event, @"_addTouch:forDelayedDelivery:");
        if (!add) return;
        if (clear) ((void (*)(id, SEL))objc_msgSend)(event, clear);
        ((void (*)(id, SEL, UITouch *, BOOL))objc_msgSend)(event, add, touch, NO);
        [application sendEvent:event];
    } @catch (NSException *exception) {
        NSLog(@"[AutoTouch] Event delivery failed: %@ %@", exception.name, exception.reason);
    }
}
@implementation AutoTouch
+ (void)simulateTapAtPoint:(CGPoint)point inWindow:(UIWindow *)window {
    if (!NSThread.isMainThread) { dispatch_async(dispatch_get_main_queue(), ^{ [self simulateTapAtPoint:point inWindow:window]; }); return; }
    @try {
        UITouch *touch = newTouch(point, window ?: automationWindow(), YES);
        if (!touch) return;
        deliver(touch, UITouchPhaseBegan, point);
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 50 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{ deliver(touch, UITouchPhaseEnded, point); });
    } @catch (NSException *exception) { NSLog(@"[AutoTouch] Tap creation failed: %@", exception.name); }
}
+ (void)simulateTapAtPoint:(CGPoint)point inView:(UIView *)view {
    if (!NSThread.isMainThread) { dispatch_async(dispatch_get_main_queue(), ^{ [self simulateTapAtPoint:point inView:view]; }); return; }
    if (view.window) [self simulateTapAtPoint:[view convertPoint:point toView:view.window] inWindow:view.window];
}
+ (BOOL)inputText:(NSString *)text {
    if (!NSThread.isMainThread) return NO;
    UIWindow *window = automationWindow();
    if (!window) return NO;
    NSMutableArray<UIView *> *pending = [NSMutableArray arrayWithObject:window];
    UIView *responder = nil;
    NSUInteger visited = 0;
    while (pending.count && visited++ < 5000) {
        UIView *view = pending.lastObject; [pending removeLastObject];
        if (view.isFirstResponder) { responder = view; break; }
        [pending addObjectsFromArray:view.subviews];
    }
    if (!responder) return NO;
    @try {
        if ([responder conformsToProtocol:@protocol(UIKeyInput)]) {
            id<UIKeyInput> input = (id)responder;
            [text enumerateSubstringsInRange:NSMakeRange(0, text.length) options:NSStringEnumerationByComposedCharacterSequences
                                 usingBlock:^(NSString *substring, NSRange range, NSRange enclosingRange, BOOL *stop) { [input insertText:substring]; }];
            return YES;
        }
        if ([responder isKindOfClass:UITextField.class]) {
            UITextField *field = (id)responder; field.text = [(field.text ?: @"") stringByAppendingString:text];
            [field sendActionsForControlEvents:UIControlEventEditingChanged]; return YES;
        }
        if ([responder isKindOfClass:UITextView.class]) {
            UITextView *view = (id)responder; view.text = [(view.text ?: @"") stringByAppendingString:text];
            [NSNotificationCenter.defaultCenter postNotificationName:UITextViewTextDidChangeNotification object:view]; return YES;
        }
    } @catch (NSException *exception) { NSLog(@"[AutoTouch] Text input failed: %@", exception.name); }
    return NO;
}
+ (void)simulateScrollAtPoint:(CGPoint)startPoint deltaX:(CGFloat)deltaX deltaY:(CGFloat)deltaY inWindow:(UIWindow *)window {
    if (!NSThread.isMainThread) { dispatch_async(dispatch_get_main_queue(), ^{ [self simulateScrollAtPoint:startPoint deltaX:deltaX deltaY:deltaY inWindow:window]; }); return; }
    if (!isfinite(deltaX) || !isfinite(deltaY)) return;
    @try {
        UITouch *touch = newTouch(startPoint, window ?: automationWindow(), NO);
        if (!touch) return;
        deliver(touch, UITouchPhaseBegan, startPoint);
        for (NSInteger step = 1; step <= 11; ++step) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, step * 16 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
                CGFloat fraction = MIN(step, 10) / 10.0;
                CGPoint point = CGPointMake(startPoint.x + deltaX * fraction, startPoint.y + deltaY * fraction);
                deliver(touch, step == 11 ? UITouchPhaseEnded : UITouchPhaseMoved, point);
            });
        }
    } @catch (NSException *exception) { NSLog(@"[AutoTouch] Scroll creation failed: %@", exception.name); }
}
@end
#endif
