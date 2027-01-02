package org.lanternplayer.android;

import android.annotation.SuppressLint;
import android.app.Activity;
import android.app.UiModeManager;
import android.content.ActivityNotFoundException;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.content.res.Configuration;
import android.graphics.Bitmap;
import android.net.Uri;
import android.os.Bundle;
import android.os.SystemClock;
import android.view.Gravity;
import android.view.KeyEvent;
import android.webkit.ValueCallback;
import android.webkit.WebChromeClient;
import android.webkit.WebMessage;
import android.webkit.WebMessagePort;
import android.webkit.WebResourceRequest;
import android.webkit.WebResourceResponse;
import android.webkit.WebView;
import android.webkit.WebViewClient;
import android.widget.FrameLayout;
import android.widget.TextView;
import android.widget.Toast;
import androidx.media3.common.util.UnstableApi;
import androidx.webkit.WebViewCompat;
import androidx.webkit.WebViewFeature;
import java.io.IOException;
import java.io.OutputStream;
import java.nio.charset.StandardCharsets;
import java.util.Collections;
import java.util.HashMap;
import java.util.Locale;
import java.util.Map;
import java.util.concurrent.ArrayBlockingQueue;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.RejectedExecutionException;
import java.util.concurrent.ThreadPoolExecutor;
import java.util.concurrent.TimeUnit;
import java.util.function.Consumer;
import org.json.JSONArray;
import org.json.JSONException;
import org.json.JSONObject;

@UnstableApi
public final class MainActivity extends Activity {
    private static final String ORIGIN = "https://appassets.androidplatform.net";
    private static final String LEGACY_TV_PAGE = ORIGIN + "/?lantern-tv-port=1";
    private static final String LEGACY_TV_PORT_MESSAGE = "LanternAndroidTvPort";
    private static final String CSP = "default-src 'self'; script-src 'self'; style-src 'self' 'unsafe-inline'; " +
            "img-src 'self' https: data: blob:; connect-src 'self' https:; media-src 'self' https: blob:; " +
            "worker-src 'self' blob:; object-src 'none'; " +
            "base-uri 'none'; form-action 'self'; frame-ancestors 'none'";
    private static final int IMPORT_BACKUP = 101;
    private static final int EXPORT_BACKUP = 102;
    private static final int MAX_BACKUP_CHARS = 8 * 1024 * 1024;

    private final ExecutorService network = Executors.newFixedThreadPool(8);
    private final ExecutorService catalogNetwork = new ThreadPoolExecutor(4, 4, 0, TimeUnit.MILLISECONDS,
            new ArrayBlockingQueue<>(16));
    private final ExternalPlayback externalPlayback = new ExternalPlayback(this);
    private WebView web;
    private MediaPlayback media;
    private ValueCallback<Uri[]> fileSelection;
    private String backupToSave;
    private boolean television;
    private boolean legacyTvBridge;
    private boolean playbackBackPressed;
    private WebMessagePort legacyTvPort;
    private QuickSetup quickSetup;
    private int pageGeneration;

    @SuppressLint({"SetJavaScriptEnabled", "RequiresFeature"}) // Scripts are bundled and messaging is gated below.
    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        quickSetup = new QuickSetup(new QuickSetupStore(getNoBackupFilesDir()), new QuickSetupHttp());
        television = isTelevision();
        boolean webMessages = WebViewFeature.isFeatureSupported(WebViewFeature.WEB_MESSAGE_LISTENER);
        legacyTvBridge = television && !webMessages;
        if (!webMessages && !legacyTvBridge) {
            TextView message = new TextView(this);
            message.setGravity(Gravity.CENTER);
            message.setPadding(32, 32, 32, 32);
            message.setText(R.string.webview_update);
            setContentView(message);
            return;
        }

        FrameLayout root = new FrameLayout(this);
        web = new WebView(this);
        web.getSettings().setJavaScriptEnabled(true);
        web.getSettings().setDomStorageEnabled(true);
        web.getSettings().setAllowFileAccess(false);
        web.getSettings().setAllowContentAccess(false);
        web.getSettings().setMixedContentMode(android.webkit.WebSettings.MIXED_CONTENT_NEVER_ALLOW);
        if (television) {
            // Honor the packaged page's viewport. Lantern's text setting owns the TV type scale.
            web.getSettings().setUseWideViewPort(true);
            web.getSettings().setSupportZoom(false);
            web.getSettings().setTextZoom(100);
        }
        root.addView(web, new FrameLayout.LayoutParams(-1, -1));
        media = new MediaPlayback(this, root, television, this::dispatchRemote,
                () -> evaluate("if (typeof window.lanternAndroidVideoTap === 'function') window.lanternAndroidVideoTap()"),
                () -> evaluate("if (typeof window.lanternAndroidSleepElapsed === 'function') window.lanternAndroidSleepElapsed()"));
        setContentView(root);
        if (television) {
            web.setFocusable(true);
            web.setFocusableInTouchMode(true);
            web.requestFocus();
        }
        web.setWebViewClient(new LocalClient());
        web.setWebChromeClient(new WebChromeClient() {
            @Override
            public boolean onShowFileChooser(WebView view, ValueCallback<Uri[]> callback, FileChooserParams params) {
                if (fileSelection != null) return false;
                Intent open = new Intent(Intent.ACTION_OPEN_DOCUMENT).addCategory(Intent.CATEGORY_OPENABLE)
                        .setType("*/*");
                try {
                    startActivityForResult(open, IMPORT_BACKUP);
                    fileSelection = callback;
                    return true;
                } catch (ActivityNotFoundException unavailable) {
                    return false;
                }
            }
        });
        if (webMessages) {
            WebViewCompat.addWebMessageListener(web, television ? "lanternAndroidTvNative" : "lanternAndroidNative",
                    Collections.singleton(ORIGIN), (view, message, source, mainFrame, reply) -> {
                        if (mainFrame && ORIGIN.equals(source.toString())) {
                            receive(message.getData(), reply::postMessage);
                        }
                    });
        }
        web.loadUrl(legacyTvBridge ? LEGACY_TV_PAGE : ORIGIN + "/");
    }

    private boolean isTelevision() {
        UiModeManager mode = getSystemService(UiModeManager.class);
        PackageManager packages = getPackageManager();
        return (mode != null && mode.getCurrentModeType() == Configuration.UI_MODE_TYPE_TELEVISION)
                || packages.hasSystemFeature(PackageManager.FEATURE_LEANBACK)
                || packages.hasSystemFeature("amazon.hardware.fire_tv");
    }

    private static boolean isLegacyTvPage(String url) {
        if (url == null) return false;
        int hash = url.indexOf('#');
        return LEGACY_TV_PAGE.equals(hash < 0 ? url : url.substring(0, hash));
    }

    /** The framework channel works on TV WebViews that predate AndroidX's WebMessageListener. */
    private void bindLegacyTvPort(WebView view) {
        if (web != view || legacyTvPort != null || !isLegacyTvPage(view.getUrl())) return;
        WebMessagePort[] channel = view.createWebMessageChannel();
        WebMessagePort local = channel[0];
        legacyTvPort = local;
        local.setWebMessageCallback(new WebMessagePort.WebMessageCallback() {
            @Override
            public void onMessage(WebMessagePort port, WebMessage message) {
                if (web != view || legacyTvPort != local || !isLegacyTvPage(view.getUrl())) return;
                receive(message.getData(), response -> {
                    if (legacyTvPort == local) local.postMessage(new WebMessage(response));
                });
            }
        });
        // Transfer the second endpoint to the app's main frame on the synthetic origin only.
        view.postWebMessage(new WebMessage(LEGACY_TV_PORT_MESSAGE, new WebMessagePort[] {channel[1]}), Uri.parse(ORIGIN));
    }

    private void closeLegacyTvPort() {
        if (legacyTvPort == null) return;
        legacyTvPort.close();
        legacyTvPort = null;
    }

    private void receive(String message, Consumer<String> reply) {
        if (message == null || message.length() > MAX_BACKUP_CHARS + 1024 * 1024) return;
        try {
            JSONObject request = new JSONObject(message);
            int id = request.getInt("id");
            JSONArray args = request.getJSONArray("args");
            String operation = request.getString("operation");
            int page = pageGeneration;
            if (operation.equals("play") && args.getJSONObject(0).optString("url").startsWith(NewsService.PLAY)) {
                JSONObject input = args.getJSONObject(0);
                var selection = quickSetup.selection(input.optString("url"), args.optString(1), args.optString(2));
                if (selection == null) send(reply, id, true, false);
                else media.play(input, started -> send(reply, id, true, started), selection);
                return;
            }
            if (operation.equals("play") || operation.equals("playExternal")) {
                quickSetup.preparePlayback(args.optJSONObject(0), args.optString(1), args.optString(2));
            }
            switch (operation) {
                case "retireQuickSetup" -> network.execute(() -> {
                    quickSetup.retire(args.optString(0), args.optString(1));
                    runOnUiThread(() -> { if (page == pageGeneration) send(reply, id, true, true); });
                });
                case "configureQuickSetup" -> {
                    long deadline = System.nanoTime() + TimeUnit.SECONDS.toNanos(50);
                    network.execute(() -> {
                        JSONObject result = quickSetup.configure(args.optJSONObject(0), args.optString(1),
                                args.optString(2), args.optString(3), deadline);
                        runOnUiThread(() -> {
                            if (page == pageGeneration && System.nanoTime() < deadline)
                                send(reply, id, true, result);
                        });
                    });
                }
                case "requestAddon" -> network.execute(() -> {
                    try {
                        String json = quickSetup.request(args.optString(0), args.optInt(1, 12000),
                                args.optString(2), args.optString(3));
                        runOnUiThread(() -> { if (page == pageGeneration) send(reply, id, true, json); });
                    } catch (IOException failure) {
                        runOnUiThread(() -> { if (page == pageGeneration) send(reply, id, false, "The add-on did not return a valid response."); });
                    }
                });
                case "requestServiceCatalog" -> requestServiceCatalog(args.optJSONObject(0), reply, id);
                case "openExternal" -> send(reply, id, true, openExternal(args.optString(0)));
                case "playExternal" -> externalPlayback.open(args.optJSONObject(0), result -> send(reply, id, true, result));
                case "saveBackup" -> send(reply, id, true, chooseBackupDestination(args.getString(0)));
                case "play" -> media.play(args.getJSONObject(0), started -> send(reply, id, true, started));
                default -> {
                    try {
                        send(reply, id, true, media.command(operation, args));
                    } catch (JSONException | IllegalArgumentException invalid) {
                        send(reply, id, false, "The Android player could not complete this action.");
                    }
                }
            }
        } catch (JSONException invalid) {
            // Ignore messages that do not follow the renderer bridge contract.
        }
    }

    private void requestServiceCatalog(JSONObject input, Consumer<String> reply, int id) {
        String failureMessage = "The streaming catalog is unavailable.";
        if (input == null) {
            send(reply, id, false, failureMessage);
            return;
        }
        Locale locale = getResources().getConfiguration().getLocales().get(0);
        long queuedAt = SystemClock.elapsedRealtime();
        try {
            catalogNetwork.execute(() -> {
                try {
                    JSONObject page = ServiceCatalog.fetch(input, locale == null ? Locale.US : locale, queuedAt);
                    runOnUiThread(() -> send(reply, id, true, page));
                } catch (IOException | JSONException unavailable) {
                    runOnUiThread(() -> send(reply, id, false, failureMessage));
                }
            });
        } catch (RejectedExecutionException busy) {
            send(reply, id, false, failureMessage);
        }
    }

    private void send(Consumer<String> reply, int id, boolean ok, Object value) {
        if (web == null) return;
        try {
            JSONObject response = new JSONObject();
            response.put("id", id);
            response.put("ok", ok);
            response.put("value", value == null ? JSONObject.NULL : value);
            reply.accept(response.toString());
        } catch (JSONException | IllegalStateException ignored) {
            // The receiving WebView may have navigated or been destroyed.
        }
    }

    private boolean openExternal(String value) {
        if (television) {
            Toast.makeText(this, R.string.tv_external_link, Toast.LENGTH_SHORT).show();
            return false;
        }
        try {
            String safe = AddonTransport.networkUrl(value, true).toString();
            startActivity(new Intent(Intent.ACTION_VIEW, Uri.parse(safe)).addCategory(Intent.CATEGORY_BROWSABLE));
            return true;
        } catch (ActivityNotFoundException | IOException | SecurityException unavailable) {
            return false;
        }
    }

    private boolean chooseBackupDestination(String backup) {
        if (backupToSave != null || backup.length() > MAX_BACKUP_CHARS) return false;
        Intent create = new Intent(Intent.ACTION_CREATE_DOCUMENT).addCategory(Intent.CATEGORY_OPENABLE)
                .setType("application/json").putExtra(Intent.EXTRA_TITLE, "lantern-backup.json");
        try {
            startActivityForResult(create, EXPORT_BACKUP);
            backupToSave = backup;
            return true;
        } catch (ActivityNotFoundException unavailable) {
            return false;
        }
    }

    @SuppressWarnings("deprecation")
    @Override
    protected void onActivityResult(int request, int result, Intent data) {
        super.onActivityResult(request, result, data);
        Uri uri = result == RESULT_OK && data != null ? data.getData() : null;
        if (request == IMPORT_BACKUP && fileSelection != null) {
            ValueCallback<Uri[]> callback = fileSelection;
            fileSelection = null;
            callback.onReceiveValue(uri != null && "content".equals(uri.getScheme()) ? new Uri[] {uri} : null);
        } else if (request == EXPORT_BACKUP) {
            String backup = backupToSave;
            backupToSave = null;
            if (uri == null || backup == null || !"content".equals(uri.getScheme())) return;
            network.execute(() -> {
                try (OutputStream stream = getContentResolver().openOutputStream(uri, "wt")) {
                    if (stream == null) throw new IOException();
                    stream.write(backup.getBytes(StandardCharsets.UTF_8));
                } catch (IOException | SecurityException failure) {
                    runOnUiThread(() -> Toast.makeText(this, R.string.backup_save_error, Toast.LENGTH_LONG).show());
                }
            });
        }
    }

    private void evaluate(String script) {
        if (web != null) web.evaluateJavascript(script, null);
    }

    private void dispatchRemote(String action) {
        evaluate("if (typeof window.lanternAndroidRemote === 'function') window.lanternAndroidRemote(" +
                JSONObject.quote(action) + ")");
    }

    @Override
    public boolean dispatchKeyEvent(KeyEvent event) {
        if (!television || web == null) return super.dispatchKeyEvent(event);
        if (event.getKeyCode() == KeyEvent.KEYCODE_BACK) {
            // Keep playback Back out of WebView's navigation handling.
            if (event.getAction() == KeyEvent.ACTION_DOWN && event.getRepeatCount() == 0) {
                playbackBackPressed = media != null && media.hasActivePlayer();
            }
            // Older WebViews may deliver a DOM Back key AND navigate history.
            // After the IME has had first refusal, route one command on release.
            if (event.getAction() == KeyEvent.ACTION_UP) {
                boolean playback = playbackBackPressed;
                playbackBackPressed = false;
                if (!event.isCanceled()) {
                    if (playback) dispatchRemote("back");
                    else onBackPressed();
                }
            }
            return true;
        }
        String remoteAction = switch (event.getKeyCode()) {
            case KeyEvent.KEYCODE_MENU -> "menu";
            case KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE -> "playpause";
            case KeyEvent.KEYCODE_MEDIA_PLAY -> "play";
            case KeyEvent.KEYCODE_MEDIA_PAUSE -> "pause";
            case KeyEvent.KEYCODE_MEDIA_REWIND -> "rewind";
            case KeyEvent.KEYCODE_MEDIA_FAST_FORWARD -> "forward";
            case KeyEvent.KEYCODE_MEDIA_NEXT -> "next";
            case KeyEvent.KEYCODE_MEDIA_PREVIOUS -> "previous";
            default -> null;
        };
        if (remoteAction == null) return super.dispatchKeyEvent(event);
        if (event.getAction() == KeyEvent.ACTION_DOWN && event.getRepeatCount() == 0) dispatchRemote(remoteAction);
        return true;
    }

    @SuppressWarnings("deprecation")
    @Override
    public void onBackPressed() {
        if (web == null) { super.onBackPressed(); return; }
        web.evaluateJavascript("typeof window.lanternAndroidBack === 'function' && window.lanternAndroidBack()", handled -> {
            if (web == null || "true".equals(handled)) return;
            if (television && "\"exit\"".equals(handled)) {
                finish();
                return;
            }
            if (web.canGoBack()) web.goBack();
            else super.onBackPressed();
        });
    }

    @Override
    protected void onPause() {
        if (media != null) media.pauseForBackground();
        if (web != null) web.onPause();
        super.onPause();
    }

    @Override
    protected void onResume() {
        super.onResume();
        if (web != null) web.onResume();
    }

    @Override
    protected void onDestroy() {
        pageGeneration++;
        externalPlayback.close();
        network.shutdownNow();
        catalogNetwork.shutdownNow();
        if (media != null) media.release();
        closeLegacyTvPort();
        WebView oldWeb = web;
        web = null;
        if (oldWeb != null) {
            ((FrameLayout) oldWeb.getParent()).removeView(oldWeb);
            oldWeb.destroy();
        }
        super.onDestroy();
    }

    private final class LocalClient extends WebViewClient {
        @Override
        public void onPageStarted(WebView view, String url, Bitmap favicon) {
            pageGeneration++;
            if (legacyTvBridge) closeLegacyTvPort();
        }

        @Override
        public void onPageFinished(WebView view, String url) {
            if (legacyTvBridge && isLegacyTvPage(url)) bindLegacyTvPort(view);
        }

        @Override
        public boolean shouldOverrideUrlLoading(WebView view, WebResourceRequest request) {
            if (!request.isForMainFrame()) return legacyTvBridge && !isLocal(request.getUrl());
            if (isLocal(request.getUrl())) return false;
            if (request.hasGesture()) openExternal(request.getUrl().toString());
            return true;
        }

        @Override
        public WebResourceResponse shouldInterceptRequest(WebView view, WebResourceRequest request) {
            if (!isLocal(request.getUrl())) return null;
            String path = request.getUrl().getPath();
            if (path == null || !path.matches("/[A-Za-z0-9._/-]*") || path.contains("..")) return missing();
            if (path.equals("/")) path = "/index.html";
            String mime = switch (path.substring(path.lastIndexOf('.') + 1)) {
                case "html" -> "text/html";
                case "js" -> "text/javascript";
                case "css" -> "text/css";
                case "svg" -> "image/svg+xml";
                case "png" -> "image/png";
                case "woff2" -> "font/woff2";
                case "ico" -> "image/x-icon";
                case "webp" -> "image/webp";
                case "json" -> "application/json";
                default -> null;
            };
            if (mime == null) return missing();
            try {
                Map<String, String> headers = new HashMap<>();
                headers.put("Content-Security-Policy", CSP + (legacyTvBridge
                        ? "; frame-src 'none'" : "; frame-src https://www.youtube-nocookie.com"));
                headers.put("X-Content-Type-Options", "nosniff");
                headers.put("Referrer-Policy", "no-referrer");
                return new WebResourceResponse(mime, "UTF-8", 200, "OK", headers, getAssets().open("web" + path));
            } catch (IOException absent) {
                return missing();
            }
        }

        private WebResourceResponse missing() {
            return new WebResourceResponse("text/plain", "UTF-8", 404, "Not Found", Collections.emptyMap(), null);
        }

        private boolean isLocal(Uri url) {
            return "https".equals(url.getScheme()) && "appassets.androidplatform.net".equals(url.getEncodedAuthority());
        }
    }
}
