#import "HookSmoke.h"
#import <dlfcn.h>
#define SWIFT __attribute__((swiftcall))
typedef void (SWIFT *KCSmokeEnqueue)(void *);
typedef void (SWIFT *KCSmokeHook)(void *, KCSmokeEnqueue);
typedef void (SWIFT *KCSmokeDelay)(unsigned long long, void *);
typedef void (SWIFT *KCSmokeDelayHook)(unsigned long long, void *, KCSmokeDelay);
typedef void (SWIFT *KCSmokeDeadline)(long long, long long, long long, long long, int, void *);
typedef void (SWIFT *KCSmokeDeadlineHook)(long long, long long, long long, long long, int, void *, KCSmokeDeadline);
typedef void *(SWIFT *KCSmokeCurrent)(void);
static int calls;
static void *expected;
static void SWIFT original(void *job) { NSCAssert(job == expected, @"job changed"); calls++; }
static void SWIFT after(unsigned long long delay, void *job) {
    NSCAssert(delay == 123456789 && job == expected, @"delay/job changed"); calls++;
}
static void SWIFT at(long long s, long long n, long long ts, long long tn, int clock, void *job) {
    NSCAssert(s == 12 && n == 34 && ts == 56 && tn == 78 && clock == 1 && job == expected, @"deadline arguments changed"); calls++;
}
BOOL KCTestHookForwarding(void) {
    KCSmokeCurrent current = dlsym(RTLD_DEFAULT, "swift_task_getCurrent");
    expected = current(); if (!expected) return NO;
    calls = 0;
    KCSmokeHook *global = dlsym(RTLD_DEFAULT, "swift_task_enqueueGlobal_hook");
    KCSmokeHook *main = dlsym(RTLD_DEFAULT, "swift_task_enqueueMainExecutor_hook");
    KCSmokeDelayHook *delay = dlsym(RTLD_DEFAULT, "swift_task_enqueueGlobalWithDelay_hook");
    KCSmokeDeadlineHook *deadline = dlsym(RTLD_DEFAULT, "swift_task_enqueueGlobalWithDeadline_hook");
    (*global)(expected, original); (*main)(expected, original);
    (*delay)(123456789, expected, after); (*deadline)(12, 34, 56, 78, 1, expected, at);
    return calls == 4;
}
