#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN
@interface SafeKVCSetTrue : NSObject
+ (BOOL)apply:(NSObject *)object key:(NSString *)key;
@end
NS_ASSUME_NONNULL_END
