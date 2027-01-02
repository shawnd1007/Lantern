package org.lanternplayer.android;

import android.app.Activity;
import android.content.Context;
import android.media.MediaMetadata;
import android.media.session.MediaSession;
import android.media.session.PlaybackState;
import android.net.Uri;
import android.os.Handler;
import android.os.Looper;
import android.os.SystemClock;
import android.util.AttributeSet;
import android.view.Gravity;
import android.view.View;
import android.view.ViewGroup;
import android.view.WindowManager;
import android.widget.FrameLayout;
import androidx.media3.common.AudioAttributes;
import androidx.media3.common.C;
import androidx.media3.common.Format;
import androidx.media3.common.MediaItem;
import androidx.media3.common.MimeTypes;
import androidx.media3.common.PlaybackException;
import androidx.media3.common.Player;
import androidx.media3.common.TrackGroup;
import androidx.media3.common.TrackSelectionOverride;
import androidx.media3.common.TrackSelectionParameters;
import androidx.media3.common.Tracks;
import androidx.media3.common.util.UnstableApi;
import androidx.media3.datasource.DataSource;
import androidx.media3.datasource.DataSpec;
import androidx.media3.datasource.TransferListener;
import androidx.media3.datasource.DefaultDataSource;
import androidx.media3.datasource.DefaultHttpDataSource;
import androidx.media3.datasource.ResolvingDataSource;
import androidx.media3.exoplayer.ExoPlayer;
import androidx.media3.exoplayer.DefaultRenderersFactory;
import androidx.media3.exoplayer.DefaultLoadControl;
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory;
import androidx.media3.ui.AspectRatioFrameLayout;
import androidx.media3.ui.PlayerView;
import androidx.media3.ui.SubtitleView;
import java.io.IOException;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.Future;
import java.util.function.Consumer;
import java.util.regex.Pattern;
import org.json.JSONArray;
import org.json.JSONException;
import org.json.JSONObject;

@UnstableApi
final class MediaPlayback {
    static int tvBufferBytes(long heapBytes) {
        long heapMiB = heapBytes / (1024 * 1024);
        return (int) Math.min(96, Math.max(48, heapMiB / 3)) * 1024 * 1024;
    }

    private record Track(Tracks.Group group, int index) {}
    private record SubtitleAttachment(MediaItem originalItem, TrackSelectionParameters originalSelection,
                                      Tracks originalTracks) {}

    private static final class PendingSubtitles {
        final MediaItem.SubtitleConfiguration[] tracks;
        final List<Future<?>> jobs = new ArrayList<>();
        int remaining;

        PendingSubtitles(int count) {
            tracks = new MediaItem.SubtitleConfiguration[count];
            remaining = count;
        }
    }

    private enum PictureMode {
        FIT(AspectRatioFrameLayout.RESIZE_MODE_FIT, 0),
        ZOOM(AspectRatioFrameLayout.RESIZE_MODE_ZOOM, 0),
        STRETCH(AspectRatioFrameLayout.RESIZE_MODE_FILL, 0),
        WIDESCREEN(AspectRatioFrameLayout.RESIZE_MODE_FIT, 16f / 9),
        STANDARD(AspectRatioFrameLayout.RESIZE_MODE_FIT, 4f / 3);

        final int resizeMode;
        final float forcedAspect;

        PictureMode(int resizeMode, float forcedAspect) {
            this.resizeMode = resizeMode;
            this.forcedAspect = forcedAspect;
        }
    }

    public static final class PictureView extends PlayerView {
        private final AspectRatioFrameLayout contentFrame;
        private PictureMode mode = PictureMode.FIT;
        private float sourceAspect;

        public PictureView(Context context, AttributeSet attrs) {
            super(context, attrs);
            contentFrame = findViewById(androidx.media3.ui.R.id.exo_content_frame);
        }

        @Override
        protected void onContentAspectRatioChanged(AspectRatioFrameLayout frame, float aspect) {
            sourceAspect = aspect;
            super.onContentAspectRatioChanged(frame, displayAspect());
        }

        private float displayAspect() {
            return mode == null || mode.forcedAspect == 0 ? sourceAspect : mode.forcedAspect;
        }

        private void setPictureMode(PictureMode next) {
            if (mode == next) return;
            mode = next;
            setResizeMode(mode.resizeMode);
            super.onContentAspectRatioChanged(contentFrame, displayAspect());

            SubtitleView subtitles = getSubtitleView();
            if (subtitles == null) return;
            // Zoom can measure the content frame taller than the visible video viewport.
            ViewGroup target = mode == PictureMode.ZOOM ? this : contentFrame;
            ViewGroup parent = (ViewGroup) subtitles.getParent();
            if (target != parent) {
                parent.removeView(subtitles);
                target.addView(subtitles, new FrameLayout.LayoutParams(
                        ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT));
            }
        }
    }

    private static final long START_TIMEOUT_MS = 20000;
    private static final int SUBTITLE_LOAD_BUDGET_MS = 5000;
    private static final Pattern ERROR_CLIP = Pattern.compile(
            "/static/(?:401|403|429|500|content_proxy_limit_reached|download_failed|downloading|infringing_file|no_matching_file|" +
                    "payment_required|store_limit_exceeded|unavailable_for_legal_reasons)\\.mp4$", Pattern.CASE_INSENSITIVE);
    private final Activity activity;
    private final FrameLayout root;
    private final boolean television;
    private final PictureView surface;
    private final MediaSession tvSession;
    private final Handler main = new Handler(Looper.getMainLooper());
    private final Runnable sleepElapsed;
    private final Runnable sleepTask = this::finishForSleep;
    private final Runnable startTimeout = () -> failed();
    private final ExecutorService subtitleNetwork = Executors.newFixedThreadPool(4);
    private ExoPlayer player;
    private StreamRate rate;
    private int stalls, dropped, underruns;
    private double lastStallRate;
    private MediaItem item;
    private PendingSubtitles pendingSubtitles;
    private SubtitleAttachment subtitleAttachment;
    private SubtitleSelection subtitleSelection;
    private Consumer<Boolean> startResult;
    private boolean failed;
    private boolean fullscreen;
    private float volume = 1;
    private String sleepOption = "off";
    private long sleepDeadline;

    MediaPlayback(Activity activity, FrameLayout root, boolean television, Consumer<String> remote,
                  Runnable videoTap, Runnable sleepElapsed) {
        this.activity = activity;
        this.root = root;
        this.television = television;
        this.sleepElapsed = sleepElapsed;
        surface = (PictureView) activity.getLayoutInflater().inflate(R.layout.lantern_video, root, false);
        surface.setVisibility(View.INVISIBLE);
        surface.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO_HIDE_DESCENDANTS);
        surface.setOnClickListener(view -> videoTap.run());
        if (television) {
            // Keep the remote on the browser's player controls while the video view is visible.
            surface.setFocusable(false);
            surface.setDescendantFocusability(ViewGroup.FOCUS_BLOCK_DESCENDANTS);
            tvSession = new MediaSession(activity, "LanternPlayer");
            tvSession.setCallback(new MediaSession.Callback() {
                @Override public void onPlay() { remote.accept("play"); }
                @Override public void onPause() { remote.accept("pause"); }
                @Override public void onRewind() { remote.accept("rewind"); }
                @Override public void onFastForward() { remote.accept("forward"); }
            });
        } else {
            tvSession = null;
        }
        root.addView(surface, paramsFor(0, 0, 1, 1));
    }

    private NewsDataSource.Session news;

    void play(JSONObject input, Consumer<Boolean> result) { play(input, result, null); }

    void play(JSONObject input, Consumer<Boolean> result, QuickSetup.NewsSelection selection) {
        stop(true);
        try {
            NewsDataSource.Session active = selection == null ? null : new NewsDataSource.Session(selection);
            news = active;
            Uri uri = active != null ? Uri.parse("lantern-news://video") : Uri.parse(AddonTransport.networkUrl(input.getString("url"), false).toString());
            if (isErrorClip(uri)) { result.accept(false); return; }
            DefaultHttpDataSource.Factory http = new DefaultHttpDataSource.Factory()
                    .setUserAgent("Lantern Player Android")
                    .setConnectTimeoutMs(10000)
                    .setReadTimeoutMs(10000);
            if ("https".equalsIgnoreCase(uri.getScheme())) {
                http.setDefaultRequestProperties(playbackHeaders(input.optJSONObject("headers")));
            }
            StreamRate meter = television ? new StreamRate(SystemClock.elapsedRealtime()) : null;
            rate = meter;
            stalls = dropped = underruns = 0;
            DefaultDataSource.Factory mediaData = new DefaultDataSource.Factory(activity, () -> new CheckedSource(http.createDataSource(), meter, active));
            ResolvingDataSource.Factory networkAndSubtitles = new ResolvingDataSource.Factory(mediaData, data -> {
                if (active != null && uri.equals(data.uri)) return data;
                String scheme = data.uri.getScheme();
                if ("https".equalsIgnoreCase(scheme) || "http".equalsIgnoreCase(scheme) || "data".equals(scheme)) return data;
                throw new IOException("Unsupported media URL scheme");
            });
            ExoPlayer.Builder engine = new ExoPlayer.Builder(activity)
                    .setMediaSourceFactory(new DefaultMediaSourceFactory(networkAndSubtitles));
            if (television) {
                // Some TV firmware advertises a decoder that cannot initialize for this profile.
                engine.setRenderersFactory(new DefaultRenderersFactory(activity).setEnableDecoderFallback(true));
                // Keep the byte limit effective on high-bitrate streams and small Fire TV heaps.
                engine.setLoadControl(new DefaultLoadControl.Builder()
                        .setBufferDurationsMs(60000, 90000, 3000, 10000)
                        .setTargetBufferBytes(tvBufferBytes(Runtime.getRuntime().maxMemory())).build());
            }
            player = engine.build();
            player.setAudioAttributes(AudioAttributes.DEFAULT, true);
            player.setHandleAudioBecomingNoisy(true);
            subtitleSelection = new SubtitleSelection(input.optString("subtitlesMode", "forced"),
                    input.optString("subtitleLang", "en"));
            player.setTrackSelectionParameters(player.getTrackSelectionParameters().buildUpon()
                    .setPreferredAudioLanguages("en", "eng").setTrackTypeDisabled(C.TRACK_TYPE_TEXT, true).build());
            player.setVolume(volume);
            surface.setVisibility(View.VISIBLE);
            surface.setPlayer(player);
            setSubtitleScale(input.optDouble("subtitleScale", 1));
            startResult = result;
            ExoPlayer session = player;
            if (television) session.addAnalyticsListener(new androidx.media3.exoplayer.analytics.AnalyticsListener() {
                @Override public void onDroppedVideoFrames(EventTime time, int count, long elapsedMs) {
                    if (player == session) dropped += count;
                }
                @Override public void onAudioUnderrun(EventTime time, int size, long durationMs, long sinceFeedMs) {
                    if (player == session) underruns++;
                }
            });
            if (tvSession != null) {
                tvSession.setMetadata(new MediaMetadata.Builder()
                        .putString(MediaMetadata.METADATA_KEY_TITLE, input.optString("title"))
                        .build());
            }
            boolean live = input.optBoolean("live");
            boolean longForm = input.optBoolean("longForm");
            player.addListener(new Player.Listener() {
                private boolean triedHls;
                private final PauseRecovery recovery = new PauseRecovery();
                private boolean resumedReady;
                private final Runnable stalled = () -> {
                    if (player != session || failed || !session.getPlayWhenReady() ||
                            session.getPlaybackState() != Player.STATE_BUFFERING) return;
                    switch (recovery.stalled(SystemClock.elapsedRealtime(), input.optBoolean("hasFallback"))) {
                        case REOPEN -> setItem(session.getCurrentPosition());
                        case ADVANCE -> failed();
                        case WAIT -> { }
                    }
                };

                @Override
                public void onTracksChanged(Tracks tracks) {
                    if (player == session && !failed && subtitleSelection != null) applySubtitlePreference(tracks);
                }

                @Override
                public void onPlaybackStateChanged(int state) {
                    if (player != session || failed) return;
                    main.removeCallbacks(stalled);
                    if (state == Player.STATE_BUFFERING && resumedReady && session.getPlayWhenReady()) {
                        if (meter != null) {
                            stalls++;
                            lastStallRate = meter.mbps(SystemClock.elapsedRealtime());
                        }
                        main.postDelayed(stalled, 8000);
                    }
                    if (state == Player.STATE_READY) {
                        resumedReady = true;
                        subtitleAttachment = null;
                        long duration = session.getDuration();
                        if (startResult != null && duration > 0 && duration < 30000 &&
                                (longForm && !session.isCurrentMediaItemLive() || live && item.localConfiguration.mimeType == null)) {
                            failed();
                            return;
                        }
                        settleStart(true);
                    }
                    if (state == Player.STATE_ENDED && live) { failed(); return; }
                    refreshTvSession();
                    if (state == Player.STATE_ENDED && "end".equals(sleepOption)) {
                        // Give the renderer's status poll time to save the final position.
                        main.postDelayed(sleepTask, 800);
                    }
                }

                @Override
                public void onPlayWhenReadyChanged(boolean playWhenReady, int reason) {
                    if (player != session || failed) return;
                    long now = SystemClock.elapsedRealtime();
                    if (!playWhenReady) {
                        main.removeCallbacks(stalled);
                        recovery.pause(now);
                    } else if (startResult == null && session.getPlaybackState() != Player.STATE_ENDED &&
                            recovery.resume(now, !live && !session.isCurrentMediaItemLive() &&
                                    session.isCurrentMediaItemSeekable())) {
                        resumedReady = false;
                        setItem(live || session.isCurrentMediaItemLive() ? C.TIME_UNSET : session.getCurrentPosition());
                    }
                    refreshTvSession();
                }

                @Override
                public void onPositionDiscontinuity(Player.PositionInfo oldPosition, Player.PositionInfo newPosition, int reason) {
                    if (player == session) {
                        if (reason == Player.DISCONTINUITY_REASON_SEEK) {
                            resumedReady = false;
                            main.removeCallbacks(stalled);
                        }
                        refreshTvSession();
                    }
                }

                @Override
                public void onPlayerError(PlaybackException error) {
                    if (player != session) return;
                    if (subtitleAttachment != null) {
                        // A subtitle-source merge can fail independently of a playable video.
                        item = subtitleAttachment.originalItem;
                        player.setTrackSelectionParameters(subtitleAttachment.originalSelection);
                        subtitleAttachment = null;
                        setItem(session.getCurrentPosition());
                        return;
                    }
                    if (!failed && startResult == null &&
                            ((error.errorCode >= PlaybackException.ERROR_CODE_IO_UNSPECIFIED &&
                              error.errorCode <= PlaybackException.ERROR_CODE_IO_READ_POSITION_OUT_OF_RANGE) ||
                             error.errorCode == PlaybackException.ERROR_CODE_BEHIND_LIVE_WINDOW ||
                             error.errorCode == PlaybackException.ERROR_CODE_TIMEOUT)) {
                        if (!session.getPlayWhenReady() && recovery.deferWhilePaused()) return;
                        if (recovery.takeRetry(SystemClock.elapsedRealtime())) {
                            setItem(live || session.isCurrentMediaItemLive() ? C.TIME_UNSET : session.getCurrentPosition());
                            return;
                        }
                    }
                    if (active == null && startResult != null && !triedHls && item.localConfiguration.mimeType == null &&
                            error.errorCode == PlaybackException.ERROR_CODE_PARSING_CONTAINER_UNSUPPORTED) {
                        triedHls = true;
                        item = item.buildUpon().setMimeType(MimeTypes.APPLICATION_M3U8).build();
                        setItem(milliseconds(input.optDouble("start", 0)));
                        return;
                    }
                    failed();
                }
            });
            MediaItem.Builder builder = new MediaItem.Builder().setUri(uri);
            String path = uri.getPath();
            if (path != null && path.toLowerCase(Locale.ROOT).endsWith(".m3u8")) {
                builder.setMimeType(MimeTypes.APPLICATION_M3U8);
            }
            item = builder.build();
            main.postDelayed(startTimeout, active == null ? START_TIMEOUT_MS : 60000);
            setItem(milliseconds(input.optDouble("start", 0)));
            player.play();
        } catch (IOException | JSONException | IllegalArgumentException invalid) {
            boolean pending = startResult != null;
            stop(true);
            if (!pending) result.accept(false);
        }
    }

    private void setItem(long position) {
        player.setMediaItem(item, position > 0 ? position : C.TIME_UNSET);
        player.prepare();
    }

    static boolean isErrorClip(Uri uri) {
        if (uri == null) return false;
        if ("slate.elfhosted.com".equalsIgnoreCase(uri.getHost())) return true;
        String path = uri.getPath();
        if (path != null && (ERROR_CLIP.matcher(path).find() || path.endsWith("/slate.m3u8"))) return true;
        if (!uri.isHierarchical() || uri.getEncodedQuery() == null) return false;
        for (String key : new String[]{"ref", "error", "code", "error_code"}) {
            if ("infringing_file".equalsIgnoreCase(uri.getQueryParameter(key))) return true;
        }
        return false;
    }

    // A valid video response can be a provider error. Check the final URL before
    // Media3 reads the first frame, even for live playlists and long-lived loads.
    private static final class CheckedSource implements DataSource {
        private DataSource source;
        private final DataSource network;
        private final NewsDataSource.Session session;
        private final StreamRate meter;
        CheckedSource(DataSource source, StreamRate meter, NewsDataSource.Session session) {
            this.network = this.source = source;
            this.meter = meter;
            this.session = session;
        }

        @Override public long open(DataSpec spec) throws IOException {
            // Never interpret an external subtitle request as an NZB read.
            source = session != null && "lantern-news".equals(spec.uri.getScheme())
                    ? new NewsDataSource(session) : network;
            rejectClip(spec.uri);
            long length = source.open(spec);
            rejectClip(source.getUri());
            return length;
        }

        private static void rejectClip(Uri uri) throws IOException {
            if (isErrorClip(uri)) throw new java.io.FileNotFoundException("Provider returned an error video");
        }

        @Override public void addTransferListener(TransferListener listener) { source.addTransferListener(listener); }
        @Override public int read(byte[] data, int offset, int length) throws IOException {
            int count = source.read(data, offset, length);
            if (meter != null && count > 0) meter.add(SystemClock.elapsedRealtime(), count);
            return count;
        }
        @Override public Uri getUri() { return source.getUri(); }
        @Override public Map<String, java.util.List<String>> getResponseHeaders() { return source.getResponseHeaders(); }
        @Override public void close() throws IOException { source.close(); }
    }

    private static Map<String, String> playbackHeaders(JSONObject hints) {
        Map<String, String> headers = new HashMap<>();
        if (hints == null) return headers;
        for (var names = hints.keys(); names.hasNext(); ) {
            String name = names.next();
            String canonical = switch (name.toLowerCase(Locale.ROOT)) {
                case "referer" -> "Referer";
                case "origin" -> "Origin";
                case "user-agent" -> "User-Agent";
                default -> null;
            };
            Object value = hints.opt(name);
            if (canonical != null && value instanceof String header && header.length() <= 4096 &&
                    header.chars().allMatch(c -> c >= 32 && c < 127)) {
                headers.put(canonical, header);
            }
        }
        return headers;
    }

    Object command(String operation, JSONArray args) throws JSONException {
        switch (operation) {
            case "shouldOfferSetup": return true;
            case "layoutVideo": return layout(args.getJSONObject(0));
            case "aspectRatio": return setAspect(args.optString(0));
            case "status": return status();
            case "sleep": return setSleep(args.getJSONObject(0).optString("option"));
            case "fullscreen": fullscreen(args.optBoolean(0)); break;
            case "stop": stop(args.optBoolean(0)); break;
            case "pause": if (player != null) player.setPlayWhenReady(!args.optBoolean(0)); break;
            case "seekTo": seek(milliseconds(args.optDouble(0, 0))); break;
            case "seek": if (player != null) seek(player.getCurrentPosition() + milliseconds(args.optDouble(0, 0))); break;
            case "volume":
                volume = (float) (Math.max(0, Math.min(args.optDouble(0, 100), 100)) / 100);
                if (player != null) player.setVolume(volume);
                break;
            case "subtitles": updateSubtitles(args.getJSONArray(0)); break;
            case "subtitleScale": return setSubtitleScale(args.optDouble(0, 1));
            case "track": selectTrack(args.optString(0), args.optInt(1, -1)); break;
            default: throw new IllegalArgumentException("Unknown Android player action");
        }
        return null;
    }

    boolean setAspect(String choice) {
        PictureMode mode = switch (choice) {
            case "fit" -> PictureMode.FIT;
            case "zoom" -> PictureMode.ZOOM;
            case "stretch" -> PictureMode.STRETCH;
            case "16:9" -> PictureMode.WIDESCREEN;
            case "4:3" -> PictureMode.STANDARD;
            default -> null;
        };
        if (mode == null) return false;
        surface.setPictureMode(mode);
        return true;
    }

    private boolean layout(JSONObject rectangle) {
        int left, top, right, bottom;
        if (television) {
            double viewportWidth = rectangle.optDouble("viewportWidth", 0);
            double viewportHeight = rectangle.optDouble("viewportHeight", 0);
            int width = root.getWidth();
            int height = root.getHeight();
            if (viewportWidth <= 0 || viewportHeight <= 0 || width <= 0 || height <= 0) return false;
            // The WebView fills root. Map its CSS viewport onto those native bounds even if
            // WebView's reported density and the TV compositor's dimensions disagree.
            left = tvEdge(rectangle.optDouble("left", 0), viewportWidth, width);
            top = tvEdge(rectangle.optDouble("top", 0), viewportHeight, height);
            right = tvEdge(rectangle.optDouble("right", 0), viewportWidth, width);
            bottom = tvEdge(rectangle.optDouble("bottom", 0), viewportHeight, height);
        } else {
            double scale = Math.max(0.1, Math.min(rectangle.optDouble("scale", 1), 10));
            left = (int) Math.round(rectangle.optDouble("left", 0) * scale);
            top = (int) Math.round(rectangle.optDouble("top", 0) * scale);
            right = (int) Math.round(rectangle.optDouble("right", 0) * scale);
            bottom = (int) Math.round(rectangle.optDouble("bottom", 0) * scale);
        }
        if (right <= left || bottom <= top) return false;
        FrameLayout.LayoutParams params = (FrameLayout.LayoutParams) surface.getLayoutParams();
        if (params.leftMargin != left || params.topMargin != top ||
                params.width != right - left || params.height != bottom - top) {
            surface.setLayoutParams(paramsFor(left, top, right - left, bottom - top));
        }
        return true;
    }

    private static int tvEdge(double cssEdge, double viewportSize, int nativeSize) {
        return (int) Math.round(Math.max(0, Math.min(cssEdge / viewportSize, 1)) * nativeSize);
    }

    private FrameLayout.LayoutParams paramsFor(int left, int top, int width, int height) {
        FrameLayout.LayoutParams params = new FrameLayout.LayoutParams(width, height, Gravity.TOP | Gravity.START);
        params.leftMargin = left;
        params.topMargin = top;
        return params;
    }

    private JSONObject status() throws JSONException {
        JSONObject state = new JSONObject();
        boolean ended = player != null && player.getPlaybackState() == Player.STATE_ENDED;
        state.put("state", failed ? "failed" : player == null || ended && !"end".equals(sleepOption) ? "idle" : "playing");
        state.put("fullscreen", fullscreen);
        state.put("sleep", sleepStatus());
        state.put("volume", Math.round(volume * 100));
        if (player == null) return state;
        if (television && rate != null) {
            JSONObject stats = new JSONObject()
                    .put("mbps", rate.mbps(SystemClock.elapsedRealtime()))
                    .put("bufferMs", player.getTotalBufferedDuration())
                    .put("stalls", stalls).put("dropped", dropped).put("underruns", underruns);
            if (stalls > 0) stats.put("lastMbps", lastStallRate);
            Format video = player.getVideoFormat(), audio = player.getAudioFormat();
            if (video != null) {
                stats.put("video", video.sampleMimeType);
                if (video.height > 0) stats.put("height", video.height);
                if (video.averageBitrate > 0) stats.put("videoMbps", video.averageBitrate / 1000000.0);
            }
            if (audio != null) stats.put("audio", audio.sampleMimeType);
            state.put("streamStats", stats);
        }
        state.put("paused", !player.getPlayWhenReady());
        state.put("positionMs", Math.max(0, player.getCurrentPosition()));
        state.put("durationMs", Math.max(0, player.getDuration()));
        state.put("seekable", player.isCurrentMediaItemSeekable());
        if (ended) state.put("reason", "eof");
        JSONArray tracks = new JSONArray();
        List<Track> available = tracks();
        for (int id = 0; id < available.size(); id++) {
            Track track = available.get(id);
            Format format = track.group.getTrackFormat(track.index);
            JSONObject info = new JSONObject().put("id", id).put("selected", track.group.isTrackSelected(track.index))
                    .put("type", track.group.getType() == C.TRACK_TYPE_AUDIO ? "audio" : "sub")
                    .put("title", format.label == null ? "" : format.label)
                    .put("lang", format.language == null ? "" : format.language);
            if (track.group.getType() == C.TRACK_TYPE_TEXT && SubtitleSelection.isForced(format.label,
                    (format.selectionFlags & C.SELECTION_FLAG_FORCED) != 0)) info.put("forced", true);
            tracks.put(info);
        }
        return state.put("tracks", tracks);
    }

    private List<Track> tracks() {
        List<Track> tracks = new ArrayList<>();
        for (Tracks.Group group : player.getCurrentTracks().getGroups()) {
            if (group.getType() != C.TRACK_TYPE_AUDIO && group.getType() != C.TRACK_TYPE_TEXT) continue;
            for (int i = 0; i < group.length; i++) {
                if (group.isTrackSupported(i)) tracks.add(new Track(group, i));
            }
        }
        return tracks;
    }

    private void applySubtitlePreference(Tracks tracks) {
        // Media3 announces embedded tracks first, then announces the merged set
        // if sidecars arrive. Keep the first equally ranked track in source order.
        int best = 0;
        Track chosen = null;
        for (Tracks.Group group : tracks.getGroups()) {
            if (group.getType() != C.TRACK_TYPE_TEXT) continue;
            for (int i = 0; i < group.length; i++) {
                if (!group.isTrackSupported(i)) continue;
                Format format = group.getTrackFormat(i);
                if ((format.roleFlags & C.ROLE_FLAG_COMMENTARY) != 0) continue;
                int score = subtitleSelection.score(format.language, format.label,
                        (format.selectionFlags & C.SELECTION_FLAG_FORCED) != 0,
                        (format.roleFlags & (C.ROLE_FLAG_CAPTION | C.ROLE_FLAG_DESCRIBES_MUSIC_AND_SOUND)) != 0);
                if (score > best) {
                    best = score;
                    chosen = new Track(group, i);
                }
            }
        }
        setSubtitleTrack(chosen);
    }

    private void setSubtitleTrack(Track chosen) {
        TrackSelectionParameters current = player.getTrackSelectionParameters();
        // Changing selection triggers another onTracksChanged callback.
        if (chosen == null) {
            if (current.disabledTrackTypes.contains(C.TRACK_TYPE_TEXT)) return;
            player.setTrackSelectionParameters(current.buildUpon().clearOverridesOfType(C.TRACK_TYPE_TEXT)
                    .setTrackTypeDisabled(C.TRACK_TYPE_TEXT, true).build());
        } else {
            TrackGroup group = chosen.group.getMediaTrackGroup();
            TrackSelectionOverride override = new TrackSelectionOverride(group, chosen.index);
            if (!current.disabledTrackTypes.contains(C.TRACK_TYPE_TEXT) && override.equals(current.overrides.get(group))) return;
            player.setTrackSelectionParameters(current.buildUpon().setTrackTypeDisabled(C.TRACK_TYPE_TEXT, false)
                    .setOverrideForType(override).build());
        }
    }

    private void chooseSubtitleManually(Track track) {
        // Includes Off. Neither a late sidecar nor an audio switch can take over
        // after the viewer has made a choice for this source.
        subtitleSelection = null;
        if (subtitleAttachment != null) {
            // If a merge fails during buffering, restore the latest choice on the
            // original video. A failed sidecar itself cannot be restored.
            TrackSelectionParameters.Builder fallback = subtitleAttachment.originalSelection.buildUpon()
                    .clearOverridesOfType(C.TRACK_TYPE_TEXT).setTrackTypeDisabled(C.TRACK_TYPE_TEXT, true);
            if (track != null) {
                for (Tracks.Group group : subtitleAttachment.originalTracks.getGroups()) {
                    if (group.getType() != C.TRACK_TYPE_TEXT || track.index >= group.length) continue;
                    TrackGroup original = group.getMediaTrackGroup();
                    if (!("0:" + original.id).equals(track.group.getMediaTrackGroup().id)) continue;
                    fallback.setTrackTypeDisabled(C.TRACK_TYPE_TEXT, false)
                            .setOverrideForType(new TrackSelectionOverride(original, track.index));
                    break;
                }
            }
            subtitleAttachment = new SubtitleAttachment(subtitleAttachment.originalItem, fallback.build(),
                    subtitleAttachment.originalTracks);
        }
        setSubtitleTrack(track);
    }

    private void selectTrack(String type, int index) {
        if (player == null) return;
        int trackType = "audio".equals(type) ? C.TRACK_TYPE_AUDIO : C.TRACK_TYPE_TEXT;
        if (index == -1 && trackType == C.TRACK_TYPE_TEXT) {
            chooseSubtitleManually(null);
            return;
        }
        List<Track> tracks = tracks();
        if (index < 0 || index >= tracks.size()) return;
        Track track = tracks.get(index);
        if (track.group.getType() != trackType) return;
        if (trackType == C.TRACK_TYPE_TEXT) chooseSubtitleManually(track);
        else player.setTrackSelectionParameters(player.getTrackSelectionParameters().buildUpon()
                    .setTrackTypeDisabled(trackType, false)
                    .setOverrideForType(new TrackSelectionOverride(track.group.getMediaTrackGroup(), track.index)).build());
    }

    private void updateSubtitles(JSONArray tracks) {
        cancelSubtitleLoads();
        if (player == null || failed || player.getPlaybackState() == Player.STATE_ENDED) return;
        int count = Math.min(tracks.length(), 16);
        if (count == 0) return;
        PendingSubtitles pending = new PendingSubtitles(count);
        pendingSubtitles = pending;
        long deadline = SystemClock.elapsedRealtime() + SUBTITLE_LOAD_BUDGET_MS;
        for (int i = 0; i < count; i++) {
            int index = i;
            JSONObject track = tracks.optJSONObject(index);
            pending.jobs.add(subtitleNetwork.submit(() -> {
                int remaining = (int) (deadline - SystemClock.elapsedRealtime());
                MediaItem.SubtitleConfiguration loaded = track == null || remaining < 500 ? null : SubtitleFiles.load(track, remaining);
                if (!Thread.currentThread().isInterrupted()) main.post(() -> completeSubtitle(pending, index, loaded));
            }));
        }
    }

    private void completeSubtitle(PendingSubtitles pending, int index, MediaItem.SubtitleConfiguration loaded) {
        if (pendingSubtitles != pending) return;
        pending.tracks[index] = loaded;
        if (--pending.remaining != 0) return;
        pendingSubtitles = null;
        if (player == null || failed || player.getPlaybackState() == Player.STATE_ENDED ||
                !player.isCurrentMediaItemSeekable()) return;
        List<MediaItem.SubtitleConfiguration> subtitles = new ArrayList<>();
        for (MediaItem.SubtitleConfiguration track : pending.tracks) {
            if (track != null) subtitles.add(track);
        }
        if (subtitles.isEmpty()) return;
        TrackSelectionParameters selection = player.getTrackSelectionParameters();
        subtitleAttachment = new SubtitleAttachment(item, selection, player.getCurrentTracks());
        if (!selection.overrides.isEmpty()) {
            TrackSelectionParameters.Builder merged = selection.buildUpon();
            for (TrackSelectionOverride override : selection.overrides.values()) {
                // Media3 prefixes the original video's group and format IDs with its merge index (0).
                TrackGroup original = override.mediaTrackGroup;
                Format[] formats = new Format[original.length];
                for (int i = 0; i < formats.length; i++) {
                    Format format = original.getFormat(i);
                    formats[i] = format.buildUpon().setId("0:" + (format.id == null ? "" : format.id)).build();
                }
                merged.setOverrideForType(new TrackSelectionOverride(new TrackGroup("0:" + original.id, formats),
                        override.trackIndices));
            }
            player.setTrackSelectionParameters(merged.build());
        }
        item = item.buildUpon().setSubtitleConfigurations(subtitles).build();
        setItem(player.getCurrentPosition());
    }

    private void cancelSubtitleLoads() {
        PendingSubtitles pending = pendingSubtitles;
        pendingSubtitles = null;
        if (pending != null) {
            for (Future<?> job : pending.jobs) job.cancel(true);
        }
    }

    private boolean setSubtitleScale(double value) {
        SubtitleView subtitleView = surface.getSubtitleView();
        if (subtitleView == null) return false;
        subtitleView.setFractionalTextSize((float) (0.0533 * Math.max(0.5, Math.min(value, 2.5))));
        return true;
    }

    private JSONObject sleepStatus() throws JSONException {
        JSONObject state = new JSONObject();
        if ("off".equals(sleepOption) || "end".equals(sleepOption)) state.put("option", sleepOption);
        else state.put("option", Integer.parseInt(sleepOption));
        if (sleepDeadline > 0) state.put("deadline", sleepDeadline);
        return state;
    }

    private JSONObject setSleep(String option) throws JSONException {
        main.removeCallbacks(sleepTask);
        sleepDeadline = 0;
        sleepOption = switch (option) {
            case "15", "30", "60", "90", "120", "end" -> option;
            default -> "off";
        };
        if (!"off".equals(sleepOption) && !"end".equals(sleepOption)) {
            long delay = Integer.parseInt(sleepOption) * 60000L;
            sleepDeadline = System.currentTimeMillis() + delay;
            main.postDelayed(sleepTask, delay);
        }
        return sleepStatus();
    }

    private void finishForSleep() {
        sleepElapsed.run();
        activity.finish();
    }

    private void seek(long position) {
        if (player != null && player.isCurrentMediaItemSeekable()) {
            player.seekTo(Math.max(0, Math.min(position, player.getDuration())));
        }
    }

    private static long milliseconds(double seconds) {
        return Double.isFinite(seconds) ? Math.round(seconds * 1000) : 0;
    }

    private void settleStart(boolean success) {
        main.removeCallbacks(startTimeout);
        if (startResult == null) return;
        Consumer<Boolean> callback = startResult;
        startResult = null;
        if (success) activity.getWindow().addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
        callback.accept(success);
    }

    private void closeNews() {
        if (news != null) news.close();
        news = null;
    }

    private void failed() {
        closeNews();
        failed = true;
        surface.setVisibility(View.INVISIBLE);
        activity.getWindow().clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
        refreshTvSession();
        settleStart(false);
    }

    private void refreshTvSession() {
        if (tvSession == null) return;
        ExoPlayer current = player;
        if (current == null || failed || current.getPlaybackState() == Player.STATE_IDLE
                || current.getPlaybackState() == Player.STATE_ENDED) {
            tvSession.setActive(false);
            activity.getWindow().clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
            return;
        }
        boolean playing = current.getPlayWhenReady();
        int state = !playing ? PlaybackState.STATE_PAUSED
                : current.getPlaybackState() == Player.STATE_BUFFERING ? PlaybackState.STATE_BUFFERING
                : PlaybackState.STATE_PLAYING;
        long actions = PlaybackState.ACTION_PLAY | PlaybackState.ACTION_PAUSE | PlaybackState.ACTION_PLAY_PAUSE;
        if (current.isCurrentMediaItemSeekable()) {
            actions |= PlaybackState.ACTION_REWIND | PlaybackState.ACTION_FAST_FORWARD;
        }
        tvSession.setPlaybackState(new PlaybackState.Builder().setActions(actions)
                .setState(state, current.getCurrentPosition(), state == PlaybackState.STATE_PLAYING ? 1 : 0)
                .build());
        tvSession.setActive(true);
        if (playing) activity.getWindow().addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
        else activity.getWindow().clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
    }

    @SuppressWarnings("deprecation")
    private void fullscreen(boolean enabled) {
        fullscreen = enabled;
        activity.getWindow().getDecorView().setSystemUiVisibility(enabled ? View.SYSTEM_UI_FLAG_FULLSCREEN |
                View.SYSTEM_UI_FLAG_HIDE_NAVIGATION | View.SYSTEM_UI_FLAG_IMMERSIVE_STICKY : 0);
    }

    void pauseForBackground() {
        if (player != null) player.pause();
    }

    private void stop(boolean keepSettings) {
        closeNews();
        cancelSubtitleLoads();
        subtitleAttachment = null;
        subtitleSelection = null;
        settleStart(false);
        if (player != null) {
            ExoPlayer previous = player;
            player = null;
            surface.setPlayer(null);
            previous.release();
        }
        item = null;
        failed = false;
        surface.setVisibility(View.INVISIBLE);
        activity.getWindow().clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
        refreshTvSession();
        if (!keepSettings) {
            fullscreen(false);
            main.removeCallbacks(sleepTask);
            sleepOption = "off";
            sleepDeadline = 0;
        }
    }

    boolean hasActivePlayer() {
        return player != null;
    }

    void release() {
        stop(false);
        subtitleNetwork.shutdownNow();
        if (tvSession != null) tvSession.release();
        main.removeCallbacksAndMessages(null);
    }
}
