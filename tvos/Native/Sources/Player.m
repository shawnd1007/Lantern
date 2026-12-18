#import "Player.h"
#import <QuartzCore/CAMetalLayer.h>
#import <Libmpv/mpv/client.h>

@interface MovieSurface : UIView
@property(nonatomic,readonly) CAMetalLayer *drawable;
@end
@implementation MovieSurface
- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        // MoltenVK configures this layer from its render thread. Keep it independent
        // of UIKit's main-thread-only backing layer.
        _drawable = [CAMetalLayer layer];
        [self.layer addSublayer:_drawable];
        self.clipsToBounds = YES;
        self.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    }
    return self;
}
- (void)layoutSubviews {
    [super layoutSubviews];
    if (!self.superview) return;
    // mpv creates its swapchain while "Preparing playback" occupies a row.
    // Keep the drawable at TV size from frame one. Only clip the visible
    // area to expose the web controls, without resizing or shifting video.
    CGRect canvas = [self convertRect:self.superview.bounds fromView:self.superview];
    CGFloat scale = self.window.screen.scale ?: 1;
    CAMetalLayer *metal = self.drawable;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    metal.frame = canvas;
    metal.contentsScale = scale;
    metal.drawableSize = CGSizeMake(canvas.size.width * scale, canvas.size.height * scale);
    [CATransaction commit];
}
@end

static NSURL *mediaURL(id value) {
    if (![value isKindOfClass:NSString.class] || [value length] > 32768) return nil;
    NSURL *url = [NSURL URLWithString:value];
    return url.host.length && !url.user && !url.password &&
        [@[@"http", @"https"] containsObject:url.scheme.lowercaseString] ? url : nil;
}
static double number(id value, double fallback) {
    if (![value isKindOfClass:NSNumber.class]) return fallback;
    double n = [value doubleValue];
    return isfinite(n) ? n : fallback;
}
static NSString *property(mpv_handle *mpv, NSString *name) {
    char *str = mpv_get_property_string(mpv, name.UTF8String);
    NSString *value = str ? [NSString stringWithUTF8String:str] : nil;
    mpv_free(str);
    return value ?: @"";
}
static double scalar(mpv_handle *mpv, const char *name) {
    double value = 0;
    return mpv_get_property(mpv, name, MPV_FORMAT_DOUBLE, &value) >= 0 && isfinite(value) ? value : 0;
}
static BOOL flag(mpv_handle *mpv, const char *name) {
    int value = 0;
    return mpv_get_property(mpv, name, MPV_FORMAT_FLAG, &value) >= 0 && value;
}

@implementation Player {
    __weak UIView *_parent;
    MovieSurface *_surface;
    UILabel *_captions;
    double _captionScale;
    BOOL _nativeText, _selectedTrack;
    CGRect _rect;
    mpv_handle *_mpv;
    NSTimer *_poll, *_sleepTimer;
    LanternReply _opening;
    void (^_onSleep)(void);
    CFTimeInterval _started, _lastMovement;
    double _position, _duration, _volume;
    BOOL _failed, _ended, _loaded, _longForm, _live, _fullscreen;
    NSString *_aspect;
    id _sleepOption;
    NSMutableSet *_subtitleURLs;
}
- (instancetype)initWithParent:(UIView *)parent onSleep:(void (^)(void))onSleep {
    if ((self = [super init])) {
        _parent = parent; _onSleep = [onSleep copy]; _volume = 100;
        _sleepOption = @"off"; _aspect = @"fit";
    }
    return self;
}
- (void)settle:(BOOL)started {
    LanternReply completion = _opening;
    _opening = nil;
    if (completion) completion(@(started));
}
- (void)stop:(BOOL)preserve {
    [_poll invalidate]; _poll = nil; _captions = nil;
    [self settle:NO];
    MovieSurface *oldSurface = _surface;
    [oldSurface removeFromSuperview]; _surface = nil;
    mpv_handle *old = _mpv;
    _mpv = NULL;
    if (old) {
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            mpv_terminate_destroy(old);
            // Metal may still access the drawable until destruction finishes.
            dispatch_async(dispatch_get_main_queue(), ^{ (void)oldSurface.layer; });
        });
    }
    if (!preserve) {
        [_sleepTimer invalidate]; _sleepTimer = nil;
        _sleepOption = @"off"; _fullscreen = NO; _aspect = @"fit";
    }
    _failed = _ended = _loaded = NO;
    _position = _duration = 0;
    UIApplication.sharedApplication.idleTimerDisabled = NO;
}
- (void)play:(NSDictionary *)input reply:(LanternReply)reply {
    [self stop:YES];
    NSURL *url = mediaURL(input[@"url"]);
    NSString *path = url.path.lowercaseString;
    NSSet *clips = [NSSet setWithArray:@[@"401",@"403",@"429",@"500",@"content_proxy_limit_reached",@"download_failed",@"downloading",@"no_matching_file",@"payment_required",@"store_limit_exceeded",@"unavailable_for_legal_reasons"]];
    if (!url || ([url.host.lowercaseString isEqual:@"slate.elfhosted.com"] && [path isEqual:@"/slate.m3u8"]) ||
        ([path.stringByDeletingLastPathComponent hasSuffix:@"/static"] && [path.pathExtension isEqual:@"mp4"] &&
         [clips containsObject:path.lastPathComponent.stringByDeletingPathExtension])) { reply(@NO); return; }
    _mpv = mpv_create();
    if (!_mpv) { reply(@NO); return; }
    _opening = [reply copy];
    _surface = [[MovieSurface alloc] initWithFrame:CGRectIsEmpty(_rect) ? _parent.bounds : _rect];
    _nativeText = YES; _selectedTrack = NO;
    _captionScale = number(input[@"subtitleScale"], 1);
    _captions = [[UILabel alloc] initWithFrame:CGRectZero];
    _captions.numberOfLines = 0;
    _captions.textAlignment = NSTextAlignmentCenter;
    _captions.textColor = UIColor.whiteColor;
    _captions.backgroundColor = [UIColor.blackColor colorWithAlphaComponent:0.8];
    _captions.accessibilityIdentifier = @"LanternCaption";
    [_surface addSubview:_captions];
    _surface.backgroundColor = UIColor.blackColor; _surface.userInteractionEnabled = NO;
    [_parent addSubview:_surface];
    [_surface layoutIfNeeded];
    int64_t wid = (int64_t)(intptr_t)(__bridge void *)_surface.drawable;
    mpv_set_option(_mpv, "wid", MPV_FORMAT_INT64, &wid);
    NSDictionary *options = @{
        @"vo":@"gpu-next", @"gpu-api":@"vulkan", @"gpu-context":@"moltenvk",
        @"hwdec":@"videotoolbox", @"ao":@"audiounit", @"idle":@"yes", @"keep-open":@"yes",
        @"config":@"no", @"load-scripts":@"no", @"ytdl":@"no", @"autoload-files":@"no",
        @"sub-auto":@"no", @"audio-file-auto":@"no", @"sid":@"auto", @"sub-visibility":@"no", @"alang":input[@"audioLanguage"] ?: @"en,eng",
        @"tls-verify":@"yes", @"tls-ca-file":[NSBundle.mainBundle pathForResource:@"ca-bundle" ofType:@"crt" inDirectory:@"Fire"],
        @"demuxer-lavf-o":@"protocol_whitelist=[http,https,tcp,tls,crypto,httpproxy,data]",
        @"network-timeout":@"10", @"cache":@"yes", @"demuxer-max-bytes":@"48MiB",
        @"volume":@(_volume).stringValue, @"sub-scale":@(MAX(0.5, MIN(2.5, number(input[@"subtitleScale"], 1)))).stringValue
    };
    for (NSString *key in options) mpv_set_option_string(_mpv, key.UTF8String, [options[key] UTF8String]);
    NSDictionary *headers = [input[@"headers"] isKindOfClass:NSDictionary.class] ? input[@"headers"] : @{};
    NSMutableArray<NSString *> *fields = [NSMutableArray array];
    if ([url.scheme isEqual:@"https"]) {
        for (NSString *key in headers) {
            NSString *value = headers[key];
            if (![@[@"referer", @"origin", @"user-agent"] containsObject:key.lowercaseString] ||
                ![value isKindOfClass:NSString.class] || value.length > 4096 ||
                [value rangeOfString:@"[^ -~]" options:NSRegularExpressionSearch].location != NSNotFound) continue;
            [fields addObject:[NSString stringWithFormat:@"%@: %@", key, value]];
        }
    }
    if (fields.count) {
        mpv_node nodes[fields.count];
        for (NSUInteger i = 0; i < fields.count; i++)
            nodes[i] = (mpv_node){ .format = MPV_FORMAT_STRING, .u.string = (char *)fields[i].UTF8String };
        mpv_node_list list = {.num = (int)fields.count, .values = nodes};
        mpv_node node = {.format = MPV_FORMAT_NODE_ARRAY, .u.list = &list};
        mpv_set_option(_mpv, "http-header-fields", MPV_FORMAT_NODE, &node);
    }
    double start = MAX(0, number(input[@"start"], 0));
    if (start > 0) mpv_set_option_string(_mpv, "start", @(start).stringValue.UTF8String);
    if (mpv_initialize(_mpv) < 0) { [self stop:YES]; return; }
    [self applyAspect];
    const char *args[] = {"loadfile", url.absoluteString.UTF8String, "replace", NULL};
    if (mpv_command_async(_mpv, 0, args) < 0) { [self stop:YES]; return; }
    _longForm = [input[@"longForm"] boolValue]; _live = [input[@"live"] boolValue];
    _started = _lastMovement = CACurrentMediaTime();
    _subtitleURLs = [NSMutableSet set];
    _poll = [NSTimer scheduledTimerWithTimeInterval:0.12 target:self selector:@selector(tick) userInfo:nil repeats:YES];
    UIApplication.sharedApplication.idleTimerDisabled = YES;
}
- (void)tick {
    if (!_mpv || _failed || _ended) return;
    mpv_event *event;
    while ((event = mpv_wait_event(_mpv, 0))->event_id != MPV_EVENT_NONE) {
        if (event->event_id == MPV_EVENT_FILE_LOADED) _loaded = YES;
        if (event->event_id == MPV_EVENT_END_FILE && ((mpv_event_end_file *)event->data)->reason == MPV_END_FILE_REASON_ERROR) _failed = YES;
    }
    CFTimeInterval now = CACurrentMediaTime();
    if (_loaded) {
        _duration = MAX(0, scalar(_mpv, "duration"));
        double next = MAX(0, scalar(_mpv, "time-pos"));
        if (next != _position || flag(_mpv, "pause")) _lastMovement = now;
        _position = next;
        if (_opening && _longForm && !_live && _duration > 0 && _duration < 30) _failed = YES;
        if (!_failed && _opening && flag(_mpv, "vo-configured") && scalar(_mpv,"video-params/w") > 0 &&
            _lastMovement > _started) [self settle:YES];
        if (flag(_mpv, "eof-reached")) {
            if (_live || _opening) _failed = YES;
            else { _ended = YES; if (_duration > 0) _position = _duration; }
            if (_ended && [_sleepOption isEqual:@"end"]) {
                [_sleepTimer invalidate];
                _sleepTimer = [NSTimer scheduledTimerWithTimeInterval:0.8 target:self selector:@selector(sleepElapsed) userInfo:nil repeats:NO];
            }
        }
    }
    if ((_opening && now - _started > 16) || (!_opening && now - _lastMovement > 30)) _failed = YES;
    if (_failed) [self settle:NO];
    if (_mpv && _loaded) [self updateCaptions];
}
// Use UIKit font fallback for plain-text tracks, including scripts for which
// libass may have no font on tvOS. Leave styled ASS and bitmap tracks to mpv.
- (void)updateCaptions {
    if (!_selectedTrack) return;
    NSString *codec = property(_mpv, @"current-tracks/sub/codec");
    BOOL plain = [@[@"subrip", @"srt", @"webvtt", @"mov_text", @"text"] containsObject:codec];
    if (plain != _nativeText) {
        _nativeText = plain;
        mpv_set_property_string(_mpv, "sub-visibility", plain ? "no" : "yes");
    }
    NSString *cue = plain ? property(_mpv, @"sub-text") : @"";
    _captions.hidden = !cue.length;
    if (!cue.length) return;
    CGFloat width = _surface.bounds.size.width, height = _surface.bounds.size.height;
    _captions.font = [UIFont systemFontOfSize:height * 0.041 * _captionScale weight:UIFontWeightMedium];
    _captions.text = cue;
    CGSize size = [_captions sizeThatFits:CGSizeMake(width * 0.88, height * 0.4)];
    CGFloat h = MIN(height * 0.4, ceil(size.height) + 12);
    _captions.frame = CGRectMake((width - size.width) / 2 - 16, height * 0.91 - h, size.width + 32, h);
}
- (void)pause {
    if (_mpv) mpv_set_property_string(_mpv, "pause", "yes");
}
- (void)sleepElapsed { [self pause]; if (_onSleep) _onSleep(); }
- (NSDictionary *)sleepStatus {
    if (!_sleepTimer || [_sleepOption isEqual:@"end"]) return @{@"option":_sleepOption};
    return @{@"option":_sleepOption, @"deadline":@(_sleepTimer.fireDate.timeIntervalSince1970 * 1000)};
}
- (NSDictionary *)status {
    NSString *state = _failed ? @"failed" : (!_mpv || (_ended && ![_sleepOption isEqual:@"end"])) ? @"idle" : @"playing";
    NSMutableDictionary *result = [@{@"state":state, @"volume":@(_volume), @"sleep":[self sleepStatus], @"fullscreen":@(_fullscreen)} mutableCopy];
    if (!_mpv) return result;
    result[@"positionMs"] = @((long long)(_position * 1000)); result[@"durationMs"] = @((long long)(_duration * 1000));
    result[@"paused"] = @(flag(_mpv, "pause")); result[@"seekable"] = @(flag(_mpv, "seekable"));
    if (_ended) result[@"reason"] = @"eof";
    NSMutableArray *tracks = [NSMutableArray array];
    int count = MIN(256, (int)scalar(_mpv, "track-list/count"));
    for (int i = 0; i < count; i++) {
        NSString *prefix = [NSString stringWithFormat:@"track-list/%d/", i];
        NSString *(^get)(NSString *) = ^(NSString *name){ return property(self->_mpv, [prefix stringByAppendingString:name]); };
        NSString *type = get(@"type");
        if (![@[@"audio",@"sub"] containsObject:type]) continue;
        [tracks addObject:@{@"type":type, @"id":@(get(@"id").integerValue), @"title":get(@"title"),
                            @"lang":get(@"lang"), @"forced":@([get(@"forced") isEqual:@"yes"]),
                            @"sdh":@([get(@"hearing-impaired") isEqual:@"yes"]), @"selected":@([get(@"selected") isEqual:@"yes"])}];
    }
    result[@"tracks"] = tracks;
    return result;
}
- (void)applyAspect {
    if (!_mpv) return;
    mpv_set_property_string(_mpv, "keepaspect", [_aspect isEqual:@"stretch"] ? "no" : "yes");
    mpv_set_property_string(_mpv, "panscan", [_aspect isEqual:@"zoom"] ? "1" : "0");
    mpv_set_property_string(_mpv, "video-aspect-override", [@[@"16:9", @"4:3"] containsObject:_aspect] ? _aspect.UTF8String : "-1");
}
- (BOOL)handle:(NSString *)op args:(NSArray *)args reply:(LanternReply)reply {
    id arg = args.firstObject;
    if ([op isEqual:@"play"]) { [self play:arg reply:reply]; return YES; }
    if ([op isEqual:@"status"]) { reply([self status]); return YES; }
    if ([op isEqual:@"layoutVideo"]) {
        double w = number(arg[@"viewportWidth"], 0), h = number(arg[@"viewportHeight"], 0);
        if (w <= 0 || h <= 0) { reply(@NO); return YES; }
        double sx = _parent.bounds.size.width / w, sy = _parent.bounds.size.height / h;
        CGRect rect = CGRectMake(number(arg[@"left"],0)*sx, number(arg[@"top"],0)*sy,
            (number(arg[@"right"],0)-number(arg[@"left"],0))*sx, (number(arg[@"bottom"],0)-number(arg[@"top"],0))*sy);
        rect = CGRectIntersection(rect, _parent.bounds);
        if (!CGRectIsEmpty(rect)) {
            _rect = rect;
            _surface.frame = rect;
            // Moving a same-sized clip does not automatically trigger layout.
            [_surface setNeedsLayout];
        }
        reply(@(!CGRectIsEmpty(rect))); return YES;
    }
    if ([op isEqual:@"sleep"]) {
        [_sleepTimer invalidate]; _sleepTimer = nil;
        id value = arg[@"option"];
        _sleepOption = [@[@"end", @15, @30, @60, @90, @120] containsObject:value] ? value : @"off";
        if ([_sleepOption isKindOfClass:NSNumber.class])
            _sleepTimer = [NSTimer scheduledTimerWithTimeInterval:[value doubleValue]*60 target:self selector:@selector(sleepElapsed) userInfo:nil repeats:NO];
        reply([self sleepStatus]); return YES;
    }
    if ([op isEqual:@"stop"]) [self stop:[arg respondsToSelector:@selector(boolValue)] && [arg boolValue]];
    else if ([op isEqual:@"fullscreen"]) _fullscreen = [arg boolValue];
    else if ([op isEqual:@"aspectRatio"]) { _aspect = [@[@"fit",@"zoom",@"stretch",@"16:9",@"4:3"] containsObject:arg] ? arg : @"fit"; [self applyAspect]; }
    else if ([op isEqual:@"volume"]) { _volume = MAX(0, MIN(100, number(arg,100))); if (_mpv) mpv_set_property(_mpv,"volume",MPV_FORMAT_DOUBLE,&_volume); }
    else if ([op isEqual:@"pause"]) { if (_mpv) mpv_set_property_string(_mpv, "pause", [arg boolValue] ? "yes" : "no"); }
    else if ([op isEqual:@"seek"] || [op isEqual:@"seekTo"]) {
        const char *command[] = {"seek", @(number(arg,0)).stringValue.UTF8String, [op isEqual:@"seek"] ? "relative+exact" : "absolute+exact", NULL};
        if (_mpv) mpv_command_async(_mpv, 0, command);
    } else if ([op isEqual:@"track"]) {
        if (_mpv && [arg isEqual:@"sub"]) {
            _selectedTrack = YES;
            _captions.hidden = YES;
        }
        if (_mpv && args.count == 2 && [@[@"audio",@"sub"] containsObject:arg])
            mpv_set_property_string(_mpv, [arg isEqual:@"audio"] ? "aid" : "sid", [[args[1] description] UTF8String]);
    } else if ([op isEqual:@"subtitleScale"]) {
        double value = MAX(0.5,MIN(2.5,number(arg,1))); _captionScale = value; if (_mpv) mpv_set_property(_mpv,"sub-scale",MPV_FORMAT_DOUBLE,&value);
    } else if ([op isEqual:@"subtitles"]) {
        for (NSDictionary *track in arg) {
            if (!_mpv || _subtitleURLs.count >= 16) break;
            NSURL *url = mediaURL(track[@"url"]);
            if (!url || [_subtitleURLs containsObject:url.absoluteString]) continue;
            [_subtitleURLs addObject:url.absoluteString];
            NSString *lang = [track[@"lang"] isKindOfClass:NSString.class] ? track[@"lang"] : @"";
            NSString *title = [track[@"title"] isKindOfClass:NSString.class] ? track[@"title"] : lang;
            const char *command[] = {"sub-add", url.absoluteString.UTF8String, "auto", title.UTF8String, lang.UTF8String, NULL};
            mpv_command_async(_mpv, 0, command);
        }
    } else return NO;
    reply(@YES); return YES;
}
@end
