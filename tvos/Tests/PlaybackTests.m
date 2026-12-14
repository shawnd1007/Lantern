#import <XCTest/XCTest.h>
#import <UIKit/UIKit.h>
#import "../Sources/WebRuntime.h"
#import "LanternPlaybackTests-Swift.h"

@protocol LanternTestSnapshot
- (void)takeSnapshotWithConfiguration:(id)config completionHandler:(void (^)(UIImage *, NSError *))completion;
@end

@interface PlaybackTests : XCTestCase
@end
@implementation PlaybackTests {
    UIView<LanternWebView> *_web;
    UIViewController *_host;
    FixtureServer *_server;
    NSString *_base;
    NSString *_saved;
}
- (id)evaluate:(NSString *)script {
    XCTestExpectation *done = [self expectationWithDescription:@"renderer evaluation"];
    __block id result;
    [_web evaluateJavaScript:script completionHandler:^(id value, NSError *error) {
        XCTAssertNil(error, @"%@", script); result = value; [done fulfill];
    }];
    [self waitForExpectations:@[done] timeout:5];
    return result;
}
- (void)until:(NSString *)expression timeout:(double)seconds {
    NSDate *end = [NSDate dateWithTimeIntervalSinceNow:seconds];
    do {
        if ([[self evaluate:expression] boolValue]) return;
        [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.15]];
    } while (end.timeIntervalSinceNow > 0);
    XCTFail(@"Timed out waiting for %@. Screen: %@", expression,
            [self evaluate:@"document.body.innerText.slice(-550)"]);
}
- (void)setUp {
    self.continueAfterFailure = NO;
    for (UIWindowScene *scene in UIApplication.sharedApplication.connectedScenes) {
        UIViewController *host = scene.keyWindow.rootViewController;
        if (host) { _host = host; _web = [host valueForKey:@"web"]; break; }
    }
    XCTAssertNotNil(_web);
    [self until:@"!!window.lantern && !!document.querySelector('#main')" timeout:20];
    XCTAssertFalse([[((id)_web) valueForKeyPath:@"configuration.websiteDataStore.persistent"] boolValue]);
    _saved = [self evaluate:@"JSON.stringify(Object.entries(localStorage))"];
    _server = [FixtureServer new];
    XCTestExpectation *ready = [self expectationWithDescription:@"local media server"];
    [_server start:^(NSString *url){ self->_base = url; [ready fulfill]; }];
    [self waitForExpectations:@[ready] timeout:5];
    XCTAssertNotNil(_base);
}
- (void)tearDown {
    if (_saved) {
        [self evaluate:@"void window.lantern.stop()"];
        [self evaluate:[NSString stringWithFormat:@"localStorage.clear(); for (const [k,v] of %@) localStorage.setItem(k,v); void 0", _saved]];
    }
    [_server stop];
}
- (void)installFixture {
    [self evaluate:@"location.hash='#/addons'"];
    [self until:@"!!document.querySelector('#addon-url')" timeout:8];
    [self evaluate:[NSString stringWithFormat:@"document.querySelector('#addon-url').value='%@/manifest.json';document.querySelector('#addon-form').requestSubmit()", _base]];
    [self until:@"document.querySelector('.addon-list').innerText.includes('Lantern Fixture')" timeout:12];
}
- (void)testStreamingPreferencesRecoverFromEmptyWebStorage {
    NSString *addonKey = @"vortx.web.addons.v1";
    NSString *setupKey = @"lantern.guided.setup.v1";
    NSString *addonValue = @"[\"https://streaming.example.invalid/manifest.json\"]";
    NSUserDefaults *defaults = [_host valueForKey:@"webDefaults"];
    [self evaluate:@"localStorage.setItem('vortx.web.addons.v1',JSON.stringify(['https://streaming.example.invalid/manifest.json']));"
                   "localStorage.setItem('lantern.guided.setup.v1','dismissed');"];
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:5];
    while (![[defaults dictionaryForKey:@"LanternWebPreferences"][setupKey] isEqual:@"dismissed"] &&
           deadline.timeIntervalSinceNow > 0) {
        [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
    }
    XCTAssertEqualObjects([defaults dictionaryForKey:@"LanternWebPreferences"][addonKey], addonValue);
    XCTAssertEqualObjects([defaults dictionaryForKey:@"LanternWebPreferences"][setupKey], @"dismissed");
    // WebKit's indexed property deletion bypasses the bridge's removal method, as a reset would.
    XCTAssertEqualObjects([self evaluate:@"delete localStorage['vortx.web.addons.v1'];"
                                         "delete localStorage['lantern.guided.setup.v1'];"
                                         "localStorage.getItem('vortx.web.addons.v1') === null"], @YES);
    [self evaluate:@"setTimeout(() => location.reload(), 0); void 0"];
    [self until:@"localStorage.getItem('vortx.web.addons.v1')?.includes('streaming.example.invalid') &&"
                 "localStorage.getItem('lantern.guided.setup.v1') === 'dismissed'" timeout:10];
    XCTAssertEqualObjects([self evaluate:@"localStorage.getItem('vortx.web.addons.v1')"], addonValue);
}
// Measure the bundled stylesheet in WebKit without replacing live controls or
// changing the profile's text setting. The fixed container starts at scroll 0.
- (void)checkTVLayout:(NSString *)checks {
    [self until:@"!!document.querySelector('.lantern-android-tv .brandbar .brand') && "
                 "!!document.querySelector('.tabbar [data-nav=services]') && "
                 "!!document.querySelector('link[href*=apple-tv]')?.sheet" timeout:8];
    NSString *script = [NSString stringWithFormat:
        @"(() => {"
         "  const root = document.documentElement, style = root.style;"
         "  const saved = style.getPropertyValue('--text-scale');"
         "  const host = document.createElement('main');"
         "  host.className = 'content';"
         "  host.style.cssText = 'position:fixed;inset:0;overflow:hidden;opacity:0;pointer-events:none';"
         "  host.inert = true;"
         "  document.body.append(host);"
         "  const failures = [];"
         "  try {"
         "    for (const scale of [1, 1.4]) {"
         "      style.setProperty('--text-scale', String(scale));"
         "      const rem = parseFloat(getComputedStyle(root).fontSize);"
         "      const box = el => el.getBoundingClientRect();"
         "      const nav = box(document.querySelector('.brandbar'));"
         "      const check = (ok, msg) => { if (!ok) failures.push(scale + 'x ' + msg); };"
         "      %@"
         "    }"
         "  } finally {"
         "    host.remove();"
         "    if (saved) style.setProperty('--text-scale', saved);"
         "    else style.removeProperty('--text-scale');"
         "  }"
         "  return failures;"
         "})()", checks];
    XCTAssertEqualObjects([self evaluate:script], @[]);
}
- (void)testHomeAndDiscoverHeroBounds {
    [self checkTVLayout:
        @"const hero = '<section class=\"featured\"><div class=\"featured-content\">' +"
         "  '<h2 class=\"featured-title t-hero\">A Long Featured Title That Wraps Across Two Lines</h2>' +"
         "  '<div class=\"featured-meta\">2026 · 2h 10m · Adventure</div>' +"
         "  '<div class=\"featured-actions\"><a class=\"btn-primary\" href=\"#/\">Play</a></div>' +"
         "  '<p class=\"featured-synopsis\">' + 'A long synopsis. '.repeat(20) + '</p></div></section>';"
         "const shortcuts = '<nav class=\"home-browse\">' +"
         "  ['Movies','TV Shows','My Services'].map(t => '<a class=\"chip\">' + t + '</a>').join('') + '</nav>';"
         "let topWithoutTools;"
         "for (const state of ['absent', 'hidden', 'visible']) {"
         "  const tools = state === 'absent' ? '' : '<div class=\"board-tools\"><button class=\"board-unhide\"' +"
         "    (state === 'hidden' ? ' hidden' : '') + '>Show 1 hidden row</button></div>';"
         "  host.innerHTML = '<div class=\"board\">' + shortcuts + tools + hero + '</div>';"
         "  const row = box(host.querySelector('.home-browse'));"
         "  const art = box(host.querySelector('.featured'));"
         "  check(row.height > 0 && row.top >= nav.bottom - 1 && art.top >= row.bottom - 1, 'Home shortcuts ' + state);"
         "  if (state === 'absent') topWithoutTools = art.top;"
         "  if (state === 'hidden') check(Math.abs(art.top - topWithoutTools) < 1, 'Hidden toolbar adds a gap');"
         "  if (state === 'visible') {"
         "    const button = box(host.querySelector('.board-unhide'));"
         "    check(button.height > 0 && art.top >= button.bottom - 1, 'Show hidden rows');"
         "  }"
         "  check(art.height > 0 && Math.abs(art.left) < 1 && Math.abs(art.right - host.clientWidth) < 1,"
         "    'Home full-width artwork ' + state);"
         "}"
         "host.innerHTML = '<div class=\"discover\">' + hero + '</div>';"
         "const title = box(host.querySelector('.featured-title'));"
         "check(title.height > 0 && title.top >= nav.bottom + .5 * rem, 'Discover title under header');"];
}
- (void)testNavigationAndCatalogTypeSwitchFitAtLargerTextSizes {
    [self checkTVLayout:
        @"const brand = box(document.querySelector('.brand'));"
         "const bar = box(document.querySelector('.tabbar'));"
         "const tabs = [...document.querySelectorAll('.tabbar [data-nav]')];"
         "check(brand.right <= bar.left + 1 && bar.right <= innerWidth + 1 && bar.bottom <= nav.bottom + 1,"
         "  'Navigation overlaps brand or extends beyond header');"
         "check(tabs.length === 8 && tabs.every(tab => {"
         "  const r = box(tab);"
         "  return r.width > 0 && r.left >= bar.left - 1 && r.right <= bar.right + 1 &&"
         "    r.top >= bar.top - 1 && r.bottom <= bar.bottom + 1 && tab.scrollWidth <= tab.clientWidth + 1;"
         "}), 'Tabs clipped or overflowing');"
         "host.innerHTML = '<section class=\"discover streaming-directory\"><header class=\"discover-head catalog-heading\">' +"
         "  '<h1 class=\"page-title\">Streaming Services</h1><nav class=\"catalog-view-switch\">' +"
         "  '<a href=\"#/services/movie\" aria-current=\"page\">Movies</a><a href=\"#/services/series\">TV Shows</a>' +"
         "  '</nav></header></section>';"
         "for (const link of host.querySelectorAll('.catalog-view-switch a')) {"
         "  const r = box(link);"
         "  check(r.height >= 2.3 * rem - 1 && r.left >= 0 && r.right <= innerWidth, link.textContent + ' switch');"
         "}"];
}
- (void)testStreamingServiceLabelsFitInsideTVTiles {
    [self checkTVLayout:
        @"const names = ['Netflix', 'HBO Max', 'Apple TV', 'Paramount+ with Showtime',"
         "    'Amazon Prime Video', 'The Criterion Channel', 'Crunchyroll', 'Curiosity Stream',"
         "    'Rakuten Viki', 'BBC iPlayer', 'Paramount+ / CBS', 'Criterion Channel', 'The Roku Channel',"
         "    'Samsung TV Plus', 'Fandango at Home', 'SkyShowtime'];"
         "  host.innerHTML = '<section class=\"discover streaming-directory\"><div class=\"streaming-directory-grid\">' +"
         "    names.map(name => '<a href=\"#/services\" class=\"streaming-directory-card\">' +"
         "      '<span class=\"streaming-directory-logo\">L</span><span>' + name + '</span></a>').join('') + '</div></section>';"
         "  const cards = [...host.querySelectorAll('.streaming-directory-card')];"
         "  check(cards.length === names.length, 'Missing service cards');"
         "  const titleOffset = box(cards[0].lastElementChild).top - box(cards[0]).top;"
         "  for (const card of cards) {"
         "    const [logo, label] = card.children;"
         "    const bounds = box(card);"
         "    const range = document.createRange();"
         "    range.selectNodeContents(label);"
         "    const lines = [...range.getClientRects()];"
         "    const title = box(label);"
         "    check(Math.abs(title.top - bounds.top - titleOffset) < 1, 'Uneven title ' + label.textContent);"
         "    check(lines.length <= 2 && lines.every(rect => Math.abs(rect.left + rect.right - bounds.left - bounds.right) < 3),"
         "      'Unbalanced title ' + label.textContent);"
         "    for (const word of label.textContent.matchAll(/\\S+/g)) {"
         "      range.setStart(label.firstChild, word.index);"
         "      range.setEnd(label.firstChild, word.index + word[0].length);"
         "      check(range.getClientRects().length === 1, 'Split word ' + word[0]);"
         "    }"
         "    check(bounds.width > 0 && bounds.left >= 0 && bounds.right <= innerWidth &&"
         "      box(logo).bottom <= box(label).top && lines.length > 0 && lines.every(rect =>"
         "        rect.left >= bounds.left && rect.right <= bounds.right &&"
         "        rect.top >= bounds.top && rect.bottom <= bounds.bottom), label.textContent);"
         "  }"];
}
- (void)testRemoteMovesBetweenTopTabsAndReturnsFromContent {
    XCTAssertEqualObjects([self evaluate:
        @"(() => {"
         "  const main = document.querySelector('#main');"
         "  const saved = main.innerHTML;"
         "  main.innerHTML = '<button style=\"position:fixed;top:1px;left:1px\">Content</button>';"
         "  const observed = [];"
         "  const press = key => {"
         "    window.lanternTVKey(key);"
         "    const focus = document.querySelectorAll('[data-lantern-focus]');"
         "    observed.push(focus.length === 1 && focus[0] === document.activeElement &&"
         "      parseFloat(getComputedStyle(focus[0]).outlineWidth) >= 4 ? focus[0].dataset.nav : 'no ring');"
         "  };"
         "  const home = document.querySelector('.tabbar [data-nav=home]');"
         "  home.setAttribute('aria-current','page');"
         "  main.querySelector('button').focus();"
         "  press('ArrowUp'); press('ArrowRight'); press('ArrowRight'); press('ArrowRight'); press('ArrowLeft');"
         "  main.innerHTML = saved;"
         "  return observed.join(',');"
         "})()"], @"home,discover,genres,services,genres");
}
- (void)testWatchFallsBackAndPersistsProgress {
    [self installFixture];
    [self evaluate:@"location.hash='#/search/Lantern%20Fixture%20Film'"];
    [self until:@"!!document.querySelector('#search-exact a.poster')" timeout:22];
    [self evaluate:@"document.querySelector('#search-exact a.poster').click()"];
    [self until:@"!!document.querySelector('[data-action=play-best]')" timeout:16];
    [self evaluate:@"const save=document.querySelector('[data-action=toggle-library]'); if(save.getAttribute('aria-pressed')!=='true')save.click();"];
    [self evaluate:@"document.querySelector('[data-action=play-best]').click()"];
    [self until:@"document.querySelector('[data-native-source]')?.textContent === 'Source 2 of 2'" timeout:20];
    [self until:@"(window.lantern.status().then(s=>window.fixtureStatus=s), window.fixtureStatus?.positionMs > 1000)" timeout:22];
    [self until:@"(window.lantern.status().then(s=>window.fixtureStatus=s), window.fixtureStatus.tracks.some(t=>t.type==='sub'))" timeout:12];
    [self evaluate:@"void lantern.track('sub',fixtureStatus.tracks.find(t=>t.type==='sub').id); void lantern.seekTo(12)"];
    [self until:@"(lantern.status().then(s=>window.fixtureStatus=s), fixtureStatus.positionMs>12000 && fixtureStatus.tracks.some(t=>t.type==='sub' && t.selected))" timeout:8];
    [self evaluate:@"lanternAndroidRemote('playpause')"];
    [self until:@"(lantern.status().then(s=>window.fixtureStatus=s),fixtureStatus.paused)" timeout:5];
    [self evaluate:@"document.querySelector('[data-native-action=close]').click()"];
    [self until:@"document.querySelector('#player').classList.contains('hidden')" timeout:5];
    [self evaluate:@"location.hash='#/library'"];
    [self until:@"!!document.querySelector('[data-library-collection=watchlist]')" timeout:6];
    [self evaluate:@"document.querySelector('[data-library-collection=watchlist]').click()"];
    [self until:@"!!document.querySelector('a.library-card[href*=lantern-fixture-film]')" timeout:6];
    [self evaluate:@"document.querySelector('[data-library-collection=history]').click()"];
    [self until:@"!!document.querySelector('a.library-card[href*=lantern-fixture-film]')" timeout:6];
}
- (void)testSelectedSeasonAndEpisode {
    [self installFixture];
    [self evaluate:@"location.hash='#/detail/series/lantern-fixture-series'"];
    [self until:@"!!document.querySelector('[data-action=select-season][data-season=\"2\"]')" timeout:12];
    [self evaluate:@"document.querySelector('[data-action=select-season][data-season=\"2\"]').click(); document.querySelector('[data-action=open-episode]').click()"];
    [self until:@"document.querySelector('#detail-host').innerText.includes('Second season') && !!document.querySelector('[data-action=play-best]')" timeout:12];
    [self evaluate:@"document.querySelector('[data-action=play-best]').click()"];
    [self until:@"(lantern.status().then(s=>window.epStatus=s),window.epStatus?.positionMs>1000)" timeout:20];
    [self evaluate:@"void lantern.seekTo(15)"];
    [self until:@"(lantern.status().then(s=>window.epStatus=s),epStatus.positionMs>17500)" timeout:8];
    [self evaluate:@"document.querySelector('[data-native-action=close]').click()"];
    [self until:@"document.querySelector('#player').classList.contains('hidden')" timeout:5];
    [self evaluate:@"location.hash='#/library'"];
    [self until:@"document.querySelector('.library-grid')?.innerText.includes('S2E1')" timeout:6];
    [self evaluate:@"location.hash='#/detail/series/lantern-fixture-series'"];
    [self until:@"document.querySelector('[data-action=play-episode]')?.innerText.includes('Resume S2E1')" timeout:8];
}
- (void)testPublicCatalogsWhenEnabled {
    XCTSkipUnless(getenv("LANTERN_LIVE_CATALOGS"), @"Set TEST_RUNNER_LANTERN_LIVE_CATALOGS=1 for the network smoke test.");
    [self evaluate:@"document.querySelector('[data-guided-later]')?.click(); location.hash='#/'"];
    [self until:@"!!document.querySelector('[data-service-row] a.poster') && !!document.querySelector('#featured:not([hidden])')" timeout:38];
    [self until:@"[...document.querySelectorAll('[data-service-row] img')].some(i=>i.naturalWidth>0)" timeout:18];
    [self until:@"document.querySelector('.featured-content').getBoundingClientRect().top >= document.querySelector('.brandbar').getBoundingClientRect().bottom - 2" timeout:5];
    [self captureWebView:@"Apple TV Home"];
    [self evaluate:@"location.hash='#/catalog?service=nfx&genre=action&type=movie'"];
    [self until:@"!!document.querySelector('[data-catalog-grid] a.poster')" timeout:30];
    [self until:@"[...document.querySelectorAll('[data-catalog-grid] img')].some(i=>i.naturalWidth>0)" timeout:15];
    [self captureWebView:@"Apple TV Netflix Action"];
    [self evaluate:@"location.hash='#/search/Game%20of%20Thrones'"];
    [self until:@"document.querySelector('#search-exact')?.innerText.includes('Game of Thrones')" timeout:30];
    [self captureWebView:@"Apple TV Search"];
}
- (void)captureWebView:(NSString *)name {
    XCTestExpectation *done = [self expectationWithDescription:@"rendered TV screen"];
    [(id<LanternTestSnapshot>)_web takeSnapshotWithConfiguration:nil completionHandler:^(UIImage *image, NSError *error){
        XCTAssertNil(error);
        if (image) {
            XCTAttachment *shot = [XCTAttachment attachmentWithImage:image];
            shot.name = name; shot.lifetime = XCTAttachmentLifetimeKeepAlways; [self addAttachment:shot];
        }
        [done fulfill];
    }];
    [self waitForExpectations:@[done] timeout:7];
}
- (void)testPublicHTTPSPlaybackWhenEnabled {
    XCTSkipUnless(getenv("LANTERN_LIVE_CATALOGS"), @"Enable live catalog tests to include Apple’s public HTTPS media sample.");
    [self evaluate:@"void lantern.play({url:'https://devstreaming-cdn.apple.com/videos/streaming/examples/bipbop_4x3/bipbop_4x3_variant.m3u8',longForm:true}).then(ok=>window.fixtureAppleHLS=ok)"];
    [self until:@"window.fixtureAppleHLS===true" timeout:19];
    [self until:@"(lantern.status().then(s=>window.fixtureAppleStatus=s),window.fixtureAppleStatus?.positionMs>1200)" timeout:6];
}
- (void)testHLSAndSleepControls {
    [self evaluate:[NSString stringWithFormat:@"void lantern.play({url:'%@/movie.m3u8',longForm:true,start:6}).then(ok=>window.fixtureHLS=ok)", _base]];
    [self until:@"window.fixtureHLS===true" timeout:19];
    [self until:@"(lantern.status().then(s=>window.fixtureHLSStatus=s),window.fixtureHLSStatus?.positionMs>6500)" timeout:6];
    [self evaluate:@"void lantern.sleep({option:15}).then(s=>window.fixtureSleep=s)"];
    [self until:@"window.fixtureSleep?.deadline>Date.now()" timeout:5];
    [self evaluate:@"void lantern.aspectRatio('zoom'); void lantern.volume(37); void lantern.pause(true)"];
    [self until:@"(lantern.status().then(s=>window.fixtureHLSStatus=s),fixtureHLSStatus?.paused && fixtureHLSStatus.volume===37)" timeout:5];
}
@end
