package org.lanternplayer.android;

import android.annotation.SuppressLint;
import android.app.Activity;
import android.content.ActivityNotFoundException;
import android.content.Intent;
import android.net.Uri;
import android.os.Bundle;
import android.view.Gravity;
import android.webkit.ValueCallback;
import android.webkit.WebChromeClient;
import android.webkit.WebResourceRequest;
import android.webkit.WebResourceResponse;
import android.webkit.WebView;
import android.webkit.WebViewClient;
import android.widget.FrameLayout;
import android.widget.TextView;
import android.widget.Toast;
import androidx.media3.common.util.UnstableApi;
import androidx.webkit.JavaScriptReplyProxy;
import androidx.webkit.WebViewCompat;
import androidx.webkit.WebViewFeature;
import java.io.IOException;
import java.io.OutputStream;
import java.nio.charset.StandardCharsets;
import java.util.Collections;
import java.util.HashMap;
import java.util.Map;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import org.json.JSONArray;
import org.json.JSONException;
import org.json.JSONObject;

@UnstableApi
public final class MainActivity extends Activity {
    private static final String ORIGIN = "https://appassets.androidplatform.net";
    private static final String CSP = "default-src 'self'; script-src 'self'; style-src 'self' 'unsafe-inline'; " +
            "img-src 'self' https: data: blob:; connect-src 'self' https:; media-src 'self' https: blob:; " +
            "frame-src https://www.youtube-nocookie.com; worker-src 'self' blob:; object-src 'none'; " +
            "base-uri 'none'; form-action 'self'; frame-ancestors 'none'";
    private static final int IMPORT_BACKUP = 101;
    private static final int EXPORT_BACKUP = 102;
    private static final int MAX_BACKUP_CHARS = 8 * 1024 * 1024;

    private final ExecutorService network = Executors.newFixedThreadPool(8);
    private WebView web;
    private MediaPlayback media;
    private ValueCallback<Uri[]> fileSelection;
    private String backupToSave;

    @SuppressLint({"SetJavaScriptEnabled", "RequiresFeature"}) // Scripts are bundled and messaging is gated below.
    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        if (!WebViewFeature.isFeatureSupported(WebViewFeature.WEB_MESSAGE_LISTENER)) {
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
        root.addView(web, new FrameLayout.LayoutParams(-1, -1));
        media = new MediaPlayback(this, root, () -> evaluate("window.lanternAndroidVideoTap?.()"),
                () -> evaluate("window.lanternAndroidSleepElapsed?.()"));
        setContentView(root);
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
        WebViewCompat.addWebMessageListener(web, "lanternAndroidNative", Collections.singleton(ORIGIN),
                (view, message, source, mainFrame, reply) -> {
                    if (mainFrame && ORIGIN.equals(source.toString())) receive(message.getData(), reply);
                });
        web.loadUrl(ORIGIN + "/");
    }

    private void receive(String message, JavaScriptReplyProxy reply) {
        if (message == null || message.length() > MAX_BACKUP_CHARS + 1024 * 1024) return;
        try {
            JSONObject request = new JSONObject(message);
            int id = request.getInt("id");
            JSONArray args = request.getJSONArray("args");
            String operation = request.getString("operation");
            switch (operation) {
                case "requestAddon" -> network.execute(() -> {
                    try {
                        String json = AddonTransport.fetch(args.optString(0), args.optInt(1, 12000));
                        runOnUiThread(() -> send(reply, id, true, json));
                    } catch (IOException failure) {
                        runOnUiThread(() -> send(reply, id, false, "The add-on did not return a valid response."));
                    }
                });
                case "openExternal" -> send(reply, id, true, openExternal(args.optString(0)));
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

    @SuppressLint("RequiresFeature") // A reply proxy is available only from the feature-gated listener.
    private void send(JavaScriptReplyProxy reply, int id, boolean ok, Object value) {
        if (web == null) return;
        try {
            JSONObject response = new JSONObject();
            response.put("id", id);
            response.put("ok", ok);
            response.put("value", value == null ? JSONObject.NULL : value);
            reply.postMessage(response.toString());
        } catch (JSONException | IllegalStateException ignored) {
            // The receiving WebView may have navigated or been destroyed.
        }
    }

    private boolean openExternal(String value) {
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

    @SuppressWarnings("deprecation")
    @Override
    public void onBackPressed() {
        if (web == null) { super.onBackPressed(); return; }
        web.evaluateJavascript("window.lanternAndroidBack?.() ?? false", handled -> {
            if (web == null || "true".equals(handled)) return;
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
        network.shutdownNow();
        if (media != null) media.release();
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
        public boolean shouldOverrideUrlLoading(WebView view, WebResourceRequest request) {
            if (!request.isForMainFrame() || isLocal(request.getUrl())) return false;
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
                headers.put("Content-Security-Policy", CSP);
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
