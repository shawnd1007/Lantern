#import "EmberNews.h"
#import <QuartzCore/CAMetalLayer.h>
#import <Libmpv/mpv/client.h>

#import <Libmpv/mpv/stream_cb.h>
#import <zlib.h>

// Decode one complete yEnc body, removing NNTP dot stuffing before unescaping.
NSData *LanternDecode(NSData *wire, uint32_t checksum, BOOL verify) {
    const uint8_t *src = wire.bytes;
    NSMutableData *decoded = [NSMutableData dataWithLength:wire.length];
    uint8_t *dst = decoded.mutableBytes;
    NSUInteger count = 0;
    BOOL line = YES;
    for (NSUInteger i = 0; i < wire.length; i++) {
        uint8_t c = src[i];
        if (c == '\r' || c == '\n') { line = YES; continue; }
        if (line && c == '.' && i + 1 < wire.length && src[i+1] == '.') i++;
        line = NO;
        if (c == '=') {
            if (++i == wire.length) return nil;
            c = src[i] - 64;
        }
        dst[count++] = c - 42;
    }
    if (verify && crc32(0, dst, (uInt)count) != checksum) return nil;
    decoded.length = count;
    return decoded;
}

// mpv calls these on its reader threads. Keep each seek cursor independent.
@interface NewsCursor : NSObject
@property(nonatomic,strong) id<LanternByteStream> stream;
@property(nonatomic) int64_t offset;
@end
@implementation NewsCursor
@end
static int64_t newsRead(void *cookie, char *buf, uint64_t n) {
    @autoreleasepool {
        NewsCursor *c = (__bridge NewsCursor *)cookie;
        int64_t r = [c.stream readAt:c.offset into:buf count:MIN(n, 1048576)];
        if (r > 0) c.offset += r;
        return r;
    }
}
static int64_t newsSeek(void *cookie, int64_t offset) {
    NewsCursor *c = (__bridge NewsCursor *)cookie;
    if (offset < 0 || offset > c.stream.length) return MPV_ERROR_GENERIC;
    c.offset = offset;
    return offset;
}
static int64_t newsSize(void *cookie) { return ((__bridge NewsCursor *)cookie).stream.length; }
static void newsClose(void *cookie) { CFRelease(cookie); }
static void newsCancel(void *cookie) { [((__bridge NewsCursor *)cookie).stream cancel]; }
@implementation EmberNewsBox
@end

static int newsOpen(void *context, char *url, mpv_stream_cb_info *info) {
    if (strcmp(url, "lanternnews://video") != 0) return MPV_ERROR_LOADING_FAILED;
    NewsCursor *cursor = [NewsCursor new];
    cursor.stream = ((__bridge EmberNewsBox *)context).current;
    if (!cursor.stream) return MPV_ERROR_LOADING_FAILED;
    *info = (mpv_stream_cb_info){ .cookie = (__bridge_retained void *)cursor,
        .read_fn = newsRead, .seek_fn = newsSeek, .size_fn = newsSize, .close_fn = newsClose,
        .cancel_fn = newsCancel };
    return 0;
}

void EmberRegisterNews(void *mpv, EmberNewsBox *box) {
    mpv_stream_cb_add_ro(mpv, "lanternnews", (__bridge void *)box, newsOpen);
}
