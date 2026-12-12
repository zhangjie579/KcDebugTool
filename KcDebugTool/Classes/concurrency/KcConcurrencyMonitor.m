#import "KcConcurrencyMonitor.h"
#import <dlfcn.h>
#import <execinfo.h>
#import <pthread.h>
#import <stdatomic.h>
#import <time.h>
#import <fishhook/fishhook.h>

// Swift runtime hook signatures use swiftcc, NOT the C calling convention.
// Source: swift-6.2-RELEASE/include/swift/Runtime/ConcurrencyHooks.def.
#define KC_SWIFT __attribute__((swiftcall))
typedef void (KC_SWIFT *KCEnqueue)(void *);
typedef void (KC_SWIFT *KCHook)(void *, KCEnqueue);
typedef void (KC_SWIFT *KCDelay)(unsigned long long, void *);
typedef void (KC_SWIFT *KCDelayHook)(unsigned long long, void *, KCDelay);
typedef void (KC_SWIFT *KCDeadline)(long long, long long, long long, long long, int, void *);
typedef void (KC_SWIFT *KCDeadlineHook)(long long, long long, long long, long long, int, void *, KCDeadline);
typedef uint64_t (KC_SWIFT *KCJobID)(void *);
typedef uint32_t (KC_SWIFT *KCJobFlags)(void *);
typedef bool (KC_SWIFT *KCCancelled)(void *);
typedef void *(KC_SWIFT *KCCurrent)(void);
typedef void (KC_SWIFT *KCDispatchEnqueue)(void *, void *);

enum { KCCapacity = 4096, KCFrames = 16 };
typedef struct {
    double timestamp;
    uint64_t identity, submitter, thread;
    uintptr_t address;
    uint32_t flags;
    int executor, frameCount;
    bool cancelled;
    void *frames[KCFrames];
    unsigned long long delay;
    long long sec, nsec, toleranceSec, toleranceNsec;
    int clock;
} KCConcurrencyEvent;
static KCConcurrencyEvent kc_events[KCCapacity];
static size_t kc_count, kc_cursor;
static uint64_t kc_overwritten;
static _Atomic(uint64_t) kc_dropped;
static pthread_mutex_t kc_lock = PTHREAD_MUTEX_INITIALIZER;
static _Atomic(bool) kc_enabled;
#if DEBUG
static _Thread_local bool kc_inside;
static _Thread_local bool kc_forwardingMain;
static KCDispatchEnqueue kc_dispatchOriginal;
static KCJobID kc_jobID;
static KCJobFlags kc_flags;
static KCCancelled kc_cancelled;
static KCCurrent kc_current;
static KCHook *kc_globalSlot, *kc_mainSlot;
static KCDelayHook *kc_delaySlot;
static KCDeadlineHook *kc_deadlineSlot;
#endif
static BOOL kc_dispatchRebound;
static uint64_t kc_executorCounts[5];
static BOOL kc_installed;
static NSString *kc_status = @"notStarted";

#if DEBUG
static double KCNow(void) {
    struct timespec value;
    clock_gettime(CLOCK_MONOTONIC, &value);
    return value.tv_sec + value.tv_nsec / 1e9;
}

static void KCRecord(void *job, int executor, unsigned long long delay,
                     long long sec, long long nsec, long long ts, long long tn, int clock) {
    if (!atomic_load_explicit(&kc_enabled, memory_order_relaxed) || kc_inside) return;
    kc_inside = true;
    // Read runtime-owned memory only BEFORE forwarding the self-consuming job.
    // Never store/retain the task or dereference its address during report generation.
    KCConcurrencyEvent event = {0};
    event.timestamp = KCNow(); event.executor = executor; event.address = (uintptr_t)job;
    event.identity = kc_jobID(job); event.flags = kc_flags(job);
    bool isTask = (event.flags & 0xff) == 0;
    event.cancelled = isTask && kc_cancelled(job);
    void *current = kc_current();
    event.submitter = current ? kc_jobID(current) : 0;
    pthread_threadid_np(NULL, &event.thread);
    event.delay = delay; event.sec = sec; event.nsec = nsec;
    event.toleranceSec = ts; event.toleranceNsec = tn; event.clock = clock;
    event.frameCount = backtrace(event.frames, KCFrames);
    // Never wait on a report reader or another scheduling callback.
    if (pthread_mutex_trylock(&kc_lock) == 0) {
        if (!atomic_load_explicit(&kc_enabled, memory_order_relaxed)) {
            pthread_mutex_unlock(&kc_lock); kc_inside = false; return;
        }
        kc_events[kc_cursor] = event;
        kc_executorCounts[executor]++;
        kc_cursor = (kc_cursor + 1) % KCCapacity;
        if (kc_count < KCCapacity) kc_count++; else kc_overwritten++;
        pthread_mutex_unlock(&kc_lock);
    } else { atomic_fetch_add_explicit(&kc_dropped, 1, memory_order_relaxed); }
    kc_inside = false;
}

static void KC_SWIFT KCGlobal(void *job, KCEnqueue original) {
    KCRecord(job, 0, 0, 0, 0, 0, 0, 0); original(job);
}
static void KC_SWIFT KCMain(void *job, KCEnqueue original) {
    KCRecord(job, 1, 0, 0, 0, 0, 0, 0);
    bool previous = kc_forwardingMain; kc_forwardingMain = true;
    original(job); kc_forwardingMain = previous;
}
static void KC_SWIFT KCOnDispatch(void *job, void *queue) {
    if (!kc_forwardingMain) {
        int executor = queue == (__bridge void *)dispatch_get_main_queue() ? 1 : 4;
        KCRecord(job, executor, 0, 0, 0, 0, 0, 0);
    }
    kc_dispatchOriginal(job, queue);
}
static void KC_SWIFT KCAfter(unsigned long long delay, void *job, KCDelay original) {
    KCRecord(job, 2, delay, 0, 0, 0, 0, 0); original(delay, job);
}
static void KC_SWIFT KCAt(long long s, long long n, long long ts, long long tn,
                         int clock, void *job, KCDeadline original) {
    KCRecord(job, 3, 0, s, n, ts, tn, clock); original(s, n, ts, tn, clock, job);
}
#endif

@implementation KcConcurrencyMonitor
+ (void)load {
#if DEBUG && !defined(KC_CONCURRENCY_DISABLE_AUTOSTART)
    [self start];
#endif
}
+ (BOOL)start {
#if !DEBUG
    @synchronized(self) { kc_status = @"disabledInRelease"; }
    return NO;
#else
    @synchronized(self) {
        if (kc_installed) { atomic_store(&kc_enabled, true); kc_status = @"recording"; return YES; }
        // The runtime may be back-deployed with the app. Do not assume an OS version.
        void *runtime = dlopen("/usr/lib/swift/libswift_Concurrency.dylib", RTLD_LAZY | RTLD_LOCAL);
        if (!runtime) runtime = RTLD_DEFAULT;
        kc_globalSlot = dlsym(runtime, "swift_task_enqueueGlobal_hook");
        kc_mainSlot = dlsym(runtime, "swift_task_enqueueMainExecutor_hook");
        kc_delaySlot = dlsym(runtime, "swift_task_enqueueGlobalWithDelay_hook");
        kc_deadlineSlot = dlsym(runtime, "swift_task_enqueueGlobalWithDeadline_hook");
        kc_jobID = dlsym(runtime, "swift_task_getJobTaskId");
        kc_flags = dlsym(runtime, "swift_task_getJobFlags");
        kc_cancelled = dlsym(runtime, "swift_task_isCancelled");
        kc_current = dlsym(runtime, "swift_task_getCurrent");
        if (!kc_globalSlot || !kc_mainSlot || !kc_delaySlot || !kc_deadlineSlot ||
            !kc_jobID || !kc_flags || !kc_cancelled || !kc_current) {
            kc_status = @"unsupportedRuntime"; return NO;
        }
        // Runtime slots are not a composable observer API. Refuse an existing owner;
        // retaining and restoring an unknown callback could race or break its executor.
        if (*kc_globalSlot || *kc_mainSlot || *kc_delaySlot || *kc_deadlineSlot) {
            kc_status = @"hookAlreadyOwned"; return NO;
        }
        *kc_globalSlot = KCGlobal; *kc_mainSlot = KCMain;
        *kc_delaySlot = KCAfter; *kc_deadlineSlot = KCAt;
        // Darwin MainActor uses the dispatch-queue path and bypasses the legacy
        // main hook. Rebind that exported Swift-ABI entry without changing queues.
        kc_dispatchOriginal = dlsym(runtime, "swift_task_enqueueOnDispatchQueue");
        if (kc_dispatchOriginal) {
            struct rebinding binding = {"swift_task_enqueueOnDispatchQueue", (void *)KCOnDispatch, (void **)&kc_dispatchOriginal};
            kc_dispatchRebound = rebind_symbols(&binding, 1) == 0;
        }
        kc_installed = YES; kc_status = @"recording";
        atomic_store(&kc_enabled, true);
        return YES;
    }
#endif
}
+ (void)stop {
    @synchronized(self) {
        atomic_store(&kc_enabled, false);
        if (kc_installed) kc_status = @"stopped";
        // Installed trampolines stay resident, forwarding exactly once. Do not mutate
        // callback slots while runtime threads may already be reading them.
    }
}
+ (void)reset {
    pthread_mutex_lock(&kc_lock);
    kc_count = kc_cursor = 0; kc_overwritten = 0; atomic_store(&kc_dropped, 0);
    memset(kc_executorCounts, 0, sizeof(kc_executorCounts));
    pthread_mutex_unlock(&kc_lock);
}
+ (NSDictionary<NSString *, id> *)report {
    // Allocate outside the scheduling lock. Symbolication/ObjC work is outside it too.
    KCConcurrencyEvent *copy = calloc(KCCapacity, sizeof(KCConcurrencyEvent));
    if (!copy) return @{@"status": @"allocationFailed"};
    pthread_mutex_lock(&kc_lock);
    size_t count = kc_count;
    for (size_t i = 0; i < count; i++) copy[i] = kc_events[(kc_cursor + KCCapacity - count + i) % KCCapacity];
    uint64_t overwritten = kc_overwritten, dropped = atomic_load(&kc_dropped);
    uint64_t counts[5]; memcpy(counts, kc_executorCounts, sizeof(counts));
    pthread_mutex_unlock(&kc_lock);
    NSString *status;
    @synchronized(self) { status = kc_status; }
    NSMutableArray *events = [NSMutableArray arrayWithCapacity:count];
    NSMutableDictionary<NSString *, NSMutableDictionary *> *tasks = [NSMutableDictionary dictionary];
    NSArray *executors = @[@"global", @"main", @"delayed", @"deadline", @"dispatch"];
    NSMutableDictionary<NSNumber *, NSNumber *> *mainBuckets = [NSMutableDictionary dictionary];
    NSMutableDictionary<NSNumber *, NSNumber *> *globalBuckets = [NSMutableDictionary dictionary];
    for (size_t i = 0; i < count; i++) {
        KCConcurrencyEvent event = copy[i];
        BOOL isTask = (event.flags & 0xff) == 0;
        NSString *key = [NSString stringWithFormat:@"%c:%llu", isTask ? 't' : 'j', event.identity];
        NSMutableArray *stack = [NSMutableArray array];
        for (int f = 0; f < event.frameCount; f++) {
            Dl_info info = {0};
            dladdr(event.frames[f], &info);
            [stack addObject:@{@"pc": [NSString stringWithFormat:@"%p", event.frames[f]],
                               @"symbol": info.dli_sname ? @(info.dli_sname) : @"<unresolved>",
                               @"image": info.dli_fname ? @(info.dli_fname) : @"<unknown>"}];
        }
        NSMutableDictionary *row = [@{@"id": key, @"timestamp": @(event.timestamp),
            @"address": [NSString stringWithFormat:@"0x%lx", (unsigned long)event.address],
            @"submitterTaskID": [NSString stringWithFormat:@"%llu", event.submitter],
            @"threadID": [NSString stringWithFormat:@"%llu", event.thread],
            @"executor": executors[event.executor], @"cancelledAtEnqueue": @(event.cancelled),
            @"jobFlags": @(event.flags), @"stack": stack} mutableCopy];
        if (event.executor == 2) row[@"delayNanoseconds"] = @(event.delay);
        if (event.executor == 3) row[@"deadline"] = @{@"seconds": @(event.sec), @"nanoseconds": @(event.nsec),
            @"toleranceSeconds": @(event.toleranceSec), @"toleranceNanoseconds": @(event.toleranceNsec), @"clock": @(event.clock)};
        [events addObject:row];
        if (event.executor == 1) {
            NSNumber *bucket = @((long long)event.timestamp);
            mainBuckets[bucket] = @([mainBuckets[bucket] unsignedIntegerValue] + 1);
        }
        if (event.executor == 0) {
            NSNumber *bucket = @((long long)event.timestamp);
            globalBuckets[bucket] = @([globalBuckets[bucket] unsignedIntegerValue] + 1);
        }
        if (!isTask) continue;
        NSMutableDictionary *task = tasks[key];
        if (!task) {
            task = [@{@"id": key, @"firstObserved": @(event.timestamp), @"enqueueCount": @0,
                      @"mainEnqueueCount": @0, @"executorChanges": @0, @"cancelledEnqueueCount": @0,
                      @"firstStack": stack} mutableCopy]; tasks[key] = task;
        }
        NSString *previous = task[@"lastExecutor"];
        // Delay/deadline are timer submissions, not executor identities.
        if (event.executor != 2 && event.executor != 3 && previous && ![previous isEqual:executors[event.executor]])
            task[@"executorChanges"] = @([task[@"executorChanges"] unsignedIntegerValue] + 1);
        if (event.executor != 2 && event.executor != 3) task[@"lastExecutor"] = executors[event.executor];
        task[@"lastObserved"] = @(event.timestamp);
        task[@"enqueueCount"] = @([task[@"enqueueCount"] unsignedIntegerValue] + 1);
        if (event.executor == 1) task[@"mainEnqueueCount"] = @([task[@"mainEnqueueCount"] unsignedIntegerValue] + 1);
        if (event.cancelled) {
            if (!task[@"firstCancelledObservation"]) task[@"firstCancelledObservation"] = @(event.timestamp);
            task[@"lastCancelledObservation"] = @(event.timestamp);
            task[@"cancelledEnqueueCount"] = @([task[@"cancelledEnqueueCount"] unsignedIntegerValue] + 1);
        }
    }
    free(copy);
    NSMutableArray *findings = [NSMutableArray array];
    for (NSString *key in [[tasks allKeys] sortedArrayUsingSelector:@selector(compare:)]) {
        NSDictionary *task = tasks[key];
        double cancellationSpan = [task[@"lastCancelledObservation"] doubleValue] - [task[@"firstCancelledObservation"] doubleValue];
        if ([task[@"cancelledEnqueueCount"] integerValue] >= 3 && cancellationSpan >= 1)
            [findings addObject:@{@"kind": @"schedulingAfterCancellation", @"taskID": key,
                @"observedSeconds": @(cancellationSpan), @"message": @"取消标记出现后仍多次调度；可能正在清理资源，请检查取消响应。"}];
        if ([task[@"executorChanges"] integerValue] >= 20)
            [findings addObject:@{@"kind": @"frequentExecutorChanges", @"taskID": key,
                @"message": @"观测到至少 20 次调度类别变化；检查是否可合并跨执行器操作。延时类别不代表独立执行器。"}];
        double span = [task[@"lastObserved"] doubleValue] - [task[@"firstObserved"] doubleValue];
        if ([task[@"enqueueCount"] integerValue] >= 100 && span <= 5)
            [findings addObject:@{@"kind": @"frequentTaskEnqueue", @"taskID": key,
                @"count": task[@"enqueueCount"], @"observedSeconds": @(span),
                @"message": @"同一任务在 5 秒内至少 100 次入队；检查高频 yield、循环及过细的任务切分。"}];
        if (span >= 10)
            [findings addObject:@{@"kind": @"longObservedActivity", @"taskID": key,
                @"observedSeconds": @(span), @"message": @"同一任务跨至少 10 秒仍有调度活动；核对是否符合业务预期。此时长不是 CPU 耗时。"}];
    }
    for (NSNumber *bucket in [[mainBuckets allKeys] sortedArrayUsingSelector:@selector(compare:)]) {
        if ([mainBuckets[bucket] integerValue] >= 100)
            [findings addObject:@{@"kind": @"mainExecutorEnqueueBurst", @"second": bucket,
                @"count": mainBuckets[bucket], @"message": @"一秒内至少 100 次主执行器入队；这是调度压力线索，不等于卡顿或执行耗时。"}];
    }
    for (NSNumber *bucket in [[globalBuckets allKeys] sortedArrayUsingSelector:@selector(compare:)]) {
        if ([globalBuckets[bucket] integerValue] >= 200)
            [findings addObject:@{@"kind": @"globalEnqueueBurst", @"second": bucket,
                @"count": globalBuckets[bucket], @"message": @"一秒内至少 200 次全局入队；检查任务洪峰及过细的并发任务拆分。"}];
    }
    return @{@"schemaVersion": @1, @"status": status, @"events": events,
        @"tasks": [[tasks allValues] sortedArrayUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) { return [a[@"id"] compare:b[@"id"]]; }],
        @"findings": findings, @"capacity": @(KCCapacity), @"overwrittenEvents": @(overwritten), @"droppedEvents": @(dropped),
        @"coverage": @{@"creation": @NO, @"completion": @NO, @"executionDuration": @NO, @"parentChildRelationships": @NO,
                       @"enqueueStacks": @YES, @"cancellationAtEnqueue": @YES, @"dispatchRebindingRegistered": @(kc_dispatchRebound),
                       @"completeMainActorCoverage": @NO,
                       @"observedEventCounts": @{@"global": @(counts[0]), @"main": @(counts[1]), @"delayed": @(counts[2]), @"deadline": @(counts[3]), @"dispatch": @(counts[4])}},
        @"limitations": @[@"仅覆盖经过 hook/重绑定的 global/main/dispatch/delay/deadline 入队；actor 内部调度、内联执行可能不经过这些入口。",
            @"首次观察不是创建，最后观察不是完成；submitter 不是父任务。无事件不能证明任务已结束。",
            @"Darwin 的普通 MainActor/时钟调度可能绕过旧 hook；重绑定注册成功不代表覆盖这些路径，请检查 observedEventCounts。",
            @"不自动判断任务泄漏、页面归属、MainActor 执行耗时或取消请求发生时间。",
            @"调用栈为调度现场的同步栈，不是完整 async 调用链。事件时间为单调时钟秒。"]};
}
+ (BOOL)exportToURL:(NSURL *)url error:(NSError **)error {
    NSData *data = [NSJSONSerialization dataWithJSONObject:[self report] options:NSJSONWritingPrettyPrinted | NSJSONWritingSortedKeys error:error];
    return data && [data writeToURL:url options:NSDataWritingAtomic error:error];
}
@end
