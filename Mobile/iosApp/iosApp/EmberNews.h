#import <Foundation/Foundation.h>
NS_ASSUME_NONNULL_BEGIN
@protocol LanternByteStream <NSObject>
@property(nonatomic, readonly) int64_t length;
- (int64_t)readAt:(int64_t)position into:(void *)buffer count:(int64_t)count;
- (void)cancel;
@end
FOUNDATION_EXPORT NSData * _Nullable LanternDecode(NSData *wire, uint32_t checksum, BOOL verify);
@interface EmberNewsBox : NSObject
@property(atomic, strong, nullable) id<LanternByteStream> current;
@end
FOUNDATION_EXPORT void EmberRegisterNews(void *mpv, EmberNewsBox *box);
NS_ASSUME_NONNULL_END
