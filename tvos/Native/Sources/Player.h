#import <UIKit/UIKit.h>
NS_ASSUME_NONNULL_BEGIN
typedef void (^LanternReply)(id value);
@interface Player : NSObject
- (instancetype)initWithParent:(UIView *)parent onSleep:(void (^)(void))onSleep;
- (BOOL)handle:(NSString *)operation args:(NSArray *)args reply:(LanternReply)reply;
- (void)pause;
@end
NS_ASSUME_NONNULL_END
