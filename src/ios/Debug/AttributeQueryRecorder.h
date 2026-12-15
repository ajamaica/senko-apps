#if DEBUG
#import <Foundation/Foundation.h>
NS_ASSUME_NONNULL_BEGIN

typedef struct AttributeQuerySample {
    double timestamp;
    void *receiver;
    void *attrName;
    NSUInteger index;
    NSUInteger storageLen;
    void *returnedClass;
} AttributeQuerySample;

/// Debug-only metadata recording. Stored pointers are identities, never retained objects.
@interface AttributeQueryRecorder : NSObject
+ (void)install;
+ (uint64_t)totalCalls;
+ (uint64_t)totalShortCircuits;
+ (nullable NSString *)drainSnapshot;
@end
NS_ASSUME_NONNULL_END
#endif
