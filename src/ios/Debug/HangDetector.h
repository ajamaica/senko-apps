#if DEBUG
#import <Foundation/Foundation.h>
NS_ASSUME_NONNULL_BEGIN
@interface HangFrame : NSObject
@property (nonatomic) uintptr_t address;
@property (nonatomic, copy, nullable) NSString *imageName;
@property (nonatomic) uintptr_t imageOffset;
@property (nonatomic, copy, nullable) NSString *symbol;
@end
@interface HangEvent : NSObject
@property (nonatomic) NSTimeInterval timestamp;
@property (nonatomic) double durationMs;
@property (nonatomic) NSUInteger runLoopActivity;
@property (nonatomic, copy) NSArray<HangFrame *> *frames;
@property (nonatomic) uint32_t repeatCount;
@property (nonatomic) NSTimeInterval lastSeenAt;
@end
@interface HangDetector : NSObject
@property (class, nonatomic, readonly) BOOL isRunning;
@property (class, nonatomic, readonly) double thresholdMs;
@property (class, nonatomic, readonly) NSUInteger eventCount;
+ (BOOL)startWithThresholdMs:(double)thresholdMs;
+ (void)stop;
+ (NSArray<HangEvent *> *)dumpLast:(NSUInteger)last clear:(BOOL)clear;
+ (void)clearEvents;
/// Independent consumers own their threshold and read cursor. Legacy RPC stop
/// and clear operations never consume another subscriber's events.
+ (NSString *)subscribeWithThresholdMs:(double)thresholdMs;
+ (void)unsubscribe:(NSString *)subscription;
+ (NSArray<HangEvent *> *)eventsForSubscriber:(NSString *)subscription;
@end
NS_ASSUME_NONNULL_END
#endif
