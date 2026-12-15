#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Swift access to the unchanged CppJieba dependency and bundled dictionaries.
@interface SenkoWordDictionary : NSObject
+ (BOOL)isAvailable NS_SWIFT_NAME(isAvailable());
+ (NSArray<NSString *> *)wordsInText:(NSString *)text search:(BOOL)search NS_SWIFT_NAME(words(in:search:));
+ (NSArray<NSDictionary<NSString *, NSString *> *> *)tagsInText:(NSString *)text NS_SWIFT_NAME(tags(in:));
@end

NS_ASSUME_NONNULL_END
