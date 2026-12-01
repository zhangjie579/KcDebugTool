#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN
@class UIViewController;
/// DEBUG builds start automatically when this module is linked. No Task wrappers,
/// registration or business-code instrumentation is required.
@interface KcConcurrencyMonitor : NSObject
+ (BOOL)start;
+ (void)stop;
+ (void)reset;
/// Bounded, value-only scheduling observations and evidence-based diagnostics.
+ (NSDictionary<NSString *, id> *)report;
+ (BOOL)exportToURL:(NSURL *)url error:(NSError **)error;
@end

@interface KcConcurrencyMonitor (Presentation)
+ (void)presentReportFrom:(UIViewController *)presenter;
@end
NS_ASSUME_NONNULL_END
