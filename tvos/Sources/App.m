#import "Host.h"
#import <AVFoundation/AVFoundation.h>

@interface LanternScene : UIResponder <UIWindowSceneDelegate>
@property(nonatomic,strong) UIWindow *window;
@end
@implementation LanternScene
- (void)scene:(UIScene *)scene willConnectToSession:(UISceneSession *)session options:(UISceneConnectionOptions *)options {
    self.window = [[UIWindow alloc] initWithWindowScene:(UIWindowScene *)scene];
    self.window.rootViewController = [Host new];
    [self.window makeKeyAndVisible];
}
- (void)sceneWillResignActive:(UIScene *)scene { [(Host *)self.window.rootViewController pauseForBackground]; }
- (void)sceneDidBecomeActive:(UIScene *)scene { [(Host *)self.window.rootViewController restoreRemoteFocus]; }
@end

@interface LanternApp : UIResponder <UIApplicationDelegate>
@end
@implementation LanternApp
- (BOOL)application:(UIApplication *)app didFinishLaunchingWithOptions:(NSDictionary *)options {
    [AVAudioSession.sharedInstance setCategory:AVAudioSessionCategoryPlayback error:nil];
    return YES;
}
@end
int main(int argc, char *argv[]) {
    @autoreleasepool { return UIApplicationMain(argc, argv, nil, NSStringFromClass(LanternApp.class)); }
}
