#import "PreferenceSwitch.h"

@implementation SafeKVCSetTrue
+ (BOOL)apply:(NSObject *)object key:(NSString *)key {
    @try {
        [object setValue:@YES forKey:key];
        return YES;
    } @catch (NSException *failure) {
        NSLog(@"[Web preferences] Could not enable %@: %@", key, failure.reason ?: failure.name);
        return NO;
    }
}
@end
