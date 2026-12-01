#import "KcConcurrencyMonitor.h"
#import <UIKit/UIKit.h>

@interface KcConcurrencyReportViewController : UIViewController
@property(nonatomic, strong) UITextView *textView;
@property(nonatomic, strong) NSData *reportData;
@end

@implementation KcConcurrencyReportViewController
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Swift 并发诊断";
    self.view.backgroundColor = UIColor.whiteColor;
    self.textView = [[UITextView alloc] initWithFrame:self.view.bounds];
    self.textView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    self.textView.editable = NO;
    self.textView.font = [UIFont monospacedDigitSystemFontOfSize:12 weight:UIFontWeightRegular];
    [self.view addSubview:self.textView];
    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone target:self action:@selector(close)];
    self.navigationItem.rightBarButtonItems = @[
        [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemAction target:self action:@selector(share)],
        [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemRefresh target:self action:@selector(refresh)],
        [[UIBarButtonItem alloc] initWithTitle:@"清空" style:UIBarButtonItemStylePlain target:self action:@selector(reset)]];
    [self refresh];
}
- (void)refresh {
    self.navigationItem.prompt = @"正在整理调度事件…";
    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        NSData *data = [NSJSONSerialization dataWithJSONObject:KcConcurrencyMonitor.report options:NSJSONWritingPrettyPrinted | NSJSONWritingSortedKeys error:NULL];
        dispatch_async(dispatch_get_main_queue(), ^{
            weakSelf.reportData = data;
            weakSelf.textView.text = data ? [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] : @"报告生成失败";
            weakSelf.navigationItem.prompt = @"自动采集 · 调度线索及原始证据（JSON）";
        });
    });
}
- (void)reset { [KcConcurrencyMonitor reset]; [self refresh]; }
- (void)close { [self dismissViewControllerAnimated:YES completion:nil]; }
- (void)share {
    if (!self.reportData) return;
    NSURL *url = [[NSURL fileURLWithPath:NSTemporaryDirectory()] URLByAppendingPathComponent:[NSString stringWithFormat:@"swift_concurrency_%@.json", NSUUID.UUID.UUIDString]];
    if (![self.reportData writeToURL:url options:NSDataWritingAtomic error:NULL]) return;
    UIActivityViewController *activity = [[UIActivityViewController alloc] initWithActivityItems:@[url] applicationActivities:nil];
    activity.popoverPresentationController.barButtonItem = self.navigationItem.rightBarButtonItems.firstObject;
    [self presentViewController:activity animated:YES completion:nil];
}
@end

@implementation KcConcurrencyMonitor (Presentation)
+ (void)presentReportFrom:(UIViewController *)presenter {
    dispatch_async(dispatch_get_main_queue(), ^{
        [presenter presentViewController:[[UINavigationController alloc] initWithRootViewController:[KcConcurrencyReportViewController new]] animated:YES completion:nil];
    });
}
@end
