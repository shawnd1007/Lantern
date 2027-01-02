package org.lanternplayer.android;

import static org.junit.Assert.*;

import android.app.Instrumentation;
import android.content.Intent;
import android.webkit.WebView;
import androidx.test.platform.app.InstrumentationRegistry;
import java.io.IOException;
import java.lang.reflect.Field;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicInteger;
import java.util.concurrent.atomic.AtomicReference;
import org.json.JSONArray;
import org.json.JSONObject;
import org.junit.Test;

/** Only run on an empty, disposable emulator. No live provider or account is needed. */
public class QuickSetupDeviceTest {
    private final Instrumentation runner = InstrumentationRegistry.getInstrumentation();
    private WebView web;

    private String eval(String script) throws Exception {
        CountDownLatch done = new CountDownLatch(1);
        AtomicReference<String> result = new AtomicReference<>();
        runner.runOnMainSync(() -> web.evaluateJavascript(script, value -> {
            result.set(value);
            done.countDown();
        }));
        assertTrue(done.await(6, TimeUnit.SECONDS));
        return result.get();
    }

    private void await(String condition) throws Exception {
        for (int i = 0; i < 250; i++) {
            if ("true".equals(eval("!!(" + condition + ")"))) return;
            Thread.sleep(100);
        }
        fail("Timed out waiting for " + condition);
    }

    private static Field field(String name) throws Exception {
        Field field = MainActivity.class.getDeclaredField(name);
        field.setAccessible(true);
        return field;
    }

    @Test public void connectThroughWebViewAndKeystore() throws Exception {
        var context = runner.getTargetContext();
        var activity = (MainActivity) runner.startActivitySync(new Intent(context, MainActivity.class)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK));
        try {
            web = (WebView) field("web").get(activity);
            AtomicInteger posts = new AtomicInteger();
            String key = QuickSetup.randomToken();
            QuickSetup.Network mock = (url, bearer, post, deadline) -> {
                if (url.startsWith("https://api.real-debrid.com/")) {
                    if (!key.equals(bearer)) throw new IOException();
                    return new QuickSetup.Response(200, new JSONObject().put("type", "premium").put("premium", 100));
                }
                if (post != null) {
                    posts.incrementAndGet();
                    return new QuickSetup.Response(201, new JSONObject().put("success", true).put("data", new JSONObject()
                            .put("uuid", java.util.UUID.randomUUID().toString()).put("encryptedPassword", "fixture/password")));
                }
                String id = url.contains("torrentio") ? "torrentio" : "aiostreams";
                return new QuickSetup.Response(200, new JSONObject().put("id", "org." + id).put("name", id)
                        .put("types", new JSONArray().put("movie")).put("resources", new JSONArray().put("stream")));
            };
            // Replace only the provider transport. Use the actual Android Keystore and app bridge.
            NewsService news = new NewsService() {
                @Override void check(JSONObject account, long deadline) throws IOException {
                    if (!"fixture-user".equals(account.optString("user")) || !"fixture-password".equals(account.optString("password"))
                            || !"fixture-key".equals(account.optString("apiKey"))) throw new IOException();
                }
            };
            field("quickSetup").set(activity, new QuickSetup(new QuickSetupStore(context.getNoBackupFilesDir()), mock, news));
            await("document.querySelector('#quick-key')");
            for (int i = 0; i < 2; i++) {
                eval("document.querySelector('#quick-key').value='" + key + "';" +
                        "document.querySelector('[data-quick-consent]').checked=true;" +
                        "document.querySelector('[data-quick-setup] button').click()");
                await("document.querySelectorAll('.quick-ready').length===2 && !document.querySelector('.quick-results').hidden");
                assertEquals("true", eval("document.querySelector('#quick-key').value===''"));
                assertFalse(eval("JSON.stringify(localStorage)").contains(key));
            }
            assertEquals(1, posts.get());
            eval("document.querySelector('[data-provider=usenet]').click()");
            await("document.querySelector('#news-0') && !document.querySelector('[data-news]').hidden");
            eval("document.querySelector('#news-0').value='fixture-user';" +
                    "document.querySelector('#news-1').value='fixture-password';" +
                    "document.querySelector('#quick-key').value='fixture-key';" +
                    "document.querySelector('[data-quick-consent]').checked=true;" +
                    "document.querySelector('[data-quick-setup] button').click()");
            await("document.querySelector('.quick-ready') && document.querySelector('.quick-ready').textContent.includes('Usenet') && !document.querySelector('.quick-results').hidden");
            assertFalse(eval("JSON.stringify(localStorage)").contains("fixture-"));
            assertEquals("true", eval("Array.from(document.querySelectorAll('[data-quick-setup] .search-input')).every(x=>!x.value)"));
            eval("document.querySelector('[data-quick-finish]').click()");
            await("document.querySelector('.home-browse')");
            field("quickSetup").set(activity, new QuickSetup(new QuickSetupStore(context.getNoBackupFilesDir()), mock));
            eval("window.oldPage=true;location.reload()");
            await("!window.oldPage && document.querySelector('.home-browse')");
            eval("location.hash='#/addons'");
            await("document.querySelectorAll('[data-action=remove-addon]').length===3");
            assertEquals(1, posts.get());

            // Optional generated, local-only playback fixtures served through adb reverse.
            if ("true".equals(InstrumentationRegistry.getArguments().getString("localMedia"))) {
                for (String name : new String[]{"test.mp4", "test.m3u8"}) {
                    eval("window.qaPlaying=false;lantern.play({url:'http://127.0.0.1:18127/" + name +
                            "',start:3,title:'Fixture'}).then(function(ok){window.qaPlaying=ok})");
                    await("window.qaPlaying");
                    eval("window.qaTimer=setInterval(function(){lantern.status().then(function(s){window.qaPosition=s.positionMs})},200)");
                    await("window.qaPosition>4000");
                    eval("clearInterval(window.qaTimer);window.qaPosition=0;lantern.stop()");
                }
            }
        } finally { runner.runOnMainSync(activity::finish); }
    }
}
