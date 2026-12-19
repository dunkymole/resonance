package org.dunkymole.resonance;

import android.Manifest;
import android.app.*;
import android.content.*;
import android.content.pm.PackageManager;
import android.content.res.ColorStateList;
import android.graphics.*;
import android.graphics.drawable.GradientDrawable;
import android.graphics.drawable.RippleDrawable;
import android.net.Uri;
import android.os.*;
import android.view.*;
import android.widget.*;
import org.json.*;
import java.util.Locale;
import java.util.function.IntConsumer;

public final class MainActivity extends Activity {
    private static final String[] THEMES = {"Tide", "Dusk", "Dune"};
    private static final String[] TONES = {"Soft bells", "Shore wash", "Warm keys", "Rainstick"};
    private static final String[] TONE_IDS = {"bells", "shorewash", "keys", "rainstick"};
    private static final String[] BACKGROUNDS = {"Babbling stream", "Ocean waves", "Soft rain", "Rainforest birds & insects", "None"};
    private static final String[] BACKGROUND_IDS = {"stream", "ocean", "rain", "forest", "off"};
    private static final String[] GUIDANCE = {
            "Breathe in on the higher bell and out on the lower bell. A deeper bell marks a hold.",
            "Breathe in with the brighter chord and out with the deeper chord.",
            "Breathe in with the rising tone and out with the falling tone. Holds have a steady tone.",
            "Breathe in as the rainstick grows brighter. Breathe out as it grows softer and lower."
    };
    private static final Palette[] PALETTES = {
            new Palette(0xffedf3f2, 0xff123d43, 0xff315e62, 0xffc7dfdd, 0xff214d52,
                    0xffbfe9d8, 0xff11342e, 0xff17645c, 0xffe5c6f3, 0xff143a3d, Color.WHITE, false),
            new Palette(0xff151723, 0xff2b2544, 0xff514366, 0xffded5ee, 0xff443951,
                    0xffe0d4ff, 0xff302347, 0xffd1bcff, 0xffaecfc6, 0xfff1edff, 0xff212434, true),
            new Palette(0xfff6f0e5, 0xff493629, 0xff70533c, 0xffeadac3, 0xff5d4533,
                    0xfff4d6a6, 0xff3d2c18, 0xff794a25, 0xffa6e0d8, 0xff413224, 0xfffffbf4, false)
    };
    private static final String[] PART_KEYS = {"inhale", "holdIn", "exhale", "holdOut"};
    private static final int[] PART_DEFAULTS = {40, 0, 60, 0};
    private static final class Palette {
        final int page, pacer, orb, muted, secondary, primary, primaryInk, accent, trace, ink, card;
        final boolean dark;

        Palette(int page, int pacer, int orb, int muted, int secondary, int primary,
                int primaryInk, int accent, int trace, int ink, int card, boolean dark) {
            this.page = page;
            this.pacer = pacer;
            this.orb = orb;
            this.muted = muted;
            this.secondary = secondary;
            this.primary = primary;
            this.primaryInk = primaryInk;
            this.accent = accent;
            this.trace = trace;
            this.ink = ink;
            this.card = card;
            this.dark = dark;
        }
    }

    private SharedPreferences preferences;
    private SessionService session;
    private Palette palette;
    private ScrollView scroll;
    private LinearLayout content, pacer;
    private TextView status, sessionTitle, phase, clock, error, telemetry;
    private Button pause;
    private BreathDial dial;
    private HeartChart chart;
    private boolean calibrating, bound;
    private JSONObject comparison;
    private String structure = "", lastPhase = "";
    private final ServiceConnection connection = new ServiceConnection() {
        @Override public void onServiceConnected(ComponentName name, IBinder binder) {
            session = ((SessionService.LocalBinder) binder).service();
            session.observer = MainActivity.this::refresh;
            if (session.active) calibrating = session.calibration;
            refresh();
        }
        @Override public void onServiceDisconnected(ComponentName name) {
            session = null;
            refresh();
        }
    };

    @Override public void onCreate(Bundle state) {
        super.onCreate(state);
        preferences = getSharedPreferences("practice", MODE_PRIVATE);
        int theme = pref("theme", 0);
        if (theme < 0 || theme >= THEMES.length) store("theme", 0);
        if (state != null) calibrating = state.getBoolean("calibrating");
        build();
    }

    @Override protected void onStart() {
        super.onStart();
        bound = bindService(new Intent(this, SessionService.class), connection, BIND_AUTO_CREATE);
    }

    @Override protected void onStop() {
        if (session != null) session.observer = () -> {};
        if (bound) unbindService(connection);
        bound = false;
        session = null;
        structure = "";
        super.onStop();
    }

    @Override protected void onSaveInstanceState(Bundle state) {
        state.putBoolean("calibrating", calibrating);
        super.onSaveInstanceState(state);
    }

    private void refresh() {
        if (session != null && !session.intervalsReady() && !session.active && !session.calibration) calibrating = false;
        String next = layoutKey();
        if (!next.equals(structure)) build();
        if (session == null) return;
        if (status != null) setText(status, session.signal);
        if (sessionTitle != null) setText(sessionTitle, session.title);
        if (error != null) {
            setText(error, session.error);
            error.setVisibility(session.error.isEmpty() ? View.GONE : View.VISIBLE);
        }
        if (!session.active || phase == null) return;
        String currentPhase = session.paused ? "Paused" : session.phase;
        setText(phase, currentPhase);
        if (!session.loading && !session.paused && !lastPhase.isEmpty() && !lastPhase.equals(currentPhase)
                && preferences.getBoolean("haptics", false) && hasWindowFocus()) {
            phase.performHapticFeedback(HapticFeedbackConstants.CLOCK_TICK);
        }
        lastPhase = currentPhase;
        setText(clock, String.format(Locale.US, "%d:%02d", session.remaining / 60, session.remaining % 60));
        setText(pause, session.paused ? "Resume" : "Pause");
        pause.setEnabled(!session.loading);
        if (dial != null) dial.invalidate();
        if (chart != null) {
            JSONObject latest = session.latestTrace;
            String readout = "Waiting for heart rate";
            if (latest != null) {
                double bpm = latest.optDouble("hr");
                double hrv = latest.optDouble("displayHrv");
                String heart = Double.isFinite(bpm) ? Math.round(bpm) + " bpm" : "Waiting for heart rate";
                String variability = Double.isFinite(hrv) ? Math.round(hrv) + " ms RMSSD"
                        : "HRV warming up (" + latest.optInt("progressSeconds") + "/30 s)";
                readout = heart + " · " + variability;
            }
            setText(telemetry, readout);
            chart.invalidate();
        }
    }

    private static void setText(TextView view, String text) {
        if (!text.contentEquals(view.getText())) view.setText(text);
    }

    private String layoutKey() {
        if (session == null) return "loading";
        return calibrating + "/" + session.active + "/" + session.isTrial() + "/" + session.title
                + "/" + session.intervalsReady() + "/" + session.logs.length()
                + "/" + (!session.trace.isEmpty());
    }

    private void build() {
        int previousScroll = scroll == null ? 0 : scroll.getScrollY();
        structure = layoutKey();
        palette = PALETTES[pref("theme", 0)];
        scroll = new ScrollView(this);
        scroll.setFillViewport(true);
        scroll.setBackgroundColor(palette.page);
        content = vertical();
        content.setPadding(dp(18), dp(12), dp(18), dp(28));
        scroll.addView(content);
        getWindow().getDecorView().setSystemUiVisibility(palette.dark ? 0 : View.SYSTEM_UI_FLAG_LIGHT_STATUS_BAR);
        scroll.setOnApplyWindowInsetsListener((view, insets) -> {
            var area = insets.getInsets(WindowInsets.Type.systemBars() | WindowInsets.Type.displayCutout());
            view.setPadding(area.left, area.top, area.right, area.bottom);
            return insets;
        });
        setContentView(scroll);
        LinearLayout top = row();
        TextView name = text("Resonance", 32, palette.ink, true);
        name.setAccessibilityHeading(true);
        top.addView(name, new LinearLayout.LayoutParams(0, -2, 1));
        Button theme = button(THEMES[pref("theme", 0)], palette.card, palette.accent, () ->
                choose("Theme", THEMES, pref("theme", 0), value -> {
                    store("theme", value);
                    build();
                    refresh();
                }));
        theme.setContentDescription("Theme, " + THEMES[pref("theme", 0)]);
        top.addView(theme, new LinearLayout.LayoutParams(-2, -2));
        add(content, top, 14);

        phase = clock = telemetry = null;
        dial = null;
        chart = null;
        status = null;
        pacer = card(content, palette.pacer);
        sessionTitle = text(session == null ? "Loading…" : session.title, 24, Color.WHITE, true);
        sessionTitle.setAccessibilityHeading(true);
        if (session == null || session.active && session.calibration) pacer.addView(sessionTitle);
        if (session == null) return;
        if (session.active) activeControls();
        else idleControls();

        LinearLayout strap = section("Polar H9 / H10");
        status = text(session.signal, 15, palette.ink, false);
        strap.addView(status);
        if (!session.intervalsReady()) {
            add(strap, text("Wear your strap to see heart rate and unlock guided calibration.", 14, palette.ink, false), 0);
            add(strap, button("Connect strap", palette.page, palette.accent, this::connectStrap), 0);
        } else if (!session.active) {
            toggle(strap, "Show live heart chart", "showTrace", true);
        }

        if (!session.active) settings();
        if (calibrating && session.calibration && session.logs.length() > 0) comfort();
        if (calibrating && !session.active) results();
        error = text(session.error, 15, palette.accent, true);
        error.setVisibility(session.error.isEmpty() ? View.GONE : View.VISIBLE);
        add(content, error, 12);
        if (!session.active) add(content, button("Audio credits", palette.card, palette.accent, this::credits), 0);
        if (previousScroll > 0) scroll.post(() -> scroll.scrollTo(0, previousScroll));
    }

    private void activeControls() {
        JSONArray pattern = session.current() == null ? null : session.current().optJSONArray("pattern");
        FrameLayout display = new FrameLayout(this);
        LinearLayout words = vertical();
        words.setGravity(Gravity.CENTER);
        phase = text(session.phase, 30, Color.WHITE, true);
        phase.setGravity(Gravity.CENTER);
        words.addView(phase);
        TextView label = text(session.preview ? "Preview remaining" : session.calibration ? "Stage remaining" : "Session remaining",
                13, palette.primary, false);
        words.addView(label);
        clock = text("", 18, Color.WHITE, false);
        words.addView(clock);
        dial = new BreathDial(pattern == null ? new JSONArray() : pattern);
        display.addView(dial, new FrameLayout.LayoutParams(dp(218), dp(218), Gravity.CENTER));
        display.addView(words, new FrameLayout.LayoutParams(-1, -1, Gravity.CENTER));
        add(pacer, display, 8, dp(228));
        pause = primary(session.paused ? "Resume" : "Pause", session::togglePause);
        add(pacer, pause, 6);
        if (session.isTrial()) add(pacer, secondary("Skip this rate", () -> session.advance("skipped", false)), 6);
        add(pacer, secondary(session.preview ? "Stop preview" : "Stop", () -> session.advance("stopped", true)), 0);
        if (!session.calibration && !session.preview && !session.trace.isEmpty() && preferences.getBoolean("showTrace", true)) {
            add(pacer, text("Heart rate and HRV", 17, Color.WHITE, true), 4);
            telemetry = text("", 13, Color.WHITE, false);
            add(pacer, telemetry, 0);
            chart = new HeartChart();
            add(pacer, chart, 0, dp(110));
            add(pacer, text("Heart rate (bpm)  ·  HRV (ms RMSSD)", 12, Color.WHITE, false), 0);
        }
    }

    private void idleControls() {
        FrameLayout orbit = new FrameLayout(this);
        int size = dp(152);
        orbit.addView(new BreathDial(new JSONArray()), new FrameLayout.LayoutParams(size, size, Gravity.CENTER));
        sessionTitle.setGravity(Gravity.CENTER);
        orbit.addView(sessionTitle, new FrameLayout.LayoutParams(size - dp(20), -1, Gravity.CENTER));
        add(pacer, orbit, 8, size);
        if (session.intervalsReady() || session.calibration) {
            String mode = calibrating ? "Calibration" : "Practice";
            add(pacer, primary("Session mode · " + mode, () -> choose("Session mode",
                    new String[]{"Practice", "Calibration"}, calibrating ? 1 : 0, selected -> {
                        calibrating = selected == 1;
                        build();
                        refresh();
                    })), 8);
        }
        if (calibrating) {
            add(pacer, text("Allow 21 minutes. Compare five breathing rates, then repeat promising rates on another day.",
                    15, Color.WHITE, false), 8);
        } else {
            slider(pacer, "Session duration", "minutes", 1, 60, 5, Color.WHITE, " min");
            add(pacer, text(patternSummary(), 15, Color.WHITE, false), 6);
        }
        Button start = primary(calibrating ? "Start calibration" : "Start practice", () -> begin(false, null));
        start.setEnabled(!calibrating || session.intervalsReady());
        add(pacer, start, 6);
        add(pacer, secondary("Preview one breath", () -> begin(true, null)), 8);
        add(pacer, button("How to breathe", palette.pacer, palette.primary, () -> dialog("How to breathe",
                "Sit comfortably or lie down. Try one breath with the sound on, then close your eyes if you like.\n\n"
                        + "Breathe in gently through your nose and out slowly through lightly pursed lips. "
                        + "Keep each breath easy. If following the cue feels like a stretch, return to your usual breathing.")), 4);
        add(pacer, text(GUIDANCE[pref("tone", 0)], 14, palette.muted, false), 0);
    }

    private void settings() {
        LinearLayout sound = section("Sound");
        option(sound, "Guidance tone", "tone", TONES);
        option(sound, "Background loop", "background", BACKGROUNDS);
        slider(sound, "Background volume", "level", 0, 100, 35, palette.ink, "%");
        toggle(sound, "Chime when practice ends", "chime", false);
        LinearLayout pattern = section(calibrating ? "Guidance" : "Daily pattern");
        if (!calibrating) {
            String[] labels = {"Inhale", "Hold after inhale", "Exhale", "Hold after exhale"};
            for (int i = 0; i < labels.length; i++) {
                final int index = i;
                add(pattern, button(labels[i] + " · " + part(i), palette.page, palette.ink,
                        () -> editPart(labels[index], index)), 4);
            }
        }
        toggle(pattern, "Haptic cues while unlocked", "haptics", false);
        add(content, button("What is resonance breathing?", palette.card, palette.accent, () -> dialog(
                "What is resonance breathing?",
                "Your heart usually speeds up a little as you breathe in and slows as you breathe out. "
                        + "At a particular slow pace, that rhythm can line up with the reflex that keeps blood pressure steady. "
                        + "For many people that pace is near six breaths a minute. Calibration helps you find a comfortable pace "
                        + "that produces a repeatable response on your chest strap.")), 0);
    }

    private void editPart(String label, int index) {
        boolean hold = index % 2 == 1;
        int minimum = hold ? 0 : 5;
        int maximum = hold ? 100 : 150;
        NumberPicker picker = new NumberPicker(this);
        picker.setMinValue(minimum);
        picker.setMaxValue(maximum);
        String[] values = new String[maximum - minimum + 1];
        for (int i = minimum; i <= maximum; i++) values[i - minimum] = String.format(Locale.US, "%.1f s", i / 10.0);
        picker.setDisplayedValues(values);
        picker.setValue(pref(PART_KEYS[index], PART_DEFAULTS[index]));
        new AlertDialog.Builder(this).setTitle(label).setView(picker).setNegativeButton("Cancel", null)
                .setPositiveButton("Save", (dialog, which) -> {
                    picker.clearFocus();
                    store(PART_KEYS[index], picker.getValue());
                    build();
                    refresh();
                }).show();
    }

    private void comfort() {
        LinearLayout card = null;
        for (int i = 0; i < session.logs.length(); i++) {
            JSONObject stage = session.logs.optJSONObject(i);
            if (stage == null || !stage.has("rate")) continue;
            if (card == null) card = section("Comfort after each trial");
            String rate = SessionService.rateKey(stage);
            String[] values = {"Unrated", "1 · uncomfortable", "2", "3", "4", "5 · easy"};
            int value = session.ratings.optInt(rate);
            Button rating = button(rate + " breaths/min · " + values[value], palette.page, palette.ink, () ->
                    choose(rate + " breaths/min", values, session.ratings.optInt(rate), selected -> {
                        session.rate(rate, selected);
                        build();
                        refresh();
                    }));
            add(card, rating, 4);
        }
    }

    private void results() {
        LinearLayout card = section("Results");
        add(card, button("Compare saved calibrations", palette.page, palette.accent, () -> {
            try {
                comparison = session.compare();
                build();
                refresh();
            } catch (Exception problem) { dialog("Could not compare", problem.getMessage()); }
        }), 0);
        if (comparison == null) return;
        add(card, text(comparison.optString("text"), 15, palette.ink, false), 8);
        JSONArray retest = comparison.optJSONArray("retest");
        if (retest != null && retest.length() > 0) {
            Button repeat = button("Repeat promising rates in reverse order", palette.page, palette.accent, () -> begin(false, retest));
            repeat.setEnabled(session.intervalsReady());
            add(card, repeat, 6);
        }
        double rate = comparison.optDouble("rate");
        if (Double.isFinite(rate) && rate > 0) {
            add(card, button("Save suggested daily pattern", palette.page, palette.accent, () -> {
                int duration = (int) Math.round(300 / rate);
                preferences.edit().putInt("inhale", duration).putInt("exhale", duration)
                        .putInt("holdIn", 0).putInt("holdOut", 0).apply();
                calibrating = false;
                build();
                refresh();
            }), 0);
        }
    }

    private void credits() {
        try {
            JSONArray assets = new JSONArray(session.core.text("sound-credits.json"));
            ScrollView credits = new ScrollView(this);
            LinearLayout entries = vertical();
            entries.setPadding(dp(20), dp(8), dp(20), dp(12));
            credits.addView(entries);
            for (int i = 0; i < assets.length(); i++) {
                JSONObject item = assets.getJSONObject(i);
                add(entries, text(item.getString("title"), 17, 0xff213738, true), 4);
                add(entries, text(item.optString("author") + " · " + item.optString("license") + "\n"
                        + item.optString("adaptation"), 14, 0xff213738, false), 4);
                LinearLayout links = row();
                links.addView(button("Recording", Color.WHITE, 0xff17645c, () -> open(item.optString("sourceUrl"))));
                links.addView(button("License", Color.WHITE, 0xff17645c, () -> open(item.optString("licenseUrl"))));
                add(entries, links, 12);
            }
            new AlertDialog.Builder(this).setTitle("Audio credits").setView(credits).setPositiveButton("Done", null).show();
        } catch (Exception problem) { dialog("Audio credits", "The audio credits could not be loaded."); }
    }

    private void open(String url) {
        try { startActivity(new Intent(Intent.ACTION_VIEW, Uri.parse(url))); }
        catch (ActivityNotFoundException unavailable) { dialog("Link unavailable", url); }
    }

    private void begin(boolean preview, JSONArray rates) {
        comparison = null;
        JSONArray pattern = new JSONArray();
        try {
            for (int i = 0; i < PART_KEYS.length; i++) pattern.put(pref(PART_KEYS[i], PART_DEFAULTS[i]) / 10.0);
        } catch (JSONException impossible) { throw new IllegalStateException(impossible); }
        session.begin(calibrating && !preview, preview, pattern, pref("minutes", 5), rates, new SessionService.Settings(
                TONE_IDS[pref("tone", 0)], BACKGROUND_IDS[pref("background", 0)], pref("level", 35) / 100.0,
                preferences.getBoolean("chime", false)));
        if (session.active) scroll.smoothScrollTo(0, 0);
    }

    private void connectStrap() {
        String[] permissions = {Manifest.permission.BLUETOOTH_SCAN, Manifest.permission.BLUETOOTH_CONNECT};
        if (checkSelfPermission(permissions[0]) == PackageManager.PERMISSION_GRANTED
                && checkSelfPermission(permissions[1]) == PackageManager.PERMISSION_GRANTED) session.connect();
        else requestPermissions(permissions, 1);
    }

    @Override public void onRequestPermissionsResult(int request, String[] permissions, int[] grants) {
        super.onRequestPermissionsResult(request, permissions, grants);
        if (request != 1 || session == null) return;
        if (grants.length == 2 && grants[0] == PackageManager.PERMISSION_GRANTED
                && grants[1] == PackageManager.PERMISSION_GRANTED) session.connect();
        else dialog("Nearby devices", "Allow Nearby devices access to connect the Polar strap.");
    }

    private int pref(String key, int fallback) { return preferences.getInt(key, fallback); }
    private void store(String key, int value) { preferences.edit().putInt(key, value).apply(); }
    private String part(int index) {
        return String.format(Locale.US, "%.1f s", pref(PART_KEYS[index], PART_DEFAULTS[index]) / 10.0);
    }
    private String patternSummary() {
        String[] names = {"in", "hold", "out", "hold"};
        StringBuilder result = new StringBuilder();
        for (int i = 0; i < names.length; i++) {
            if (pref(PART_KEYS[i], PART_DEFAULTS[i]) == 0) continue;
            if (result.length() > 0) result.append(" · ");
            result.append(part(i)).append(' ').append(names[i]);
        }
        return result.toString();
    }

    private void option(LinearLayout parent, String label, String key, String[] values) {
        add(parent, button(label + " · " + values[pref(key, 0)], palette.page, palette.ink,
                () -> choose(label, values, pref(key, 0), value -> {
                    store(key, value);
                    build();
                    refresh();
                })), 4);
    }

    private void choose(String title, String[] choices, int selected, IntConsumer action) {
        new AlertDialog.Builder(this).setTitle(title).setSingleChoiceItems(choices, selected, (dialog, value) -> {
            dialog.dismiss();
            action.accept(value);
        }).setNegativeButton("Cancel", null).show();
    }

    private void dialog(String title, String message) {
        new AlertDialog.Builder(this).setTitle(title).setMessage(message).setPositiveButton("Done", null).show();
    }

    private void toggle(LinearLayout parent, String label, String key, boolean initial) {
        Switch control = new Switch(this);
        control.setText(label);
        control.setTextColor(palette.ink);
        control.setMinHeight(dp(48));
        control.setChecked(preferences.getBoolean(key, initial));
        control.setOnCheckedChangeListener((view, value) -> preferences.edit().putBoolean(key, value).apply());
        add(parent, control, 0);
    }

    private void slider(LinearLayout parent, String label, String key, int min, int max, int fallback, int color, String unit) {
        TextView value = text(label + " · " + pref(key, fallback) + unit, 15, color, false);
        add(parent, value, 2);
        SeekBar slider = new SeekBar(this);
        slider.setMax(max - min);
        slider.setProgress(pref(key, fallback) - min);
        slider.setContentDescription(label);
        ColorStateList tint = ColorStateList.valueOf(color == Color.WHITE ? palette.primary : palette.accent);
        slider.setThumbTintList(tint);
        slider.setProgressTintList(tint);
        slider.setMinHeight(dp(48));
        slider.setOnSeekBarChangeListener(new SeekBar.OnSeekBarChangeListener() {
            @Override public void onStartTrackingTouch(SeekBar bar) {}
            @Override public void onStopTrackingTouch(SeekBar bar) {}
            @Override public void onProgressChanged(SeekBar bar, int progress, boolean user) {
                if (!user) return;
                store(key, progress + min);
                value.setText(label + " · " + (progress + min) + unit);
            }
        });
        add(parent, slider, 5);
    }

    private LinearLayout section(String title) {
        LinearLayout card = card(content, palette.card);
        TextView heading = text(title, 19, palette.ink, true);
        heading.setAccessibilityHeading(true);
        add(card, heading, 8);
        return card;
    }

    private LinearLayout card(LinearLayout parent, int color) {
        LinearLayout card = vertical();
        card.setPadding(dp(17), dp(16), dp(17), dp(16));
        card.setBackground(shape(color, 20));
        add(parent, card, 14);
        return card;
    }

    private Button primary(String label, Runnable action) {
        return button(label, palette.primary, palette.primaryInk, action);
    }

    private Button secondary(String label, Runnable action) {
        return button(label, palette.secondary, Color.WHITE, action);
    }

    private Button button(String label, int background, int foreground, Runnable action) {
        Button button = new Button(this);
        button.setText(label);
        button.setTextColor(new ColorStateList(new int[][]{new int[]{-android.R.attr.state_enabled}, new int[0]},
                new int[]{(foreground & 0x00ffffff) | 0x70000000, foreground}));
        button.setAllCaps(false);
        button.setTextSize(15);
        button.setTypeface(Typeface.DEFAULT, Typeface.BOLD);
        button.setMinHeight(dp(48));
        button.setPadding(dp(13), dp(8), dp(13), dp(8));
        button.setBackground(new RippleDrawable(ColorStateList.valueOf(0x25000000), shape(background, 12), null));
        button.setOnClickListener(view -> action.run());
        return button;
    }

    private GradientDrawable shape(int color, int radius) {
        GradientDrawable drawable = new GradientDrawable();
        drawable.setColor(color);
        drawable.setCornerRadius(dp(radius));
        return drawable;
    }

    private TextView text(String label, int size, int color, boolean bold) {
        TextView view = new TextView(this);
        view.setText(label);
        view.setTextSize(size);
        view.setTextColor(color);
        if (bold) view.setTypeface(Typeface.DEFAULT, Typeface.BOLD);
        return view;
    }

    private LinearLayout vertical() {
        LinearLayout view = new LinearLayout(this);
        view.setOrientation(LinearLayout.VERTICAL);
        return view;
    }

    private LinearLayout row() {
        LinearLayout view = new LinearLayout(this);
        view.setGravity(Gravity.CENTER_VERTICAL);
        return view;
    }

    private void add(LinearLayout parent, View child, int bottom) { add(parent, child, bottom, -2); }
    private void add(LinearLayout parent, View child, int bottom, int height) {
        LinearLayout.LayoutParams parameters = new LinearLayout.LayoutParams(-1, height);
        parameters.bottomMargin = dp(bottom);
        parent.addView(child, parameters);
    }
    private int dp(float value) { return Math.round(value * getResources().getDisplayMetrics().density); }

    private final class BreathDial extends View {
        private final JSONArray pattern;
        private final RectF circle = new RectF();
        private final Paint paint = new Paint(Paint.ANTI_ALIAS_FLAG);
        private final DashPathEffect dashed = new DashPathEffect(new float[]{dp(3), dp(4)}, 0);

        BreathDial(JSONArray pattern) {
            super(MainActivity.this);
            this.pattern = pattern;
            setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO);
        }

        @Override protected void onSizeChanged(int width, int height, int oldWidth, int oldHeight) {
            float radius = Math.min(width, height) / 2f;
            if (radius > 0) {
                gradient = new RadialGradient(width * .33f, height * .27f, radius * 1.4f,
                        palette.orb, palette.pacer, Shader.TileMode.CLAMP);
            }
        }

        private Shader gradient;

        @Override protected void onDraw(Canvas canvas) {
            float cx = getWidth() / 2f, cy = getHeight() / 2f;
            float radius = Math.min(cx, cy) - dp(11);
            if (radius <= 0) return;
            double total = 0;
            for (int i = 0; i < pattern.length(); i++) total += pattern.optDouble(i, 0);
            paint.setStyle(Paint.Style.FILL);
            paint.setShader(gradient);
            paint.setColor(Color.WHITE);
            canvas.drawCircle(cx, cy, radius * .76f, paint);
            paint.setShader(null);
            paint.setStyle(Paint.Style.STROKE);
            paint.setStrokeWidth(dp(1));
            paint.setColor(palette.orb);
            canvas.drawCircle(cx, cy, radius * .76f, paint);
            if (total <= 0) {
                paint.setColor((palette.muted & 0x00ffffff) | 0x70000000);
                canvas.drawCircle(cx, cy, radius, paint);
                paint.setPathEffect(dashed);
                canvas.drawCircle(cx, cy, radius * .88f, paint);
                paint.setPathEffect(null);
                return;
            }
            circle.set(cx - radius, cy - radius, cx + radius, cy + radius);
            float angle = -90;
            paint.setStyle(Paint.Style.STROKE);
            paint.setStrokeWidth(dp(8));
            for (int i = 0; i < pattern.length(); i++) {
                float sweep = (float) (pattern.optDouble(i, 0) * 360 / total);
                if (sweep <= 0) continue;
                float gap = Math.min(.8f, sweep / 6);
                paint.setColor(i % 2 == 1 ? 0x66ffffff : palette.primary);
                if (i == 2) paint.setAlpha(160);
                canvas.drawArc(circle, angle + gap, sweep - 2 * gap, false, paint);
                angle += sweep;
            }
            if (!android.animation.ValueAnimator.areAnimatorsEnabled()) return;
            double position = session.progress * Math.PI * 2;
            paint.setStyle(Paint.Style.FILL);
            paint.setColor(Color.WHITE);
            canvas.drawCircle(cx + radius * (float) Math.sin(position), cy - radius * (float) Math.cos(position), dp(6), paint);
        }
    }


    private final class HeartChart extends View {
        private final Paint paint = new Paint(Paint.ANTI_ALIAS_FLAG);

        HeartChart() {
            super(MainActivity.this);
            setContentDescription("Live heart rate and HRV chart");
        }

        @Override protected void onDraw(Canvas canvas) {
            paint.setColor(0x40ffffff);
            paint.setStrokeWidth(dp(1));
            for (int i = 0; i <= 4; i++) {
                float y = dp(3) + (getHeight() - dp(6)) * i / 4f;
                canvas.drawLine(0, y, getWidth(), y, paint);
            }
            series(canvas, "hr", "hrSegment", palette.primary);
            series(canvas, "hrv", "hrvSegment", palette.trace);
        }

        private void series(Canvas canvas, String key, String segment, int color) {
            double minimum = Double.POSITIVE_INFINITY, maximum = Double.NEGATIVE_INFINITY;
            for (JSONObject point : session.trace) {
                double value = point.optDouble(key);
                if (!Double.isFinite(value)) continue;
                minimum = Math.min(minimum, value);
                maximum = Math.max(maximum, value);
            }
            if (!Double.isFinite(minimum)) return;
            double spread = Math.max(maximum - minimum, 5);
            double middle = (minimum + maximum) / 2;
            double low = middle - spread * .55;
            double high = middle + spread * .55;
            double duration = Math.max(1, session.current().optDouble("seconds", 1));
            float priorX = 0, priorY = 0;
            int priorSegment = -1;
            paint.setColor(color);
            paint.setStrokeWidth(dp(2));
            for (JSONObject point : session.trace) {
                double value = point.optDouble(key);
                if (!Double.isFinite(value)) {
                    priorSegment = -1;
                    continue;
                }
                int currentSegment = point.optInt(segment);
                float x = (float) (getWidth() * point.optDouble("t", 0) / duration);
                float y = (float) (getHeight() * (high - value) / (high - low));
                if (priorSegment == currentSegment) canvas.drawLine(priorX, priorY, x, y, paint);
                else canvas.drawCircle(x, y, dp(2), paint);
                priorX = x;
                priorY = y;
                priorSegment = currentSegment;
            }
        }
    }
}
