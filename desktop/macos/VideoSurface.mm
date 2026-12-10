#import <AppKit/AppKit.h>
#import <OpenGL/gl3.h>
#include <dlfcn.h>
#include <node_api.h>
#include <mpv/client.h>
#include <mpv/render_gl.h>
#include <cstring>
#include <string>
#include <vector>

@interface LanternVideoView : NSOpenGLView
@property(nonatomic, assign) mpv_handle *player;
@property(nonatomic, assign) mpv_render_context *renderer;
@end

@implementation LanternVideoView
- (NSView *)hitTest:(NSPoint)point {
    return nil;
}

- (void)drawRect:(NSRect)dirtyRect {
    if (!self.renderer) return;
    NSOpenGLContext *context = self.openGLContext;
    [context makeCurrentContext];
    NSSize pixels = [self convertSizeToBacking:self.bounds.size];
    if (pixels.width < 1 || pixels.height < 1) return;
    GLint framebuffer = 0;
    glGetIntegerv(GL_DRAW_FRAMEBUFFER_BINDING, &framebuffer);
    mpv_opengl_fbo target = {framebuffer, (int)pixels.width, (int)pixels.height, 0};
    int flip = 1;
    mpv_render_param params[] = {
        {MPV_RENDER_PARAM_OPENGL_FBO, &target},
        {MPV_RENDER_PARAM_FLIP_Y, &flip},
        {MPV_RENDER_PARAM_INVALID, nullptr}
    };
    mpv_render_context_update(self.renderer);
    mpv_render_context_render(self.renderer, params);
    [context flushBuffer];
    mpv_render_context_report_swap(self.renderer);
}
@end

static LanternVideoView *video;

static void *resolveOpenGL(void *, const char *name) {
    return dlsym(RTLD_DEFAULT, name);
}

static void scheduleDraw(void *context) {
    LanternVideoView *view = (__bridge LanternVideoView *)context;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (view.renderer) [view setNeedsDisplay:YES];
    });
}

static void closeVideo() {
    LanternVideoView *view = video;
    video = nil;
    if (!view) return;
    if (view.renderer) {
        [view.openGLContext makeCurrentContext];
        mpv_render_context_set_update_callback(view.renderer, nullptr, nullptr);
        mpv_render_context_free(view.renderer);
        view.renderer = nullptr;
        [NSOpenGLContext clearCurrentContext];
    }
    if (view.player) mpv_terminate_destroy(view.player);
    view.player = nullptr;
    [view removeFromSuperview];
}

static napi_value fail(napi_env env, const char *message) {
    napi_throw_error(env, nullptr, message);
    return nullptr;
}

static napi_value start(napi_env env, napi_callback_info info) {
    size_t count = 2, length = 0;
    napi_value args[2];
    void *buffer = nullptr;
    if (napi_get_cb_info(env, info, &count, args, nullptr, nullptr) != napi_ok || count != 2 ||
        napi_get_buffer_info(env, args[0], &buffer, &length) != napi_ok || length != sizeof(void *)) {
        return fail(env, "Lantern's Mac video parent is unavailable.");
    }
    void *parentPointer = nullptr;
    memcpy(&parentPointer, buffer, sizeof(parentPointer));
    NSView *parent = (__bridge NSView *)parentPointer;
    uint32_t optionCount = 0;
    if (!parent || napi_get_array_length(env, args[1], &optionCount) != napi_ok) {
        return fail(env, "Invalid Mac player configuration.");
    }
    closeVideo();

    NSOpenGLPixelFormatAttribute attributes[] = {
        NSOpenGLPFAOpenGLProfile, NSOpenGLProfileVersion3_2Core,
        NSOpenGLPFAAccelerated, NSOpenGLPFADoubleBuffer,
        NSOpenGLPFAColorSize, 24, 0
    };
    NSOpenGLPixelFormat *format = [[NSOpenGLPixelFormat alloc] initWithAttributes:attributes];
    if (!format) return fail(env, "The Mac video context could not be created.");
    video = [[LanternVideoView alloc] initWithFrame:NSMakeRect(0, 0, 1, 1) pixelFormat:format];
    video.wantsBestResolutionOpenGLSurface = YES;
    video.hidden = YES;
    [parent addSubview:video positioned:NSWindowAbove relativeTo:nil];
    [video.openGLContext makeCurrentContext];

    video.player = mpv_create();
    if (!video.player) {
        closeVideo();
        return fail(env, "The Mac playback engine could not be created.");
    }
    for (uint32_t index = 0; index < optionCount; index++) {
        napi_value item;
        size_t size = 0;
        if (napi_get_element(env, args[1], index, &item) != napi_ok ||
            napi_get_value_string_utf8(env, item, nullptr, 0, &size) != napi_ok) {
            closeVideo();
            return fail(env, "Invalid playback option.");
        }
        std::vector<char> bytes(size + 1);
        napi_get_value_string_utf8(env, item, bytes.data(), bytes.size(), nullptr);
        std::string option(bytes.data());
        auto separator = option.find('=');
        if (separator == std::string::npos ||
            mpv_set_option_string(video.player, option.substr(0, separator).c_str(), option.c_str() + separator + 1) < 0) {
            closeVideo();
            return fail(env, "The Mac playback engine rejected a startup option.");
        }
    }

    mpv_opengl_init_params gl = {resolveOpenGL, nullptr};
    mpv_render_param renderParams[] = {
        {MPV_RENDER_PARAM_API_TYPE, (void *)MPV_RENDER_API_TYPE_OPENGL},
        {MPV_RENDER_PARAM_OPENGL_INIT_PARAMS, &gl},
        {MPV_RENDER_PARAM_INVALID, nullptr}
    };
    mpv_render_context *renderer = nullptr;
    if (mpv_initialize(video.player) < 0 ||
        mpv_render_context_create(&renderer, video.player, renderParams) < 0) {
        closeVideo();
        return fail(env, "The Mac video renderer could not be started.");
    }
    video.renderer = renderer;
    mpv_render_context_set_update_callback(renderer, scheduleDraw, (__bridge void *)video);
    [NSOpenGLContext clearCurrentContext];
    return nullptr;
}

static napi_value layout(napi_env env, napi_callback_info info) {
    if (!video.superview) return nullptr;
    size_t count = 4;
    napi_value args[4];
    double bounds[4];
    if (napi_get_cb_info(env, info, &count, args, nullptr, nullptr) != napi_ok || count != 4) return nullptr;
    for (unsigned i = 0; i < count; i++) {
        if (napi_get_value_double(env, args[i], &bounds[i]) != napi_ok) return nullptr;
    }
    NSView *parent = video.superview;
    CGFloat scale = parent.window.backingScaleFactor ?: 1;
    NSRect frame = NSMakeRect(bounds[0] / scale, bounds[1] / scale, bounds[2] / scale, bounds[3] / scale);
    if (!parent.flipped) frame.origin.y = NSHeight(parent.bounds) - NSMaxY(frame);
    video.frame = frame;
    [video setNeedsDisplay:YES];
    return nullptr;
}

static napi_value visible(napi_env env, napi_callback_info info) {
    size_t count = 1;
    napi_value arg;
    bool show = false;
    if (napi_get_cb_info(env, info, &count, &arg, nullptr, nullptr) == napi_ok && count == 1) {
        napi_get_value_bool(env, arg, &show);
    }
    video.hidden = !show;
    if (show) [video setNeedsDisplay:YES];
    return nullptr;
}

static napi_value pollShutdown(napi_env env, napi_callback_info info) {
    bool stopped = false;
    if (video.player) {
        for (int count = 0; count < 64; count++) {
            mpv_event_id kind = mpv_wait_event(video.player, 0)->event_id;
            if (kind == MPV_EVENT_NONE) break;
            if (kind == MPV_EVENT_SHUTDOWN) {
                stopped = true;
                break;
            }
        }
    }
    napi_value result;
    napi_get_boolean(env, stopped, &result);
    return result;
}

static napi_value stop(napi_env env, napi_callback_info info) {
    closeVideo();
    return nullptr;
}

NAPI_MODULE_INIT() {
    napi_property_descriptor methods[] = {
        {"start", nullptr, start, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"layout", nullptr, layout, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"visible", nullptr, visible, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"pollShutdown", nullptr, pollShutdown, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"stop", nullptr, stop, nullptr, nullptr, nullptr, napi_default, nullptr},
    };
    napi_define_properties(env, exports, sizeof(methods) / sizeof(methods[0]), methods);
    return exports;
}
