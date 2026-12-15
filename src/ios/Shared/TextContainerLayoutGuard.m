#import "TextContainerLayoutGuard.h"
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#include <math.h>
#include <stdatomic.h>

@interface SenkoContainerMeasurement : NSObject
@property(nonatomic) CGSize dimensions;
@property(nonatomic) uint64_t turn;
@end
@implementation SenkoContainerMeasurement
@end

static char measurementKey;
static uint64_t runLoopTurn;
static atomic_uint_fast64_t preventedCalls;
static uint64_t rejectedDimensions;
static uint64_t repeatedMeasurements;
static void (*forwardSize)(id, SEL, CGSize);

@implementation NSTextContainerSetSizeGuard
+ (uint64_t)shortCircuitCount {
    return atomic_load_explicit(&preventedCalls, memory_order_relaxed);
}
+ (void)install {
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{ [self install]; });
        return;
    }
    static BOOL ready = NO;
    if (ready) return;
    Method method = class_getInstanceMethod(NSTextContainer.class, @selector(setSize:));
    if (!method) return;
    forwardSize = (void (*)(id, SEL, CGSize))method_getImplementation(method);
    IMP guarded = imp_implementationWithBlock(^(NSTextContainer *container, CGSize requested) {
        if (![NSThread isMainThread]) {
            forwardSize(container, @selector(setSize:), requested);
            return;
        }
        if (!isfinite(requested.width) || !isfinite(requested.height) || requested.width < 0 || requested.height < 0) {
            atomic_fetch_add_explicit(&preventedCalls, 1, memory_order_relaxed);
            if ((rejectedDimensions++ % 32) == 0) NSLog(@"[Text layout] Ignored invalid container dimensions");
            return;
        }
        CGSize bounded = CGSizeMake(MIN(requested.width, 1e7), MIN(requested.height, 1e7));
        SenkoContainerMeasurement *previous = objc_getAssociatedObject(container, &measurementKey);
        if (previous && previous.turn == runLoopTurn && CGSizeEqualToSize(previous.dimensions, bounded)) {
            atomic_fetch_add_explicit(&preventedCalls, 1, memory_order_relaxed);
            if ((repeatedMeasurements++ % 16) == 0) NSLog(@"[Text layout] Ignored a repeated measurement in the current run-loop turn");
            return;
        }
        if (!previous) {
            previous = [SenkoContainerMeasurement new];
            objc_setAssociatedObject(container, &measurementKey, previous, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        previous.dimensions = bounded;
        previous.turn = runLoopTurn;
        forwardSize(container, @selector(setSize:), bounded);
    });
    method_setImplementation(method, guarded);
    CFRunLoopObserverRef observer = CFRunLoopObserverCreateWithHandler(kCFAllocatorDefault,
        kCFRunLoopBeforeWaiting | kCFRunLoopAfterWaiting, true, 0, ^(CFRunLoopObserverRef observer, CFRunLoopActivity activity) {
            runLoopTurn++;
        });
    CFRunLoopAddObserver(CFRunLoopGetMain(), observer, kCFRunLoopCommonModes);
    CFRelease(observer);
    ready = YES;
}
@end
