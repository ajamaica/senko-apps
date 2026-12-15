#if DEBUG
#import "AttributeQueryRecorder.h"
#import <CoreFoundation/CoreFoundation.h>
#import <objc/runtime.h>
#import <pthread.h>
#import <stdatomic.h>

// Every shared field is atomic, so a diagnostic reader cannot create a C data race.
typedef struct {
    _Atomic uint64_t revision;
    _Atomic double timestamp;
    _Atomic uintptr_t receiver, key, result;
    _Atomic NSUInteger index, length, keyLength;
    _Atomic unsigned short keyText[64];
    _Atomic unsigned char classText[64];
} QuerySlot;
static QuerySlot slots[10];
static _Atomic uint64_t calls;
static _Atomic bool installed;
static Class targets[3];
static IMP originals[3];
static NSUInteger targetCount;
static _Thread_local BOOL insideRecorder;

static IMP implementationFor(id receiver) {
    for (Class type = object_getClass(receiver); type; type = class_getSuperclass(type)) {
        for (NSUInteger i = 0; i < targetCount; ++i) {
            if (targets[i] == type) return originals[i];
        }
    }
    return NULL;
}

static id observeQuery(id receiver, SEL selector, NSAttributedStringKey key,
                       NSUInteger index, NSRangePointer range) {
    IMP implementation = implementationFor(receiver);
    if (!implementation) return nil;
    id (*invoke)(id, SEL, NSAttributedStringKey, NSUInteger, NSRangePointer) = (void *)implementation;
    if (!pthread_main_np() || insideRecorder) return invoke(receiver, selector, key, index, range);
    insideRecorder = YES;
    uint64_t sequence = atomic_fetch_add(&calls, 1) + 1;
    QuerySlot *slot = &slots[(sequence - 1) % 10];
    atomic_store(&slot->revision, sequence * 2 - 1);
    atomic_store(&slot->timestamp, CFAbsoluteTimeGetCurrent());
    atomic_store(&slot->receiver, (uintptr_t)(__bridge void *)receiver);
    atomic_store(&slot->key, (uintptr_t)(__bridge void *)key);
    NSUInteger keyLength = MIN((NSUInteger)64, key.length);
    unichar keyCharacters[64];
    [key getCharacters:keyCharacters range:NSMakeRange(0, keyLength)];
    atomic_store(&slot->keyLength, keyLength);
    for (NSUInteger i = 0; i < 64; ++i) {
        atomic_store(&slot->keyText[i], i < keyLength ? keyCharacters[i] : 0);
        atomic_store(&slot->classText[i], 0);
    }
    atomic_store(&slot->index, index);
    atomic_store(&slot->length, [receiver length]);
    atomic_store(&slot->result, 0);
    atomic_store(&slot->revision, sequence * 2);
    @try {
        id value = invoke(receiver, selector, key, index, range);
        atomic_store(&slot->revision, sequence * 2 - 1);
        atomic_store(&slot->result, (uintptr_t)(__bridge void *)object_getClass(value));
        const char *name = value ? class_getName(object_getClass(value)) : "nil";
        NSUInteger i = 0;
        while (i < 63 && name[i]) { atomic_store(&slot->classText[i], (unsigned char)name[i]); ++i; }
        atomic_store(&slot->classText[i], 0);
        atomic_store(&slot->revision, sequence * 2);
        return value;
    } @finally {
        insideRecorder = NO;
    }
}

@implementation AttributeQueryRecorder
+ (void)install {
    NSAssert(pthread_main_np(), @"AttributeQueryRecorder installation requires the main thread");
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        SEL selector = @selector(attribute:atIndex:effectiveRange:);
        NSMutableAttributedString *sample = [[NSMutableAttributedString alloc] initWithString:@"query"];
        Class candidates[] = {object_getClass(sample), NSMutableAttributedString.class, NSAttributedString.class};
        // Resolve every original before replacing any method; inherited IMPs must
        // never point back at our recorder after installing a parent-class hook.
        for (NSUInteger i = 0; i < 3; ++i) {
            Class candidate = candidates[i];
            BOOL duplicate = NO;
            for (NSUInteger j = 0; j < targetCount; ++j) duplicate |= targets[j] == candidate;
            Method method = class_getInstanceMethod(candidate, selector);
            if (!duplicate && method) {
                targets[targetCount] = candidate;
                originals[targetCount++] = method_getImplementation(method);
            }
        }
        for (NSUInteger i = 0; i < targetCount; ++i) {
            Method method = class_getInstanceMethod(targets[i], selector);
            const char *encoding = method_getTypeEncoding(method);
            if (!class_addMethod(targets[i], selector, (IMP)observeQuery, encoding)) {
                method_setImplementation(class_getInstanceMethod(targets[i], selector), (IMP)observeQuery);
            }
        }
        atomic_store(&installed, true);
    });
}
+ (uint64_t)totalCalls { return atomic_load(&calls); }
+ (uint64_t)totalShortCircuits { return 0; }
+ (NSString *)drainSnapshot {
    uint64_t end = atomic_load(&calls);
    if (!atomic_load(&installed) || !end) return nil;
    NSMutableArray<NSString *> *lines = [NSMutableArray array];
    uint64_t begin = end > 10 ? end - 9 : 1;
    for (uint64_t sequence = begin; sequence <= end; ++sequence) {
        QuerySlot *slot = &slots[(sequence - 1) % 10];
        uint64_t revision = atomic_load(&slot->revision);
        if (revision != sequence * 2) continue;
        double timestamp = atomic_load(&slot->timestamp);
        uintptr_t receiver = atomic_load(&slot->receiver), key = atomic_load(&slot->key);
        uintptr_t result = atomic_load(&slot->result);
        NSUInteger index = atomic_load(&slot->index), length = atomic_load(&slot->length);
        NSUInteger keyLength = MIN((NSUInteger)64, atomic_load(&slot->keyLength));
        unichar keyCharacters[64]; char classCharacters[65] = {0};
        for (NSUInteger i = 0; i < 64; ++i) {
            keyCharacters[i] = atomic_load(&slot->keyText[i]);
            classCharacters[i] = atomic_load(&slot->classText[i]);
        }
        if (atomic_load(&slot->revision) != revision) continue;
        NSString *keyName = [[[NSString stringWithCharacters:keyCharacters length:keyLength] stringByReplacingOccurrencesOfString:@"\n" withString:@"\\n"] stringByReplacingOccurrencesOfString:@"\r" withString:@"\\r"];
        NSString *className = [NSString stringWithUTF8String:classCharacters] ?: @"?";
        // Do not dereference the receiver, key, or result: their lifetimes may
        // have ended before this background diagnostic read.
        [lines addObject:[NSString stringWithFormat:
            @"[AttributeQuery] t=%.6f receiver=0x%lx key=0x%lx index=%lu length=%lu returnedClass=0x%lx attr=%@ retCls=%@",
            timestamp, (unsigned long)receiver, (unsigned long)key,
            (unsigned long)index, (unsigned long)length, (unsigned long)result, keyName, className]];
    }
    return lines.count ? [lines componentsJoinedByString:@"\n"] : nil;
}
@end
#endif
