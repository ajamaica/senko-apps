#import "NativeExceptionBoundary.h"

BOOL SenkoCatchObjCException(void (NS_NOESCAPE ^operation)(void), NSString **reason) {
    @try {
        operation();
        return YES;
    } @catch (NSException *failure) {
        if (reason != NULL) {
            *reason = [NSString stringWithFormat:@"%@: %@", failure.name, failure.reason ?: @"(no reason)"];
        }
        return NO;
    }
}
