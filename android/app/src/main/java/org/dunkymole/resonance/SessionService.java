package org.dunkymole.resonance;

import android.Manifest;
import android.app.*;
import android.content.*;
import android.content.pm.PackageManager;
import android.content.pm.ServiceInfo;
import android.media.*;
import android.media.session.MediaSession;
import android.media.session.PlaybackState;
import android.os.*;
import android.speech.tts.TextToSpeech;
import android.util.AtomicFile;
import org.json.*;
import java.io.File;
import java.io.FileOutputStream;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.time.*;
import java.util.*;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

public final class SessionService extends Service {
    private static final String CHANNEL = "practice";
    private static final int NOTIFICATION = 1;
    private static final AudioAttributes AUDIO = new AudioAttributes.Builder()
            .setUsage(AudioAttributes.USAGE_MEDIA).setContentType(AudioAttributes.CONTENT_TYPE_MUSIC).build();
    private final Handler main = new Handler(Looper.getMainLooper());
    private final ExecutorService renderer = Executors.newSingleThreadExecutor();
    private final Binder binder = new LocalBinder();
    private final AudioFocusRequest focus = new AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN)
            .setAudioAttributes(AUDIO).setOnAudioFocusChangeListener(change -> {
                if (change < 0 && this.active && !this.paused && this.player != null) togglePause();
            }, main).build();
    private final BroadcastReceiver noisy = new BroadcastReceiver() {
        @Override public void onReceive(Context context, Intent intent) {
            if (active && !paused && player != null) togglePause();
        }
    };

    static final class Settings {
        final String tone, background;
        final double level;
        final boolean chime;

        Settings(String tone, String background, double level, boolean chime) {
            this.tone = tone;
            this.background = background;
            this.level = level;
            this.chime = chime;
        }
    }
    final class LocalBinder extends Binder { SessionService service() { return SessionService.this; } }

    Core core;
    private Core audioCore;
    boolean active, paused, preview, calibration, loading;
    String title = "Ready", phase = "", signal = "Strap disconnected", error = "";
    double progress;
    int remaining;
    final ArrayList<JSONObject> trace = new ArrayList<>();
    JSONObject latestTrace;
    JSONObject ratings = new JSONObject();
    JSONArray logs = new JSONArray();
    Runnable observer = () -> {};
    private JSONArray stages = new JSONArray(), packets = new JSONArray();
    private int stageIndex, generation;
    private long bedOffset;
    private Instant started;
    private String day, id;
    private double lastInterval = Double.NEGATIVE_INFINITY, lastPacket = Double.NEGATIVE_INFINITY;
    private boolean interrupted, spoken, destroyed, hasFocus;
    private Settings settings;
    private File audioFile;
    private MediaPlayer player;
    private Object traceModel;
    private Strap strap;
    private TextToSpeech speech;
    private MediaSession media;
    private AudioManager audio;

    @Override public void onCreate() {
        super.onCreate();
        audio = getSystemService(AudioManager.class);
        try { core = new Core(getAssets()); }
        catch (Exception problem) { error = "Could not load the shared breathing engine."; }
        strap = new Strap(this, message -> {
            signal = message;
            invalidateSignal();
            changed();
        }, this::receive);
        speech = new TextToSpeech(this, result -> spoken = result == TextToSpeech.SUCCESS);
        media = new MediaSession(this, "Resonance");
        media.setCallback(new MediaSession.Callback() {
            @Override public void onPlay() { if (paused) togglePause(); }
            @Override public void onPause() { if (!paused) togglePause(); }
            @Override public void onSkipToNext() { if (isTrial()) advance("skipped", false); }
            @Override public void onStop() { advance("stopped", true); }
        }, main);
        getSystemService(NotificationManager.class).createNotificationChannel(
                new NotificationChannel(CHANNEL, "Resonance playback", NotificationManager.IMPORTANCE_LOW));
        IntentFilter routeFilter = new IntentFilter(AudioManager.ACTION_AUDIO_BECOMING_NOISY);
        if (Build.VERSION.SDK_INT >= 33) registerReceiver(noisy, routeFilter, RECEIVER_NOT_EXPORTED);
        else registerReceiver(noisy, routeFilter);
    }

    @Override public IBinder onBind(Intent intent) { return binder; }

    @Override public int onStartCommand(Intent intent, int flags, int startId) {
        String action = intent == null ? null : intent.getAction();
        if ("pause".equals(action)) togglePause();
        if ("stop".equals(action)) advance("stopped", true);
        if ("skip".equals(action) && isTrial()) advance("skipped", false);
        if (!active) stopSelf(startId);
        return START_NOT_STICKY;
    }

    void connect() { strap.connect(); }

    boolean intervalsReady() { return uptime() - lastInterval < 5; }

    JSONObject current() { return stages.optJSONObject(stageIndex); }

    boolean isTrial() { return active && current() != null && current().has("rate"); }

    void begin(boolean calibration, boolean preview, JSONArray pattern, int minutes, JSONArray rates, Settings settings) {
        if (active || core == null) return;
        if (calibration && !intervalsReady()) {
            error = "Connect your strap and wait for beat intervals to start calibration.";
            changed();
            return;
        }
        try {
            if (calibration) {
                Object planned = rates == null ? core.call("plan") : core.call("plan", rates);
                stages = new JSONArray(core.json(planned));
            } else {
                double length = 0;
                for (int i = 0; i < pattern.length(); i++) length += pattern.getDouble(i);
                JSONObject stage = new JSONObject().put("name", preview ? "Preview" : "Practice")
                        .put("seconds", preview ? length : minutes * 60).put("pattern", pattern);
                stages = new JSONArray().put(stage);
            }
            if (stages.length() == 0) throw new IllegalStateException("Empty session plan");
            traceModel = core.call("createPracticeTrace");
            this.settings = settings;
            this.preview = preview;
            this.calibration = calibration;
            started = Instant.now();
            day = LocalDate.now().toString();
            id = UUID.randomUUID().toString();
            ratings = new JSONObject();
            trace.clear();
            latestTrace = null;
            logs = new JSONArray();
            stageIndex = 0;
            bedOffset = 0;
            error = "";
            active = true;
            startService(new Intent(this, SessionService.class));
            media.setActive(true);
            playStage();
        } catch (Exception problem) {
            fail(problem);
        }
    }

    private void playStage() throws JSONException {
        JSONObject stage = current();
        JSONArray pattern = stage.optJSONArray("pattern");
        double duration = stage.getDouble("seconds");
        String name = stage.getString("name");
        if (isTrial()) {
            int number = 0, count = 0;
            for (int i = 0; i < stages.length(); i++) {
                if (stages.getJSONObject(i).has("rate")) {
                    count++;
                    if (i <= stageIndex) number++;
                }
            }
            name = "Trial " + number + " of " + count + " · " + rateKey(stage) + " breaths/min";
        }
        title = name;
        phase = "Preparing audio…";
        remaining = (int) Math.ceil(duration);
        progress = 0;
        packets = new JSONArray();
        interrupted = false;
        loading = true;
        int request = ++generation;
        Settings sound = settings;
        long offset = bedOffset;
        updateMedia();
        changed();
        renderer.execute(() -> {
            File rendered = null;
            try {
                rendered = File.createTempFile("resonance-", ".wav", getCacheDir());
                if (audioCore == null) audioCore = new Core(getAssets());
                audioCore.render(rendered, pattern, sound.tone, audioCore.recording(sound.background),
                        sound.level, duration, offset);
                File ready = rendered;
                main.post(() -> playRendered(request, ready));
            } catch (Exception problem) {
                if (rendered != null) rendered.delete();
                main.post(() -> { if (request == generation) fail(problem); });
            }
        });
    }

    private void playRendered(int request, File rendered) {
        if (destroyed || !active || request != generation) {
            rendered.delete();
            return;
        }
        try {
            audioFile = rendered;
            if (!hasFocus) hasFocus = audio.requestAudioFocus(focus) == AudioManager.AUDIOFOCUS_REQUEST_GRANTED;
            if (!hasFocus) throw new IllegalStateException("Could not get audio focus");
            player = new MediaPlayer();
            player.setAudioAttributes(AUDIO);
            player.setWakeMode(this, PowerManager.PARTIAL_WAKE_LOCK);
            player.setDataSource(rendered.getAbsolutePath());
            player.setOnPreparedListener(ready -> {
                if (ready != player) return;
                loading = false;
                ready.start();
                if (calibration && spoken) {
                    String announcement = current().has("pattern") ? title : title + ". Breathe normally.";
                    speech.speak(announcement, TextToSpeech.QUEUE_FLUSH, null, id);
                }
                updateMedia();
                main.removeCallbacks(ticker);
                ticker.run();
            });
            player.setOnCompletionListener(done -> { if (done == player) advance("completed", false); });
            player.setOnErrorListener((failed, what, extra) -> {
                if (failed == player) fail(new IllegalStateException("Playback failed (" + what + ", " + extra + ")"));
                return true;
            });
            player.prepareAsync();
        } catch (Exception problem) {
            fail(problem);
        }
    }

    private final Runnable ticker = new Runnable() {
        @Override public void run() {
            if (!active || loading || player == null) return;
            double time = position();
            if (latestTrace != null && uptime() - lastPacket > 3) breakTrace(time);
            if (!paused) {
                JSONArray pattern = current().optJSONArray("pattern");
                try {
                    JSONObject breath = pattern == null ? new JSONObject()
                            : new JSONObject(core.json(core.call("breathPosition", pattern, time)));
                    phase = breath.optString("name", "Breathe normally");
                    progress = breath.optDouble("cycleProgress", 0);
                    remaining = Math.max(0, (int) Math.ceil(current().optDouble("seconds", 0) - time));
                } catch (Exception problem) { fail(problem); return; }
            }
            changed();
            main.postDelayed(this, 100);
        }
    };

    void togglePause() {
        if (!active || player == null || loading) return;
        breakTrace(position());
        if (paused) {
            if (!hasFocus) hasFocus = audio.requestAudioFocus(focus) == AudioManager.AUDIOFOCUS_REQUEST_GRANTED;
            if (!hasFocus) {
                error = "Could not resume audio.";
                changed();
                return;
            }
            player.start();
        } else {
            player.pause();
            speech.stop();
            interrupted = true;
            releaseFocus();
        }
        paused = !paused;
        updateMedia();
        changed();
    }

    void advance(String outcome, boolean stop) {
        if (!active) return;
        try {
            if (calibration) {
                JSONObject stage = new JSONObject(current().toString());
                double elapsed = outcome.equals("completed") ? stage.getDouble("seconds") : position();
                stage.put("elapsedSeconds", elapsed).put("outcome", outcome).put("interrupted", interrupted)
                        .put("rawPackets", packets).put("sound", new JSONObject().put("tone", settings.tone)
                                .put("background", settings.background).put("level", settings.level));
                if (stage.has("rate")) {
                    JSONObject analysis = new JSONObject(core.json(core.call("analyze", packets,
                            stage.getDouble("seconds"), stage.getDouble("rate"))));
                    if (interrupted || !outcome.equals("completed") || malformed()) analysis.put("eligible", false);
                    stage.put("analysis", analysis);
                }
                logs.put(stage);
                bedOffset += (long) (elapsed * Core.SAMPLE_RATE);
                save();
            }
            releasePlayer();
            paused = false;
            if (!calibration || stop || ++stageIndex >= stages.length()) {
                finish(outcome.equals("completed") || (calibration && !stop) ? "complete" : "stopped");
            } else {
                playStage();
            }
        } catch (Exception problem) {
            fail(problem);
        }
    }

    private boolean malformed() {
        for (int i = 0; i < packets.length(); i++) {
            if (packets.optJSONObject(i).optBoolean("parseError")) return true;
        }
        return false;
    }

    private void fail(Exception problem) {
        android.util.Log.e("Resonance", "Session operation failed", problem);
        error = "Session could not continue. " + problem.getMessage();
        finish("stopped");
    }

    private void finish(String outcome) {
        ++generation;
        releasePlayer();
        active = false;
        paused = false;
        loading = false;
        title = (preview ? "Preview" : calibration ? "Calibration" : "Practice") + " " + outcome;
        phase = "";
        media.setActive(false);
        if (outcome.equals("complete") && !preview && !calibration && settings.chime) playChime();
        else endForeground();
        changed();
    }

    private void playChime() {
        try {
            audioFile = File.createTempFile("resonance-chime-", ".wav", getCacheDir());
            short[] bell = core.recording("bells");
            Core.writeWave(audioFile, bell, new short[]{0}, 0, Math.min(24000, bell.length), 0);
            player = new MediaPlayer();
            player.setAudioAttributes(AUDIO);
            player.setDataSource(audioFile.getAbsolutePath());
            player.setVolume(.55f, .55f);
            player.setOnPreparedListener(ready -> { if (ready == player) ready.start(); });
            player.setOnCompletionListener(done -> { if (done == player) endForeground(); });
            player.setOnErrorListener((done, what, extra) -> { if (done == player) endForeground(); return true; });
            player.prepareAsync();
        } catch (Exception problem) { endForeground(); }
    }

    private void releasePlayer() {
        main.removeCallbacks(ticker);
        if (speech != null) speech.stop();
        if (player != null) {
            player.release();
            player = null;
        }
        if (audioFile != null) {
            audioFile.delete();
            audioFile = null;
        }
    }

    private void releaseFocus() {
        if (hasFocus) audio.abandonAudioFocusRequest(focus);
        hasFocus = false;
    }

    private void endForeground() {
        releasePlayer();
        releaseFocus();
        stopForeground(STOP_FOREGROUND_REMOVE);
        stopSelf();
    }

    private void receive(byte[] data) {
        if (core == null) return;
        try {
            JSONArray bytes = new JSONArray();
            StringBuilder hex = new StringBuilder(data.length * 2);
            for (byte value : data) {
                bytes.put(value & 255);
                hex.append(Character.forDigit((value >> 4) & 15, 16));
                hex.append(Character.forDigit(value & 15, 16));
            }
            JSONObject row;
            try { row = new JSONObject(core.json(core.call("parseHR", bytes))); }
            catch (Exception malformed) { row = new JSONObject().put("rr", new JSONArray()).put("parseError", true); }
            lastPacket = uptime();
            boolean contactLost = Boolean.FALSE.equals(row.opt("contact"));
            if (row.optBoolean("parseError") || contactLost) {
                lastInterval = Double.NEGATIVE_INFINITY;
                signal = contactLost ? "Check strap contact" : "Could not read heart rate";
            } else {
                int bpm = row.optInt("bpm");
                signal = bpm > 0 ? "Connected · " + bpm + " bpm" : "Waiting for heart rate";
                JSONArray intervals = row.optJSONArray("rr");
                for (int i = 0; intervals != null && i < intervals.length(); i++) {
                    if (intervals.optInt(i) > 0) lastInterval = lastPacket;
                }
            }
            main.removeCallbacks(signalTimeout);
            main.postDelayed(signalTimeout, 4000);
            main.removeCallbacks(intervalExpiry);
            if (intervalsReady()) main.postDelayed(intervalExpiry, (long) Math.ceil((5 - (uptime() - lastInterval)) * 1000));
            if (active && !loading && !paused && !preview) {
                double time = position();
                if (calibration) packets.put(row.put("t", time).put("arrivalUptime", lastPacket).put("payloadHex", hex.toString()));
                else {
                    latestTrace = new JSONObject(core.json(core.call("practiceTracePacket", traceModel, time, row)));
                    trace.add(latestTrace);
                }
            }
        } catch (Exception problem) {
            signal = "Could not read heart rate";
            invalidateSignal();
        }
        changed();
    }

    private final Runnable signalTimeout = () -> { signal = "Waiting for heart rate"; changed(); };
    private final Runnable intervalExpiry = this::changed;

    private void invalidateSignal() {
        main.removeCallbacks(signalTimeout);
        main.removeCallbacks(intervalExpiry);
        lastInterval = Double.NEGATIVE_INFINITY;
        breakTrace(position());
    }

    private void breakTrace(double position) {
        if (traceModel == null || core == null || latestTrace == null) return;
        core.call("practiceTraceBreak", traceModel, position);
        latestTrace = null;
    }

    void rate(String key, int value) {
        try {
            ratings.put(key, value);
            save();
        } catch (Exception problem) {
            error = "Could not save comfort rating. " + problem.getMessage();
            changed();
        }
    }

    private void save() throws Exception {
        if (!calibration || logs.length() == 0) return;
        JSONObject record = new JSONObject().put("schema", 1).put("id", id)
                .put("started", started.toString()).put("localDay", day)
                .put("source", "Bluetooth Heart Rate Service notifications when available")
                .put("rrUnit", "1/1024 s").put("respiration", "commanded only")
                .put("stages", logs).put("ratings", ratings);
        AtomicFile file = new AtomicFile(new File(getFilesDir(), "session-" + started.getEpochSecond() + "-" + id + ".json"));
        FileOutputStream stream = file.startWrite();
        try {
            stream.write(record.toString(2).getBytes(StandardCharsets.UTF_8));
            file.finishWrite(stream);
        } catch (Exception problem) {
            file.failWrite(stream);
            throw problem;
        }
    }

    JSONObject compare() throws Exception {
        File[] files = getFilesDir().listFiles((directory, name) -> name.startsWith("session-") && name.endsWith(".json"));
        JSONArray history = new JSONArray();
        if (files != null) {
            Arrays.sort(files, Comparator.comparing(File::getName).reversed());
            for (File file : files) history.put(new JSONObject(new String(Files.readAllBytes(file.toPath()), StandardCharsets.UTF_8)));
        }
        return new JSONObject(core.json(core.call("compare", history)));
    }

    static String rateKey(JSONObject stage) {
        double rate = stage.optDouble("rate");
        return rate == (int) rate ? Integer.toString((int) rate) : Double.toString(rate);
    }

    private static double uptime() { return SystemClock.elapsedRealtime() / 1000.0; }
    private double position() { return player == null || loading ? 0 : player.getCurrentPosition() / 1000.0; }
    private void changed() { observer.run(); }

    private void updateMedia() {
        long actions = PlaybackState.ACTION_PLAY | PlaybackState.ACTION_PAUSE | PlaybackState.ACTION_STOP
                | PlaybackState.ACTION_PLAY_PAUSE | (isTrial() ? PlaybackState.ACTION_SKIP_TO_NEXT : 0);
        int state = loading ? PlaybackState.STATE_BUFFERING : paused ? PlaybackState.STATE_PAUSED : PlaybackState.STATE_PLAYING;
        media.setPlaybackState(new PlaybackState.Builder().setActions(actions)
                .setState(state, (long) (position() * 1000), paused || loading ? 0 : 1).build());
        media.setMetadata(new MediaMetadata.Builder().putString(MediaMetadata.METADATA_KEY_TITLE, title)
                .putString(MediaMetadata.METADATA_KEY_ARTIST, "Resonance")
                .putLong(MediaMetadata.METADATA_KEY_DURATION, (long) (current().optDouble("seconds", 0) * 1000)).build());
        PendingIntent reopen = PendingIntent.getActivity(this, 0, new Intent(this, MainActivity.class),
                PendingIntent.FLAG_IMMUTABLE | PendingIntent.FLAG_UPDATE_CURRENT);
        media.setSessionActivity(reopen);
        Notification.Builder notification = new Notification.Builder(this, CHANNEL)
                .setContentTitle(title).setContentText("Resonance").setSmallIcon(android.R.drawable.ic_media_play)
                .setContentIntent(reopen).setVisibility(Notification.VISIBILITY_PUBLIC).setOngoing(true)
                .setStyle(new Notification.MediaStyle().setMediaSession(media.getSessionToken()).setShowActionsInCompactView(0, 1))
                .addAction(action(paused ? "Resume" : "Pause", "pause",
                        paused ? android.R.drawable.ic_media_play : android.R.drawable.ic_media_pause))
                .addAction(action("Stop", "stop", android.R.drawable.ic_delete));
        if (isTrial()) notification.addAction(action("Skip this rate", "skip", android.R.drawable.ic_media_next));
        int type = ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK;
        if (checkSelfPermission(Manifest.permission.BLUETOOTH_CONNECT) == PackageManager.PERMISSION_GRANTED) {
            type |= ServiceInfo.FOREGROUND_SERVICE_TYPE_CONNECTED_DEVICE;
        }
        startForeground(NOTIFICATION, notification.build(), type);
    }

    private Notification.Action action(String label, String command, int icon) {
        PendingIntent intent = PendingIntent.getService(this, 0, new Intent(this, SessionService.class).setAction(command),
                PendingIntent.FLAG_IMMUTABLE | PendingIntent.FLAG_UPDATE_CURRENT);
        return new Notification.Action.Builder(android.graphics.drawable.Icon.createWithResource(this, icon), label, intent).build();
    }

    @Override public void onDestroy() {
        destroyed = true;
        ++generation;
        main.removeCallbacksAndMessages(null);
        renderer.execute(() -> { if (audioCore != null) audioCore.close(); });
        renderer.shutdown();
        if (core != null) core.close();
        releasePlayer();
        releaseFocus();
        strap.close();
        speech.shutdown();
        media.release();
        unregisterReceiver(noisy);
        super.onDestroy();
    }
}
