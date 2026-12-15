// tvOS does not publish WebKit headers. These declarations describe the runtime surface used
// by the sideloaded target. No SDK files or system frameworks are modified.
#import <UIKit/UIKit.h>
@protocol LanternScripts
- (void)addScriptMessageHandler:(id)handler name:(NSString *)name;
- (void)addUserScript:(id)script;
- (void)removeAllUserScripts;
@end
@protocol LanternUserScript
- (instancetype)initWithSource:(NSString *)source injectionTime:(NSInteger)time forMainFrameOnly:(BOOL)mainFrameOnly;
@end
@protocol LanternWebsiteDataStore
+ (id)nonPersistentDataStore;
@end
@protocol LanternWebConfig
@property(nonatomic,strong) id websiteDataStore;
@property(nonatomic,readonly) id<LanternScripts> userContentController;
@end
@protocol LanternWebView
@property(nonatomic,readonly) id<LanternWebConfig> configuration;
- (instancetype)initWithFrame:(CGRect)rect configuration:(id)configuration;
- (void)loadRequest:(NSURLRequest *)request;
- (void)evaluateJavaScript:(NSString *)script completionHandler:(void (^)(id,NSError *))completion;
- (NSURL *)URL;
- (void)setNavigationDelegate:(id)delegate;
- (void)setUIDelegate:(id)delegate;
@end
@protocol LanternFrame
- (BOOL)isMainFrame;
- (NSURLRequest *)request;
@end
@protocol LanternMessage
- (id<LanternFrame>)frameInfo;
- (id)body;
@end
@protocol LanternNavigation
- (NSURLRequest *)request;
- (id<LanternFrame>)targetFrame;
@end
