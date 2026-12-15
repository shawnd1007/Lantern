#import "Host.h"
#import "WebRuntime.h"
#import "Player.h"
#import "Lantern-Swift.h"
#import <dlfcn.h>

@interface RemoteSurface : UIView
@property(nonatomic,copy) void (^key)(NSString *);
@property(nonatomic) BOOL home;
@end
@implementation RemoteSurface {
    CFTimeInterval _down;
}
- (BOOL)canBecomeFocused { return YES; }
- (BOOL)canBecomeFirstResponder { return YES; }
- (NSString *)name:(UIPress *)p {
    if (p.key) {
        switch (p.key.keyCode) {
            case UIKeyboardHIDUsageKeyboardUpArrow: return @"ArrowUp";
            case UIKeyboardHIDUsageKeyboardDownArrow: return @"ArrowDown";
            case UIKeyboardHIDUsageKeyboardLeftArrow: return @"ArrowLeft";
            case UIKeyboardHIDUsageKeyboardRightArrow: return @"ArrowRight";
            case UIKeyboardHIDUsageKeyboardReturnOrEnter:
            case UIKeyboardHIDUsageKeypadEnter: return @"Enter";
            case UIKeyboardHIDUsageKeyboardEscape: return self.home ? nil : @"Back";
            case UIKeyboardHIDUsageKeyboardSpacebar: return @"PlayPause";
            default: return nil;
        }
    }
    switch (p.type) {
        case UIPressTypeUpArrow: return @"ArrowUp";
        case UIPressTypeDownArrow: return @"ArrowDown";
        case UIPressTypeLeftArrow: return @"ArrowLeft";
        case UIPressTypeRightArrow: return @"ArrowRight";
        case UIPressTypeSelect: return @"Enter";
        case UIPressTypeMenu: return self.home ? nil : @"Back";
        case UIPressTypePlayPause: return @"PlayPause";
        default: return nil;
    }
}
- (void)pressesBegan:(NSSet<UIPress *> *)presses withEvent:(UIPressesEvent *)event {
    NSMutableSet *unhandled = [presses mutableCopy];
    for (UIPress *press in presses) {
        NSString *key = [self name:press];
        if (!key) continue;
        [unhandled removeObject:press];
        if ([key isEqual:@"Enter"]) _down = CACurrentMediaTime();
        else if (![key isEqual:@"Back"]) self.key(key);
    }
    if (unhandled.count) [super pressesBegan:unhandled withEvent:event];
}
- (void)pressesEnded:(NSSet<UIPress *> *)presses withEvent:(UIPressesEvent *)event {
    NSMutableSet *unhandled = [presses mutableCopy];
    for (UIPress *press in presses) {
        NSString *key = [self name:press];
        if (!key) continue;
        [unhandled removeObject:press];
        if ([key isEqual:@"Enter"]) self.key(CACurrentMediaTime() - _down > 0.6 ? @"ContextMenu" : @"Enter");
        else if ([key isEqual:@"Back"]) self.key(key);
    }
    if (unhandled.count) [super pressesEnded:unhandled withEvent:event];
}
- (void)swipe:(UISwipeGestureRecognizer *)gesture {
    NSDictionary *keys = @{@(UISwipeGestureRecognizerDirectionUp):@"ArrowUp",@(UISwipeGestureRecognizerDirectionDown):@"ArrowDown",
        @(UISwipeGestureRecognizerDirectionLeft):@"ArrowLeft",@(UISwipeGestureRecognizerDirectionRight):@"ArrowRight"};
    self.key(keys[@(gesture.direction)]);
}
@end

static BOOL localPage(NSURL *url) {
    return [url.scheme isEqual:@"http"] && [url.host isEqual:@"127.0.0.1"] && url.port.integerValue == 39482 &&
        [url.path isEqual:@"/"] && !url.user && !url.password;
}

static NSString *const WebPreferencesKey = @"LanternWebPreferences";
static NSString *const GuidedSetupKey = @"lantern.guided.setup.v1";

static NSString *const DefaultPlayerKey = @"lantern.tv.defaultPlayer.v1";

static NSDictionary<NSString *, NSNumber *> *webPreferenceLimits(void) {
    return @{
        @"vortx.web.addons.v1": @(128 * 1024),
        @"vortx.web.settings.v1": @(24 * 1024),
        @"vortx.web.library.v1": @(64 * 1024),
        @"vortx.web.cw.v1": @(48 * 1024),
        @"vortx.web.cw.removed.v1": @(24 * 1024),
        @"lantern.playback-history.v1": @(32 * 1024),
        @"vortx.web.recent.v1": @(8 * 1024),
        GuidedSetupKey: @32,
        DefaultPlayerKey: @16,
    };
}

static BOOL validWebPreference(NSString *key, id value, NSUInteger limit) {
    if (value == NSNull.null) return YES;
    if (![value isKindOfClass:NSString.class] || [value lengthOfBytesUsingEncoding:NSUTF8StringEncoding] > limit) return NO;
    if ([key isEqual:DefaultPlayerKey]) return [@[@"Built-in", @"Infuse", @"VLC"] containsObject:value];
    if ([key isEqual:GuidedSetupKey]) return [value isEqual:@"dismissed"];
    id json = [NSJSONSerialization JSONObjectWithData:[value dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil];
    if ([key isEqual:@"vortx.web.settings.v1"]) return [json isKindOfClass:NSDictionary.class];
    if (![json isKindOfClass:NSArray.class]) return NO;
    if (![key isEqual:@"vortx.web.addons.v1"]) return YES;
    for (id candidate in json) {
        if (![candidate isKindOfClass:NSString.class]) return NO;
        NSURLComponents *url = [NSURLComponents componentsWithString:candidate];
        if (![url.scheme.lowercaseString isEqual:@"https"] || !url.host.length || url.user || url.password) return NO;
    }
    return YES;
}

@implementation Host {
    LocalSite *_site;
    UIView<LanternWebView> *_web;
    RemoteSurface *_remote;
    Player *_player;
    NSURL *_start;
    NSUserDefaults *_webDefaults;
#if DEBUG
    NSUInteger _catalogRequests;
    NSString *_navigationManifest;
    NSString *_navigationURL;
    BOOL (^_testExternalOpen)(NSURL *);
#endif
    BOOL _remoteReady;
    NSMutableArray<NSString *> *_earlyArrows;
}

- (NSURL *)updateBackupURL {
    NSURL *cache = [NSFileManager.defaultManager URLsForDirectory:NSCachesDirectory inDomains:NSUserDomainMask].firstObject;
    return [cache URLByAppendingPathComponent:@"lantern-update-backup.json"];
}

- (void)configureWebPreferences:(id<LanternWebConfig>)config {
    NSDictionary *limits = webPreferenceLimits();
    NSDictionary *saved = [_webDefaults dictionaryForKey:WebPreferencesKey] ?: @{};
    NSMutableDictionary *stored = [NSMutableDictionary dictionary];
    for (NSString *key in limits) {
        if ([saved[key] isEqual:@NO]) stored[key] = NSNull.null;
        else if (validWebPreference(key, saved[key], [limits[key] unsignedIntegerValue])) stored[key] = saved[key];
    }
    NSMutableDictionary *fallback = [NSMutableDictionary dictionary];
    NSURL *backupURL = [self updateBackupURL];
    NSNumber *size;
    if ([backupURL getResourceValue:&size forKey:NSURLFileSizeKey error:nil] && size.unsignedLongLongValue < 5 * 1024 * 1024) {
        NSData *file = [NSData dataWithContentsOfURL:backupURL];
        id backup = file ? [NSJSONSerialization JSONObjectWithData:file options:0 error:nil] : nil;
        if ([backup isKindOfClass:NSDictionary.class] && [backup[@"app"] isEqual:@"vortx-web"] &&
            [backup[@"version"] isEqual:@1] && [backup[@"data"] isKindOfClass:NSDictionary.class]) {
            for (NSString *key in limits) {
                id entry = backup[@"data"][key];
                // Handing a stream to another app requires a choice on this TV.
                if (!entry || stored[key] || [key isEqual:DefaultPlayerKey]) continue;
                NSData *json = [NSJSONSerialization dataWithJSONObject:entry options:NSJSONWritingFragmentsAllowed error:nil];
                NSString *raw = [key isEqual:GuidedSetupKey] ? entry : (json ? [[NSString alloc] initWithData:json encoding:NSUTF8StringEncoding] : nil);
                if (validWebPreference(key, raw, [limits[key] unsignedIntegerValue])) fallback[key] = raw;
            }
            if (!_web && !fallback.count && stored.count) {
                [NSFileManager.defaultManager removeItemAtURL:backupURL error:nil];
            }
        }
    }
    NSData *json = [NSJSONSerialization dataWithJSONObject:@{@"keys":limits.allKeys, @"saved":stored, @"fallback":fallback} options:0 error:nil];
    NSString *value = [[NSString alloc] initWithData:json encoding:NSUTF8StringEncoding];
    Class userScript = NSClassFromString(@"WKUserScript");
    if (!value || !userScript) return;
    NSString *source = [NSString stringWithFormat:@"window.lanternTVWebPreferences = %@;", value];
    id script = [(id<LanternUserScript>)[userScript alloc] initWithSource:source injectionTime:0 forMainFrameOnly:YES];
    [config.userContentController removeAllUserScripts];
    [config.userContentController addUserScript:script];
}

- (BOOL)saveWebPreferences:(id)values {
    if (![values isKindOfClass:NSDictionary.class]) return NO;
    NSDictionary *limits = webPreferenceLimits();
    NSMutableDictionary *saved = [[_webDefaults dictionaryForKey:WebPreferencesKey] mutableCopy] ?: [NSMutableDictionary dictionary];
    for (NSString *key in values) {
        id raw = values[key];
        NSNumber *limit = limits[key];
        if (!limit || !validWebPreference(key, raw, limit.unsignedIntegerValue)) return NO;
        saved[key] = raw == NSNull.null ? @NO : raw;
    }
    if (![saved isEqual:[_webDefaults dictionaryForKey:WebPreferencesKey]]) {
        [_webDefaults setObject:saved forKey:WebPreferencesKey];
        [self configureWebPreferences:_web.configuration];
    }
    return YES;
}
- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = UIColor.blackColor;
    for (NSString *path in @[@"/System/Library/Frameworks/WebKit.framework/WebKit",
         @"/System/Library/PrivateFrameworks/WebKit.framework/WebKit", @"/System/Library/StagedFrameworks/Safari/WebKit.framework/WebKit"]) {
        if (NSClassFromString(@"WKWebView") || dlopen(path.UTF8String, RTLD_NOW | RTLD_LOCAL)) break;
    }
    Class webClass = NSClassFromString(@"WKWebView");
    id<LanternWebConfig> config = [NSClassFromString(@"WKWebViewConfiguration") new];
    if (!webClass || !config) { [self error:@"This tvOS version cannot load Lantern’s Fire TV interface."]; return; }
    _webDefaults = NSUserDefaults.standardUserDefaults;
    #if DEBUG
    // Hosted integration tests install synthetic add-ons in a disposable WebKit store.
    NSArray *arguments = NSProcessInfo.processInfo.arguments;
    BOOL navigationTest = [arguments containsObject:@"-LanternUITest"];
    if (NSClassFromString(@"XCTestCase") || navigationTest || [arguments containsObject:@"-LanternSetupTest"]) {
        config.websiteDataStore = [(Class<LanternWebsiteDataStore>)NSClassFromString(@"WKWebsiteDataStore") nonPersistentDataStore];
        _webDefaults = [[NSUserDefaults alloc] initWithSuiteName:[@"org.lanternplayer.tvos.test." stringByAppendingString:NSUUID.UUID.UUIDString]];
        if (navigationTest) {
            _navigationManifest = NSProcessInfo.processInfo.environment[@"LANTERN_UI_MANIFEST"];
            NSMutableDictionary *prefs = [@{GuidedSetupKey:@"dismissed"} mutableCopy];
            if (_navigationManifest) {
                // Generate a non-resolving address for this one test launch.
                NSURLComponents *fixture = [NSURLComponents new];
                fixture.scheme = @"https";
                fixture.host = [NSUUID.UUID.UUIDString stringByAppendingString:@".invalid"];
                fixture.path = @"/manifest.json";
                _navigationURL = fixture.string;
                NSData *data = [NSJSONSerialization dataWithJSONObject:@[_navigationURL] options:0 error:nil];
                prefs[@"vortx.web.addons.v1"] = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
            }
            [_webDefaults setObject:prefs forKey:WebPreferencesKey];
        }
    }
#endif
    [config.userContentController addScriptMessageHandler:self name:@"lantern"];
    [self configureWebPreferences:config];
    _web = (UIView<LanternWebView> *)[(id<LanternWebView>)[webClass alloc] initWithFrame:self.view.bounds configuration:config];
    _web.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    _web.userInteractionEnabled = NO;
    [_web setNavigationDelegate:self];
    [_web setUIDelegate:self];
    [self.view addSubview:_web];
    _remote = [[RemoteSurface alloc] initWithFrame:self.view.bounds];
    _remote.autoresizingMask = _web.autoresizingMask;
    _remote.isAccessibilityElement = YES; _remote.accessibilityIdentifier = @"LanternRemote";
    _remote.accessibilityLabel = @"Opening Lantern";
    __weak Host *weak = self;
    _earlyArrows = [NSMutableArray array];
    _remote.key = ^(NSString *key) { [weak remoteKey:key]; };
    for (NSNumber *dir in @[@1,@2,@4,@8]) {
        UISwipeGestureRecognizer *swipe = [[UISwipeGestureRecognizer alloc] initWithTarget:_remote action:@selector(swipe:)];
        swipe.direction = dir.unsignedIntegerValue;
        swipe.allowedTouchTypes = @[@(UITouchTypeIndirect)];
        [_remote addGestureRecognizer:swipe];
    }
    [self.view addSubview:_remote];
    _player = [[Player alloc] initWithParent:self.view onSleep:^{ [weak js:@"window.lanternAndroidSleepElapsed" argument:NSNull.null]; }];
    _site = [LocalSite new];
    [_site start:^(NSURL *url, NSString *error) {
        if (!url) { [weak error:error]; return; }
        [weak load:url];
    }];
}
- (void)load:(NSURL *)url {
    _start = url;
    _remoteReady = NO;
    [_web loadRequest:[NSURLRequest requestWithURL:url]];
}
- (void)remoteKey:(NSString *)key {
    // Only buffer movement during startup. Never replay a delayed selection.
    if (_remoteReady) [self js:@"window.lanternTVKey" argument:key];
    else if ([key hasPrefix:@"Arrow"] && _earlyArrows.count < 8) [_earlyArrows addObject:key];
}
- (NSArray<id<UIFocusEnvironment>> *)preferredFocusEnvironments { return _remote ? @[_remote] : super.preferredFocusEnvironments; }
- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    [self restoreRemoteFocus];
}
- (void)restoreRemoteFocus {
    if (!_remote.window || self.presentedViewController) return;
    [self setNeedsFocusUpdate];
    [self updateFocusIfNeeded];
    [_remote becomeFirstResponder];
}
- (void)pauseForBackground { [_earlyArrows removeAllObjects]; [_player pause]; }
- (void)js:(NSString *)function argument:(id)value {
    NSData *data = [NSJSONSerialization dataWithJSONObject:@[value ?: NSNull.null] options:0 error:nil];
    NSString *args = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    if (args) [_web evaluateJavaScript:[NSString stringWithFormat:@"%@?.(...%@); void 0", function, args] completionHandler:nil];
}
- (void)error:(NSString *)message {
    UILabel *label = [[UILabel alloc] initWithFrame:CGRectInset(self.view.bounds, 90, 90)];
    label.textColor = UIColor.whiteColor; label.numberOfLines = 0; label.textAlignment = NSTextAlignmentCenter;
    label.text = message; [self.view addSubview:label];
}
- (void)webView:(id)web decidePolicyForNavigationAction:(id<LanternNavigation>)action decisionHandler:(void (^)(NSInteger))handler {
    handler(action.targetFrame.isMainFrame && localPage(action.request.URL) ? 1 : 0);
}
- (void)webViewWebContentProcessDidTerminate:(id)web {
    [_player handle:@"stop" args:@[] reply:^(id value){}];
    if (_start) [self load:_start];
}
- (void)webView:(id)web didFailProvisionalNavigation:(id)nav withError:(NSError *)error {
    if (error.code != NSURLErrorCancelled) [self error:@"Lantern could not open its local interface. Reopen the app to retry."];
}
- (void)presentModal:(UIAlertController *)modal {
    UIViewController *current = self.presentedViewController;
    if (current) {
        [current dismissViewControllerAnimated:YES completion:^{ [self presentViewController:modal animated:YES completion:nil]; }];
    } else {
        [self presentViewController:modal animated:YES completion:nil];
    }
}
- (void)alert:(NSString *)title text:(NSString *)text actions:(NSArray<UIAlertAction *> *)actions {
    UIAlertController *modal = [UIAlertController alertControllerWithTitle:title message:text preferredStyle:UIAlertControllerStyleAlert];
    for (UIAlertAction *action in actions) [modal addAction:action];
    [self presentModal:modal];
}
- (void)edit:(NSString *)title text:(NSString *)value secure:(BOOL)secure reply:(LanternReply)reply {
    UIAlertController *modal = [UIAlertController alertControllerWithTitle:title message:nil preferredStyle:UIAlertControllerStyleAlert];
    [modal addTextFieldWithConfigurationHandler:^(UITextField *field) {
        field.placeholder = title; field.text = value; field.secureTextEntry = secure;
        field.autocapitalizationType = UITextAutocapitalizationTypeNone; field.autocorrectionType = UITextAutocorrectionTypeNo;
    }];
    __weak UIAlertController *weak = modal;
    [modal addAction:[UIAlertAction actionWithTitle:@"Done" style:UIAlertActionStyleDefault handler:^(id action){ reply(weak.textFields.firstObject.text ?: @""); }]];
    [modal addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:^(id action){ reply(NSNull.null); }]];
    [self presentModal:modal];
}
- (void)webView:(id)web runJavaScriptAlertPanelWithMessage:(NSString *)message initiatedByFrame:(id)frame completionHandler:(void (^)(void))done {
    [self alert:@"Lantern" text:message actions:@[[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:^(id a){ done(); }]]];
}
- (void)webView:(id)web runJavaScriptConfirmPanelWithMessage:(NSString *)message initiatedByFrame:(id)frame completionHandler:(void (^)(BOOL))done {
    [self alert:@"Lantern" text:message actions:@[[UIAlertAction actionWithTitle:@"Continue" style:UIAlertActionStyleDefault handler:^(id a){ done(YES); }],
        [UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:^(id a){ done(NO); }]]];
}
- (void)webView:(id)web runJavaScriptTextInputPanelWithPrompt:(NSString *)prompt defaultText:(NSString *)value initiatedByFrame:(id)frame completionHandler:(void (^)(NSString *))done {
    [self edit:prompt text:value secure:NO reply:^(id result){ done(result == NSNull.null ? nil : result); }];
}
- (void)userContentController:(id)controller didReceiveScriptMessage:(id<LanternMessage>)message {
    if (!message.frameInfo.isMainFrame || !localPage(message.frameInfo.request.URL) || !localPage(_web.URL)) return;
    NSDictionary *body = message.body;
    if (![body isKindOfClass:NSDictionary.class] || ![body[@"args"] isKindOfClass:NSArray.class]) return;
    NSString *op = body[@"operation"]; NSArray *args = body[@"args"]; id arg = args.firstObject;
    if ([op isEqual:@"screen"]) {
        _remote.home = [arg[@"home"] boolValue]; _remote.accessibilityLabel = arg[@"focus"]; _remote.accessibilityValue = arg[@"page"];
        if (!_remoteReady && [arg[@"ready"] boolValue]) {
            _remoteReady = YES;
            for (NSString *key in _earlyArrows) [self remoteKey:key];
            [_earlyArrows removeAllObjects];
        }
        return;
    }
    NSNumber *requestID = body[@"id"];
    NSString *page = body[@"pageID"];
    if (![requestID isKindOfClass:NSNumber.class] || ![page isKindOfClass:NSString.class]) return;
    void (^respond)(BOOL,id) = ^(BOOL ok,id value) {
        [self js:@"window.lanternTVReply" argument:@{@"page":page,@"id":requestID,@"ok":@(ok),@"value":value ?: NSNull.null}];
    };
    LanternReply reply = ^(id value){ respond(YES,value); };
    if ([_player handle:op args:args reply:reply]) return;
    if ([op isEqual:@"requestAddon"] || [op isEqual:@"catalogPost"]) {
#if DEBUG
        _catalogRequests++;
        if (_navigationManifest && [arg isEqual:_navigationURL]) {
            reply(_navigationManifest);
            return;
        }
        // Offline tests must never resolve a public fallback or a synthetic host.
        if (_webDefaults != NSUserDefaults.standardUserDefaults && !getenv("LANTERN_LIVE_CATALOGS") &&
            ![arg hasPrefix:@"http://127.0.0.1:"]) {
            respond(NO, @"External catalog disabled in offline tests.");
            return;
        }
#endif
        BOOL post = [op isEqual:@"catalogPost"];
        double timeout = args.count > 1 && [args[1] isKindOfClass:NSNumber.class] ? [args[1] doubleValue]/1000 : 12;
        [Transport fetch:arg post:post ? args[1] : nil timeout:post ? 6.5 : timeout completion:^(NSString *result, NSString *error){
            respond(!error, error ?: result);
        }];
    } else if ([op isEqual:@"saveWebPreferences"]) reply(@([self saveWebPreferences:arg]));
    else if ([op isEqual:@"shouldOfferSetup"]) reply(@YES);
    else if ([op isEqual:@"edit"]) [self edit:arg text:args[1] secure:[args[2] boolValue] reply:reply];
    else if ([op isEqual:@"choose"]) {
        NSMutableArray *actions = [NSMutableArray array];
        [args[1] enumerateObjectsUsingBlock:^(NSString *title, NSUInteger i, BOOL *stop){
            [actions addObject:[UIAlertAction actionWithTitle:title style:UIAlertActionStyleDefault handler:^(id a){ reply(@(i)); }]];
        }];
        [actions addObject:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:^(id a){ reply(nil); }]];
        [self alert:arg text:nil actions:actions];
    } else if ([op isEqual:@"playExternal"]) [self external:arg reply:reply];
    else if ([op isEqual:@"openExternal"]) reply(@NO);
    else if ([op isEqual:@"saveBackup"] || [op isEqual:@"importBackup"]) [self backup:op value:arg reply:reply];
    else respond(NO, @"Unknown tvOS player command.");
}
- (void)external:(NSDictionary *)input reply:(LanternReply)reply {
    if ([input[@"headers"] count]) { reply(@"unsupported-headers"); return; }
    NSString *preferred = input[@"preferred"];
    NSURL *source = [NSURL URLWithString:input[@"url"]];
    if (!source.host || ![@[@"http",@"https"] containsObject:source.scheme]) { reply(@"failed"); return; }
    NSMutableArray *actions = [NSMutableArray array];
    for (NSArray *player in @[@[@"VLC",@"vlc-x-callback://x-callback-url/stream"],@[@"Infuse",@"infuse://x-callback-url/play"]]) {
        if (preferred && ![preferred isEqual:player[0]]) continue;
        NSURLComponents *components = [NSURLComponents componentsWithString:player[1]];
        components.queryItems = @[[NSURLQueryItem queryItemWithName:@"url" value:source.absoluteString]];
        NSURL *url = components.URL;
#if DEBUG
        // Hosted tests must never launch another app.
        if (_webDefaults != NSUserDefaults.standardUserDefaults) {
            reply(preferred && _testExternalOpen && _testExternalOpen(url) ? @"launched" : @"no-player");
            return;
        }
#endif
        if (![UIApplication.sharedApplication canOpenURL:url]) continue;
        void (^open)(UIAlertAction *) = ^(UIAlertAction *action){
            [UIApplication.sharedApplication openURL:url options:@{} completionHandler:^(BOOL opened){ reply(opened ? @"launched" : @"failed"); }];
        };
        if (preferred) { open(nil); return; }
        [actions addObject:[UIAlertAction actionWithTitle:player[0] style:UIAlertActionStyleDefault handler:open]];
    }
    if (!actions.count) { reply(@"no-player"); return; }
    [actions addObject:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:^(id a){reply(@"cancelled");}]];
    [self alert:@"External player" text:nil actions:actions];
}
- (void)backup:(NSString *)op value:(NSString *)backup reply:(LanternReply)reply {
    NSURL *dir = [NSFileManager.defaultManager URLsForDirectory:NSCachesDirectory inDomains:NSUserDomainMask].firstObject;
    NSURL *file = [dir URLByAppendingPathComponent:@"lantern-backup.json"];
    BOOL exporting = [op isEqual:@"saveBackup"];
    if (exporting && [backup lengthOfBytesUsingEncoding:NSUTF8StringEncoding] > 8*1024*1024) { reply(@NO); return; }
    NSMutableArray *actions = [NSMutableArray array];
    if (exporting) {
        [actions addObject:[UIAlertAction actionWithTitle:@"Save a copy on this TV" style:UIAlertActionStyleDefault handler:^(id a){
            reply(@([backup writeToURL:file atomically:YES encoding:NSUTF8StringEncoding error:nil]));
        }]];
    } else if ([NSFileManager.defaultManager fileExistsAtPath:file.path]) {
        [actions addObject:[UIAlertAction actionWithTitle:@"Restore this TV’s copy" style:UIAlertActionStyleDefault handler:^(id a){
            reply([NSString stringWithContentsOfURL:file encoding:NSUTF8StringEncoding error:nil]);
        }]];
    }
    [actions addObject:[UIAlertAction actionWithTitle:exporting ? @"Save to my HTTPS upload link" : @"Open my HTTPS backup link"
        style:UIAlertActionStyleDefault handler:^(id a){
        [self edit:exporting ? @"Private backup destination (HTTPS PUT)" : @"Private backup file (HTTPS)"
              text:@"" secure:YES reply:^(id link){
            if (![link isKindOfClass:NSString.class] || ![[(NSString *)link lowercaseString] hasPrefix:@"https://"]) {
                reply(exporting ? @NO : nil); return;
            }
            if (exporting) [Transport upload:backup to:link completion:^(BOOL success){ reply(@(success)); }];
            else [Transport fetch:link post:nil timeout:15 completion:^(NSString *result, NSString *error){
                reply(result);
                if (error) [self alert:@"Unable to open backup" text:error actions:@[[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]]];
            }];
        }];
    }]];
    if (!exporting) {
        [actions addObject:[UIAlertAction actionWithTitle:@"Paste backup JSON" style:UIAlertActionStyleDefault handler:^(id a){
            [self edit:@"Paste backup JSON using iPhone Remote" text:@"" secure:YES reply:reply];
        }]];
    }
    [actions addObject:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:^(id a){reply(nil);}]];
    [self alert:exporting ? @"Export backup" : @"Import backup"
           text:exporting ? @"A backup can contain private add-on links. Choose a destination you control." : nil actions:actions];
}
@end
