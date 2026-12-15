#if DEBUG
#import "HangDetector.h"
#import <CoreFoundation/CoreFoundation.h>
#import <mach/mach.h>
#import <mach/mach_time.h>
#import <pthread.h>
#import <dlfcn.h>
#import <stdatomic.h>
#import <fcntl.h>
#import <unistd.h>
#import <errno.h>
#import <math.h>
#if __has_include(<ptrauth.h>)
#import <ptrauth.h>
#endif

@implementation HangFrame
@end
@interface HangEvent ()
@property uint64_t sequence;
@end
@implementation HangEvent
@end

static _Atomic uint64_t heartbeat;
static _Atomic NSUInteger activity;
static _Atomic NSUInteger trail[30];
static _Atomic unsigned trailPosition;
static mach_timebase_info_data_t clockScale;
static thread_t mainPort;

static double milliseconds(uint64_t ticks) {
    return (double)ticks * clockScale.numer / clockScale.denom / 1000000.0;
}
static double limited(double threshold) { return isfinite(threshold) ? fmin(5000, fmax(16, threshold)) : 1500; }
static void beat(CFRunLoopObserverRef observer, CFRunLoopActivity state, void *context) {
    atomic_store(&activity, state);
    atomic_store(&heartbeat, mach_continuous_time());
    unsigned position = atomic_fetch_add(&trailPosition, 1);
    atomic_store(&trail[position % 30], state);
}

// This entire function must remain allocation-free: a suspended thread may own
// any runtime lock. vm_read_overwrite also avoids dereferencing bad frames.
static NSUInteger capture(thread_t thread, uintptr_t *addresses, NSUInteger capacity) {
    if (thread_suspend(thread) != KERN_SUCCESS) return 0;
    NSUInteger count = 0;
    uintptr_t frame = 0;
#if defined(__arm64__)
    arm_thread_state64_t state;
    mach_msg_type_number_t size = ARM_THREAD_STATE64_COUNT;
    if (thread_get_state(thread, ARM_THREAD_STATE64, (thread_state_t)&state, &size) == KERN_SUCCESS) {
        if (count < capacity) addresses[count++] = (uintptr_t)arm_thread_state64_get_pc(state);
        if (count < capacity) addresses[count++] = (uintptr_t)arm_thread_state64_get_lr(state);
        frame = (uintptr_t)arm_thread_state64_get_fp(state);
    }
#elif defined(__x86_64__)
    x86_thread_state64_t state;
    mach_msg_type_number_t size = x86_THREAD_STATE64_COUNT;
    if (thread_get_state(thread, x86_THREAD_STATE64, (thread_state_t)&state, &size) == KERN_SUCCESS) {
        if (count < capacity) addresses[count++] = state.__rip;
        frame = state.__rbp;
    }
#endif
    while (frame && count < capacity && (frame & 15) == 0) {
        uintptr_t pair[2];
        vm_size_t bytes = 0;
        if (vm_read_overwrite(mach_task_self(), frame, sizeof(pair), (vm_address_t)pair, &bytes) != KERN_SUCCESS || bytes != sizeof(pair)) break;
        if (pair[1]) {
#if __has_feature(ptrauth_calls)
            addresses[count++] = (uintptr_t)ptrauth_strip((void *)pair[1], ptrauth_key_return_address);
#else
            addresses[count++] = pair[1];
#endif
        }
        if (pair[0] <= frame || pair[0] - frame > 16 * 1024 * 1024) break;
        frame = pair[0];
    }
    thread_resume(thread);
    return count;
}
static NSArray<HangFrame *> *describe(uintptr_t *addresses, NSUInteger count) {
    NSMutableArray *result = [NSMutableArray arrayWithCapacity:count];
    for (NSUInteger i = 0; i < count; ++i) {
        HangFrame *frame = [HangFrame new]; frame.address = addresses[i];
        Dl_info image = {0};
        if (dladdr((void *)addresses[i], &image)) {
            if (image.dli_fname) frame.imageName = [[NSString stringWithUTF8String:image.dli_fname] lastPathComponent];
            frame.imageOffset = addresses[i] - (uintptr_t)image.dli_fbase;
            if (image.dli_sname) frame.symbol = [NSString stringWithUTF8String:image.dli_sname];
        }
        [result addObject:frame];
    }
    return result;
}
static HangEvent *copyEvent(HangEvent *source) {
    HangEvent *copy = [HangEvent new];
    copy.timestamp = source.timestamp; copy.lastSeenAt = source.lastSeenAt;
    copy.durationMs = source.durationMs; copy.runLoopActivity = source.runLoopActivity;
    copy.repeatCount = source.repeatCount; copy.sequence = source.sequence;
    NSMutableArray *frames = [NSMutableArray array];
    for (HangFrame *frame in source.frames) {
        HangFrame *value = [HangFrame new]; value.address = frame.address;
        value.imageName = frame.imageName; value.imageOffset = frame.imageOffset; value.symbol = frame.symbol;
        [frames addObject:value];
    }
    copy.frames = frames; return copy;
}

@interface HangMonitor : NSObject
@property (nonatomic, strong) NSLock *lock;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSNumber *> *thresholds;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSNumber *> *cursors;
@property (nonatomic, strong) NSMutableArray<HangEvent *> *events;
@property uint64_t serial, epoch, legacyCursor;
@property double legacyThreshold;
@property CFRunLoopObserverRef observer;
@property (nonatomic, strong) dispatch_source_t pressure;
@property (nonatomic, strong) NSString *snapshotPath;
- (void)reconcile;
- (void)monitor:(uint64_t)epoch;
@end
@implementation HangMonitor
- (instancetype)init {
    if ((self = [super init])) {
        _lock = [NSLock new]; _thresholds = [NSMutableDictionary dictionary];
        _cursors = [NSMutableDictionary dictionary]; _events = [NSMutableArray array]; _legacyThreshold = 1500;
        mach_timebase_info(&clockScale);
        NSURL *directory = [[[NSFileManager defaultManager] URLsForDirectory:NSApplicationSupportDirectory inDomains:NSUserDomainMask] firstObject];
        [[NSFileManager defaultManager] createDirectoryAtURL:directory withIntermediateDirectories:YES attributes:nil error:nil];
        _snapshotPath = [[directory URLByAppendingPathComponent:@"last_hang_snapshot.txt"] path];
    }
    return self;
}
// Called with the configuration lock. Main-thread setup is asynchronous, so a
// subscriber never blocks waiting for the thread it is supposed to observe.
- (void)reconcile {
    if (self.thresholds.count && !self.observer) {
        uint64_t epoch = ++self.epoch;
        atomic_store(&heartbeat, mach_continuous_time()); atomic_store(&activity, kCFRunLoopBeforeWaiting);
        self.observer = CFRunLoopObserverCreate(NULL, kCFRunLoopAllActivities, true, 0, beat, NULL);
        CFRunLoopAddObserver(CFRunLoopGetMain(), self.observer, kCFRunLoopCommonModes);
        self.pressure = dispatch_source_create(DISPATCH_SOURCE_TYPE_MEMORYPRESSURE, 0,
            DISPATCH_MEMORYPRESSURE_NORMAL | DISPATCH_MEMORYPRESSURE_WARN | DISPATCH_MEMORYPRESSURE_CRITICAL,
            dispatch_get_global_queue(QOS_CLASS_UTILITY, 0));
        dispatch_source_t source = self.pressure;
        __weak dispatch_source_t weakSource = source;
        dispatch_source_set_event_handler(source, ^{ dispatch_source_t active = weakSource; if (active) NSLog(@"[MemMonitor] pressure=%lu", dispatch_source_get_data(active)); });
        dispatch_resume(source);
        void (^launch)(void) = ^{
            static dispatch_once_t once;
            dispatch_once(&once, ^{ mainPort = mach_thread_self(); });
            [NSThread detachNewThreadWithBlock:^{ [self monitor:epoch]; }];
        };
        if (pthread_main_np()) launch(); else dispatch_async(dispatch_get_main_queue(), launch);
    } else if (!self.thresholds.count && self.observer) {
        ++self.epoch;
        CFRunLoopRemoveObserver(CFRunLoopGetMain(), self.observer, kCFRunLoopCommonModes);
        CFRelease(self.observer); self.observer = NULL;
        dispatch_source_cancel(self.pressure); self.pressure = nil;
    }
}
- (void)monitor:(uint64_t)epoch {
    uint64_t previousHash = 0; BOOL allThreadsPrinted = NO;
    double lastMemory = -1, lastMemoryCheck = 0;
    while (true) {
        [NSThread sleepForTimeInterval:0.1];
        @autoreleasepool {
            [self.lock lock];
            BOOL alive = self.epoch == epoch && self.thresholds.count;
            double threshold = 5000;
            for (NSNumber *value in self.thresholds.allValues) threshold = fmin(threshold, value.doubleValue);
            [self.lock unlock];
            if (!alive) break;
            double now = CFAbsoluteTimeGetCurrent();
            if (now - lastMemoryCheck >= 1) {
                lastMemoryCheck = now;
                task_vm_info_data_t memory; mach_msg_type_number_t size = TASK_VM_INFO_COUNT;
                if (task_info(mach_task_self(), TASK_VM_INFO, (task_info_t)&memory, &size) == KERN_SUCCESS) {
                    double footprint = memory.phys_footprint / (1024.0 * 1024);
                    if (lastMemory < 0 || fabs(footprint - lastMemory) >= 10) {
                        vm_statistics64_data_t pages; mach_msg_type_number_t pageCount = HOST_VM_INFO64_COUNT;
                        mach_port_t host = mach_host_self(); vm_size_t pageSize = 0;
                        double available = -1;
                        if (host_page_size(host, &pageSize) == KERN_SUCCESS && host_statistics64(host, HOST_VM_INFO64, (host_info64_t)&pages, &pageCount) == KERN_SUCCESS)
                            available = ((double)pages.free_count + pages.inactive_count) * pageSize / (1024 * 1024);
                        mach_port_deallocate(mach_task_self(), host);
                        NSLog(@"[MemMonitor] footprint=%.1fMB systemFree=%.1fMB", footprint, available); lastMemory = footprint;
                    }
                }
            }
            NSUInteger state = atomic_load(&activity);
            if (state == kCFRunLoopBeforeWaiting || state == kCFRunLoopExit) { previousHash = 0; allThreadsPrinted = NO; continue; }
            uint64_t beatAt = atomic_load(&heartbeat), sampledAt = mach_continuous_time();
            double duration = sampledAt >= beatAt ? milliseconds(sampledAt - beatAt) : 0;
            if (duration < threshold) continue;
            uintptr_t addresses[64]; NSUInteger count = capture(mainPort, addresses, 64);
            if (!count) continue;
            NSArray<HangFrame *> *frames = describe(addresses, count);
            if ([frames.firstObject.imageName containsString:@"libsystem_kernel"]) {
                atomic_store(&heartbeat, mach_continuous_time()); previousHash = 0; continue;
            }
            uint64_t hash = 14695981039346656037ULL;
            for (NSUInteger i = 0; i < count; ++i) { hash ^= addresses[i]; hash *= 1099511628211ULL; }
            [self.lock lock];
            if (self.epoch != epoch) { [self.lock unlock]; break; }
            HangEvent *event = self.events.lastObject;
            BOOL repeated = hash == previousHash && event;
            if (!repeated) {
                event = [HangEvent new]; event.timestamp = [NSDate date].timeIntervalSince1970;
                event.frames = frames; event.repeatCount = 0; event.runLoopActivity = state;
                [self.events addObject:event]; if (self.events.count > 64) [self.events removeObjectAtIndex:0];
                allThreadsPrinted = NO;
            }
            event.repeatCount += 1; event.durationMs = duration; event.lastSeenAt = [NSDate date].timeIntervalSince1970;
            event.sequence = ++self.serial;
            HangEvent *snapshot = copyEvent(event);
            [self.lock unlock]; previousHash = hash;
            NSMutableString *report = [NSMutableString stringWithFormat:@"[HangDetector] %@ %.1fms repeat=%u activity=%lu\n",
                repeated ? @"still pinned" : @"main thread busy", duration, snapshot.repeatCount, (unsigned long)state];
            for (HangFrame *frame in [frames subarrayWithRange:NSMakeRange(0, MIN(30, frames.count))])
                [report appendFormat:@"0x%lx %@ +0x%lx %@\n", (unsigned long)frame.address, frame.imageName ?: @"?", (unsigned long)frame.imageOffset, frame.symbol ?: @"?"];
            NSData *bytes = [report dataUsingEncoding:NSUTF8StringEncoding];
            int fd = open(self.snapshotPath.fileSystemRepresentation, O_WRONLY | O_CREAT | O_TRUNC, 0600);
            if (fd >= 0) {
                const char *cursor = bytes.bytes; size_t remaining = bytes.length;
                while (remaining) { ssize_t written = write(fd, cursor, remaining); if (written < 0 && errno == EINTR) continue; if (written <= 0) break; cursor += written; remaining -= written; }
                fsync(fd); close(fd);
            }
            NSMutableString *summary = [NSMutableString stringWithFormat:@"[HangDetector] %.1fms repeat=%u", duration, snapshot.repeatCount];
            for (HangFrame *frame in [frames subarrayWithRange:NSMakeRange(0, MIN(8, frames.count))]) [summary appendFormat:@"\n%@ %@", frame.imageName, frame.symbol];
            if (!repeated) {
                [summary appendString:@"\nactivity trail:"];
                unsigned end = atomic_load(&trailPosition), begin = end > 30 ? end - 30 : 0;
                for (unsigned i = begin; i < end; ++i) [summary appendFormat:@" %lu", (unsigned long)atomic_load(&trail[i % 30])];
            }
            NSLog(@"%@", summary);
            if (duration >= 3000 && !allThreadsPrinted) {
                allThreadsPrinted = YES;
                thread_act_array_t threads; mach_msg_type_number_t total = 0;
                thread_t current = mach_thread_self();
                if (task_threads(mach_task_self(), &threads, &total) == KERN_SUCCESS) {
                    for (mach_msg_type_number_t i = 0; i < total; ++i) {
                        if (threads[i] != current) {
                            uintptr_t stack[32]; NSUInteger captured = capture(threads[i], stack, 32);
                            NSArray *details = describe(stack, MIN(8, captured));
                            for (HangFrame *frame in details) NSLog(@"[HangDetector] thread=%u %@ %@", i, frame.imageName, frame.symbol);
                        }
                        mach_port_deallocate(mach_task_self(), threads[i]);
                    }
                    vm_deallocate(mach_task_self(), (vm_address_t)threads, total * sizeof(thread_t));
                }
                mach_port_deallocate(mach_task_self(), current);
            }
        }
    }
}
@end

static HangMonitor *monitor(void) {
    static HangMonitor *value; static dispatch_once_t once;
    dispatch_once(&once, ^{ value = [HangMonitor new]; }); return value;
}
@implementation HangDetector
+ (BOOL)isRunning { HangMonitor *m = monitor(); [m.lock lock]; BOOL result = m.thresholds.count > 0; [m.lock unlock]; return result; }
+ (double)thresholdMs { HangMonitor *m = monitor(); [m.lock lock]; double result = m.legacyThreshold; [m.lock unlock]; return result; }
+ (NSUInteger)eventCount {
    HangMonitor *m = monitor(); [m.lock lock]; NSUInteger count = 0;
    for (HangEvent *event in m.events) if (event.sequence > m.legacyCursor) ++count;
    [m.lock unlock]; return count;
}
+ (BOOL)startWithThresholdMs:(double)value {
    HangMonitor *m = monitor(); [m.lock lock];
    BOOL started = !m.thresholds[@"rpc"];
    if (started) { m.legacyThreshold = limited(value); m.thresholds[@"rpc"] = @(m.legacyThreshold); [m reconcile]; }
    [m.lock unlock]; return started;
}
+ (void)stop { [self unsubscribe:@"rpc"]; }
+ (NSArray<HangEvent *> *)dumpLast:(NSUInteger)last clear:(BOOL)clear {
    HangMonitor *m = monitor(); [m.lock lock]; NSMutableArray *result = [NSMutableArray array];
    for (HangEvent *event in m.events) if (event.sequence > m.legacyCursor) [result addObject:copyEvent(event)];
    if (last && result.count > last) [result removeObjectsInRange:NSMakeRange(0, result.count - last)];
    if (clear) m.legacyCursor = m.serial;
    [m.lock unlock]; return result;
}
+ (void)clearEvents { (void)[self dumpLast:0 clear:YES]; }
+ (NSString *)subscribeWithThresholdMs:(double)value {
    NSString *token = NSUUID.UUID.UUIDString; HangMonitor *m = monitor(); [m.lock lock];
    m.thresholds[token] = @(limited(value)); m.cursors[token] = @(m.serial); [m reconcile];
    [m.lock unlock]; return token;
}
+ (void)unsubscribe:(NSString *)token {
    HangMonitor *m = monitor(); [m.lock lock]; [m.thresholds removeObjectForKey:token];
    [m.cursors removeObjectForKey:token]; [m reconcile]; [m.lock unlock];
}
+ (NSArray<HangEvent *> *)eventsForSubscriber:(NSString *)token {
    HangMonitor *m = monitor(); [m.lock lock]; NSMutableArray *result = [NSMutableArray array];
    NSNumber *threshold = m.thresholds[token], *cursor = m.cursors[token];
    if (threshold && cursor) {
        for (HangEvent *event in m.events) if (event.sequence > cursor.unsignedLongLongValue && event.durationMs >= threshold.doubleValue) [result addObject:copyEvent(event)];
        m.cursors[token] = @(m.serial);
    }
    [m.lock unlock]; return result;
}
@end
#endif
