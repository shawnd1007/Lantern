#import <UIKit/UIKit.h>
typedef void (^LanternReply)(id value);
@interface Player : NSObject
- (instancetype)initWithParent:(UIView *)parent onSleep:(void (^)(void))onSleep;
- (BOOL)handle:(NSString *)operation args:(NSArray *)args reply:(LanternReply)reply;
- (void)pause;
@end
