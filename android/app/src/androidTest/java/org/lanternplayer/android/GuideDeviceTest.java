package org.lanternplayer.android;

import static org.junit.Assert.*;

import android.app.Instrumentation;
import android.content.Intent;
import android.webkit.WebView;
import androidx.test.platform.app.InstrumentationRegistry;
import java.lang.reflect.Field;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicReference;
import org.junit.Test;

/** Run on a disposable TV emulator with a local MP4 fixture. See docs/android-releases.md. */
public class GuideDeviceTest {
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
        for (int i = 0; i < 100; i++) {
            if ("true".equals(eval("!!(" + condition + ")"))) return;
            Thread.sleep(100);
        }
        fail("Timed out waiting for " + condition + eval("[location.hash,document.activeElement.outerHTML.slice(0,120),document.title,window.log]"));
    }

    private static Field field(String name) throws Exception {
        Field field = MainActivity.class.getDeclaredField(name);
        field.setAccessible(true);
        return field;
    }

    @Test public void providerErrorUrls() {
        for (String url : new String[]{
                "https://slate.elfhosted.com/v1.5.0/master.m3u8?ticket=test",
                "https://proxy.invalid/path/slate.m3u8?ticket=test",
                "https://proxy.invalid/video?ref=infringing_file",
                "https://proxy.invalid/static/infringing_file.mp4",
                "https://proxy.invalid/static/download_failed.mp4"}) {
            assertTrue(url, MediaPlayback.isErrorClip(android.net.Uri.parse(url)));
        }
        assertFalse(MediaPlayback.isErrorClip(android.net.Uri.parse("https://slate.elfhosted.com.example/movie.mp4")));
        assertFalse(MediaPlayback.isErrorClip(android.net.Uri.parse("https://example.org/movie?title=infringing_file")));
    }

    @Test public void remoteGuide() throws Exception {
        var context = runner.getTargetContext();
        var activity = (MainActivity) runner.startActivitySync(new Intent(context, MainActivity.class)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK));
        try {
            web = (WebView) field("web").get(activity);
            await("window.lantern && document.querySelector('[data-quick-later]')");
            eval("""
                window.requests=[];
                window.log=[];
                window.addEventListener('hashchange',()=>log.push(location.hash));
                window.addEventListener('keydown',e=>{
                  log.push([e.key,document.activeElement.dataset.seat]);
                  if(log.length>12)log.shift();
                },true);
                window.lantern.requestAddon=async url=>{
                  if(url.includes("manifest.json"))return {id:'qa',name:'Guide',version:'1.0.0',
                    types:['series'],resources:['meta','stream'],catalogs:[]};
                  if(url.includes('/meta/'))return {meta:{id:'tt1234567',type:'series',name:'Guide test',
                    description:'Series overview',videos:Array.from({length:240},(_,i)=>({
                    id:'tt1234567:'+Math.floor(i/24)+':'+(i%24+1),season:Math.floor(i/24),episode:i%24+1,
                    title:'Episode '+(i%24+1),overview:'Fixture '+i,released:'2026-01-01',imdbRating:8.5}))}};
                  if(url.includes('/stream/')){
                    requests.push(url);
                    if(url.endsWith(':1:1.json'))await new Promise(r=>setTimeout(r,1500));
                    return {streams:[{name:'720p',url:'http://127.0.0.1:18496/reject'}, {name:'720p',url:'http://127.0.0.1:18496/video.mp4?episode='+url.split('/').pop()}]};
                  }
                  return {};
                };
                document.querySelector('[data-quick-later]').click();
                window.dispatchEvent(new Event('vortx:addons-changed'));
                """);
            Thread.sleep(1000);
            eval("location.hash='#/detail/series/tt1234567'");
            await("document.querySelector('.fg-layout')");
            eval("window.seat=()=>document.activeElement.dataset.seat; window.ep=()=>document.querySelector('[data-seat=episodes]').dataset.ep");
            await("seat()==='0' && ep()==='tt1234567:1:1'");
            // A held Select must not activate Watch after returning from the list.
            press(19,23);
            eval("document.dispatchEvent(new KeyboardEvent('keydown',{key:'Enter',repeat:true,bubbles:true}))");
            await("seat()==='0' && !document.querySelector('#player:not(.hidden)')");
            press(19,20,20,22,21);
            await("seat()==='seasons' && ep()==='tt1234567:0:1'");
            for(int i=0;i<12;i++) press(22);
            await("seat()==='seasons' && ep()==='tt1234567:9:1'");
            press(23);
            for(int i=0;i<30;i++) press(20);
            await("seat()==='episodes' && ep()==='tt1234567:9:24'");
            for(int i=0;i<17;i++) press(19);
            await("ep()==='tt1234567:9:7'");
            Thread.sleep(400);
            await("document.elementFromPoint(innerWidth*.6,innerHeight*.08).closest('.fg-layout')");
            try (var output = context.openFileOutput("guide.png", 0)) {
                runner.getUiAutomation().takeScreenshot().compress(android.graphics.Bitmap.CompressFormat.PNG,100,output);
            }
            for(int i=0;i<20;i++) {
                press(22,21,22,20,21);
                await("seat()==='0' && ep()==='tt1234567:9:1'");
                press(19);
            }
            press(20,20,4);
            await("seat()==='0' && ep()==='tt1234567:9:3'");
            press(22);
            await("seat()==='1'");
            press(20);
            await("seat()==='4'");
            press(23);
            await("seat()==='4' && document.activeElement.innerText.includes('unwatched')");
            press(23);
            await("seat()==='4' && document.activeElement.innerText.includes('Mark watched')");
            press(19,22,23);
            await("document.querySelector('[data-action=play-stream]')");
            press(4);
            await("seat()==='2'");
            press(21,21);
            await("seat()==='0'");
            press(85);
            await("document.querySelector('#player:not(.hidden)')");
            assertEquals("true",eval("requests[requests.length-1].endsWith(':9:3.json')"));
            await("window.lantern.status().then(s=>window.sample=s) && (window.sample||{}).positionMs>0");
            assertEquals("90000",eval("window.sample.durationMs"));
            press(85);
            await("window.lantern.status().then(s=>window.sample=s) && (window.sample||{}).paused");
            press(90);
            await("window.lantern.status().then(s=>window.sample=s) && window.sample.positionMs>5000");
            long before = Long.parseLong(eval("window.sample.positionMs"));
            Thread.sleep(31000);
            press(85);
            await("window.lantern.status().then(s=>window.sample=s) && !window.sample.paused && window.sample.positionMs>" + before);
            assertTrue(Long.parseLong(eval("window.sample.positionMs")) < before + 5000);
            press(85);
            await("window.lantern.status().then(s=>window.sample=s) && window.sample.paused");
            press(89);
            await("window.lantern.status().then(s=>window.sample=s) && window.sample.positionMs<5000");
            press(85);
            await("window.lantern.status().then(s=>window.sample=s) && (window.sample||{}).paused===false");
            press(90);
            await("window.lantern.status().then(s=>window.sample=s) && window.sample.positionMs>9000");
            Thread.sleep(2200);
            press(4);
            await("document.querySelector('#player.hidden, #player.lantern-controls-hidden')");
            if ("true".equals(eval("!!document.querySelector('#player:not(.hidden)')"))) press(4);
            await("seat()==='0' && ep()==='tt1234567:9:3'");
            await("document.querySelector('[data-seat=restart]')");
            press(22);
            await("seat()==='restart'");
            press(23);
            await("document.querySelector('#player:not(.hidden)')");
            eval("window.sample=null");
            await("window.lantern.status().then(s=>window.sample=s) && (window.sample||{}).positionMs>0");
            assertTrue(Long.parseLong(eval("window.sample.positionMs")) < 5000);
            press(4);
            await("document.querySelector('#player.hidden, #player.lantern-controls-hidden')");
            if ("true".equals(eval("!!document.querySelector('#player:not(.hidden)')"))) press(4);
            await("seat()==='0' && ep()==='tt1234567:9:3'");
            if ("true".equals(eval("!!document.querySelector('[data-seat=restart]')"))) press(22);
            press(22,22,20,23);
            await("seat()==='0' && ep()==='tt1234567:9:4'");
            press(4);
            await("!document.querySelector('#detail-host.active')");
        } finally { runner.runOnMainSync(activity::finish); }
    }

    private void press(int... keys) {
        for (int key : keys) runner.sendKeyDownUpSync(key);
    }
}
