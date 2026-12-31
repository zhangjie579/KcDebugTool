#import <Foundation/Foundation.h>
#import <mach/mach.h>
/// 所有权：实现负责释放 task_threads 返回的每个 send right 及数组内存。
FOUNDATION_EXPORT NSDictionary<NSNumber *, NSDictionary *> *KcSampleThreads(void);
/// 调用方持有 thread 的 send right。抓取失败时 frames 为空。
FOUNDATION_EXPORT NSDictionary *KcSampleThread(thread_t thread);
