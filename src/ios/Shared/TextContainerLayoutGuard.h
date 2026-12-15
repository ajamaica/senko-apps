#import <Foundation/Foundation.h>
#include <stdint.h>

NS_ASSUME_NONNULL_BEGIN
@interface NSTextContainerSetSizeGuard : NSObject
+ (void)install;
+ (uint64_t)shortCircuitCount;
@end
NS_ASSUME_NONNULL_END
