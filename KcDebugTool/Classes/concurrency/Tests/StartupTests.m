#import "../KcConcurrencyMonitor.h"
#import <dlfcn.h>
typedef void (__attribute__((swiftcall)) *KCStartupOriginal)(void *);
typedef void (__attribute__((swiftcall)) *KCStartupHook)(void *, KCStartupOriginal);
static void __attribute__((swiftcall)) occupied(void *job, KCStartupOriginal original) { original(job); }
int main(void) {
    @autoreleasepool {
#if DEBUG
        dlopen("/usr/lib/swift/libswift_Concurrency.dylib", RTLD_LAZY | RTLD_LOCAL);
        KCStartupHook *slot = dlsym(RTLD_DEFAULT, "swift_task_enqueueGlobal_hook");
        NSCAssert(slot, @"runtime absent");
        *slot = occupied;
        NSCAssert(![KcConcurrencyMonitor start], @"overwrote another hook owner");
        NSCAssert(*slot == occupied, @"existing hook changed");
        NSCAssert([[KcConcurrencyMonitor report][@"status"] isEqual:@"hookAlreadyOwned"], @"wrong status");
        puts("PASS occupied runtime hook refused without mutation");
#else
        NSCAssert(![KcConcurrencyMonitor start], @"Release must stay disabled");
        NSCAssert([[KcConcurrencyMonitor report][@"status"] isEqual:@"disabledInRelease"], @"wrong release status");
        puts("PASS Release disabled");
#endif
    }
    return 0;
}
