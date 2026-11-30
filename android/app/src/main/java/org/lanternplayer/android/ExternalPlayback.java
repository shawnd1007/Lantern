package org.lanternplayer.android;

import android.app.Activity;
import android.app.AlertDialog;
import android.content.ActivityNotFoundException;
import android.content.ComponentName;
import android.content.Intent;
import android.content.pm.ActivityInfo;
import android.content.pm.PackageManager;
import android.content.pm.ResolveInfo;
import android.net.Uri;
import android.view.WindowManager;
import java.io.IOException;
import java.util.HashSet;
import java.util.LinkedHashMap;
import java.util.Map;
import java.util.Set;
import java.util.function.Consumer;
import org.json.JSONObject;

final class ExternalPlayback {
    private final Activity activity;
    private AlertDialog chooser;

    ExternalPlayback(Activity activity) {
        this.activity = activity;
    }

    void open(JSONObject input, Consumer<String> completed) {
        if (chooser != null) {
            completed.accept("cancelled");
            return;
        }
        if (input == null || activity.isFinishing() || activity.isDestroyed()) {
            completed.accept("failed");
            return;
        }

        Object headers = input.opt("headers");
        if (headers != null && headers != JSONObject.NULL
                && (!(headers instanceof JSONObject hints) || hints.length() > 0)) {
            // ACTION_VIEW has no interoperable way to carry a stream's required request headers.
            completed.accept("unsupported-headers");
            return;
        }

        try {
            Uri uri = Uri.parse(AddonTransport.networkUrl(input.optString("url"), false).toString());
            Intent playback = new Intent(Intent.ACTION_VIEW).setDataAndType(uri, "video/*");
            String title = input.optString("title").trim();
            if (!title.isEmpty() && title.length() <= 256) playback.putExtra(Intent.EXTRA_TITLE, title);
            Map<ComponentName, CharSequence> players = findPlayers(playback, uri.getScheme());
            if (players.isEmpty()) {
                completed.accept("no-player");
            } else if (players.size() == 1) {
                completed.accept(start(playback, players.keySet().iterator().next()));
            } else {
                choose(playback, players, completed);
            }
        } catch (IOException | SecurityException | WindowManager.BadTokenException unavailable) {
            completed.accept("failed");
        }
    }

    private Map<ComponentName, CharSequence> findPlayers(Intent playback, String scheme) {
        PackageManager packages = activity.getPackageManager();
        Uri webProbe = new Uri.Builder().scheme(scheme).authority("lantern.invalid").path("/").build();
        Intent webLink = new Intent(Intent.ACTION_VIEW, webProbe).addCategory(Intent.CATEGORY_BROWSABLE);
        Set<String> browsers = new HashSet<>();
        for (ResolveInfo match : packages.queryIntentActivities(webLink, PackageManager.MATCH_DEFAULT_ONLY)) {
            if (match.activityInfo != null) browsers.add(match.activityInfo.packageName);
        }

        Map<ComponentName, CharSequence> players = new LinkedHashMap<>();
        Set<String> foundPackages = new HashSet<>();
        for (ResolveInfo match : packages.queryIntentActivities(playback, PackageManager.MATCH_DEFAULT_ONLY)) {
            ActivityInfo info = match.activityInfo;
            if (info == null || !info.exported || activity.getPackageName().equals(info.packageName)
                    || browsers.contains(info.packageName)
                    || (info.permission != null && activity.checkSelfPermission(info.permission) != PackageManager.PERMISSION_GRANTED)
                    || !foundPackages.add(info.packageName)) continue;
            ComponentName target = new ComponentName(info.packageName, info.name);
            CharSequence label = info.applicationInfo.loadLabel(packages);
            players.put(target, label == null || label.length() == 0 ? info.packageName : label);
        }
        return players;
    }

    private void choose(Intent playback, Map<ComponentName, CharSequence> players, Consumer<String> completed) {
        ComponentName[] targets = players.keySet().toArray(new ComponentName[0]);
        CharSequence[] labels = players.values().toArray(new CharSequence[0]);
        AlertDialog dialog = new AlertDialog.Builder(activity)
                .setTitle(R.string.external_player_title)
                .setItems(labels, (selected, index) -> {
                    chooser = null;
                    completed.accept(start(playback, targets[index]));
                })
                .setNegativeButton(android.R.string.cancel, null)
                .create();
        dialog.setOnDismissListener(dismissed -> {
            if (chooser != dialog) return;
            chooser = null;
            completed.accept("cancelled");
        });
        dialog.show();
        chooser = dialog;
        dialog.getListView().requestFocus();
        dialog.getListView().setSelection(0);
    }

    private String start(Intent playback, ComponentName target) {
        try {
            activity.startActivity(new Intent(playback).setComponent(target).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK));
            return "launched";
        } catch (ActivityNotFoundException | SecurityException unavailable) {
            return "failed";
        }
    }

    void close() {
        if (chooser != null) chooser.dismiss();
    }
}
