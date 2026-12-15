#import "RuntimeHostServices.h"
#include <resolv.h>
#include <arpa/inet.h>
#include <netdb.h>

NSString *SenkoRuntimeDNS(void) {
    NSMutableString *result = [NSMutableString new];
    struct __res_state resolver = {0};
    if (res_ninit(&resolver) == 0) {
        NSMutableArray<NSString *> *domains = [NSMutableArray new];
        for (int i = 0; i < MAXDNSRCH && resolver.dnsrch[i]; i++) {
            NSString *domain = [NSString stringWithUTF8String:resolver.dnsrch[i]];
            if (domain.length) [domains addObject:domain];
        }
        if (domains.count) [result appendFormat:@"search %@\n", [domains componentsJoinedByString:@" "]];
        union res_sockaddr_union servers[NI_MAXSERV];
        int count = res_getservers(&resolver, servers, NI_MAXSERV);
        for (int i = 0; i < count; i++) {
            char text[INET6_ADDRSTRLEN];
            const char *address = NULL;
            if (servers[i].sin.sin_family == AF_INET)
                address = inet_ntop(AF_INET, &servers[i].sin.sin_addr, text, sizeof(text));
            else if (servers[i].sin.sin_family == AF_INET6)
                address = inet_ntop(AF_INET6, &servers[i].sin6.sin6_addr, text, sizeof(text));
            if (address) [result appendFormat:@"nameserver %s\n", address];
        }
        res_nclose(&resolver);
    }
    if ([result rangeOfString:@"nameserver"].location == NSNotFound)
        [result appendString:@"nameserver 8.8.8.8\nnameserver 8.8.4.4\n"];
    return result;
}

// Public Mach counters: terminated threads plus live threads. A failed sensor
// returns zero; the Swift governor then uses a conservative duty factor.
#import <mach/mach.h>
double SenkoRuntimeCPUSeconds(void) {
    mach_task_basic_info_data_t basic;
    task_thread_times_info_data_t live;
    mach_msg_type_number_t bcount = MACH_TASK_BASIC_INFO_COUNT;
    mach_msg_type_number_t lcount = TASK_THREAD_TIMES_INFO_COUNT;
    if (task_info(mach_task_self(), MACH_TASK_BASIC_INFO, (task_info_t)&basic, &bcount) != KERN_SUCCESS ||
        task_info(mach_task_self(), TASK_THREAD_TIMES_INFO, (task_info_t)&live, &lcount) != KERN_SUCCESS)
        return 0;
    return (double)basic.user_time.seconds + basic.system_time.seconds + live.user_time.seconds + live.system_time.seconds
        + ((double)basic.user_time.microseconds + basic.system_time.microseconds + live.user_time.microseconds + live.system_time.microseconds) / 1e6;
}
