package org.dunkymole.resonance;

import android.app.Activity;
import android.app.Instrumentation;
import android.os.Bundle;
import org.json.JSONArray;
import org.json.JSONObject;

public final class CoreVerification extends Instrumentation {
    @Override public void onCreate(Bundle arguments) {
        super.onCreate(arguments);
        start();
    }

    @Override public void onStart() {
        Bundle result = new Bundle();
        try (Core core = new Core(getTargetContext().getAssets())) {
            calibrationPlan(core);
            heartRateAndCalibration(core);
            result.putString("stream", "\nPassed Android calibration plan, heart-rate parsing, signal quality, comparison and retest fixtures.\n");
            finish(Activity.RESULT_OK, result);
        } catch (Throwable failure) {
            result.putString("stream", "\n" + android.util.Log.getStackTraceString(failure));
            finish(Activity.RESULT_CANCELED, result);
        }
    }

    private void calibrationPlan(Core core) throws Exception {
        JSONArray stages = new JSONArray(core.json(core.call("plan")));
        int duration = 0;
        int trials = 0;
        for (int i = 0; i < stages.length(); i++) {
            JSONObject stage = stages.getJSONObject(i);
            duration += stage.getInt("seconds");
            if (stage.has("rate")) trials++;
        }
        check(duration == 1260 && trials == 5, "Calibration schedule");
        JSONArray reverse = new JSONArray(core.json(core.call("plan", new JSONArray().put(5).put(6))));
        check(reverse.getJSONObject(2).getInt("rate") == 5 && reverse.getJSONObject(4).getInt("rate") == 6,
                "Reverse retest order");
    }

    private void heartRateAndCalibration(Core core) throws Exception {
        JSONArray payload = new JSONArray().put(22).put(65).put(0).put(4).put(128).put(3);
        JSONObject parsed = new JSONObject(core.json(core.call("parseHR", payload)));
        check(parsed.getInt("bpm") == 65 && parsed.getBoolean("contact")
                && parsed.getJSONArray("rr").toString().equals("[1024,896]"), "Batched heart-rate payload");

        JSONArray packets = new JSONArray();
        JSONArray dropout = new JSONArray();
        double time = 0;
        while (time < 120) {
            long ticks = Math.round(1024 * 60 / (65 + 5 * Math.cos(2 * Math.PI * .1 * time)));
            time += ticks / 1024.0;
            if (time > 120) break;
            JSONObject packet = new JSONObject().put("t", time).put("rr", new JSONArray().put(ticks)).put("contact", true);
            packets.put(packet);
            if (time < 30 || time > 45) dropout.put(packet);
        }
        JSONObject good = new JSONObject(core.json(core.call("analyze", packets, 120, 6)));
        check(good.getBoolean("eligible") && good.getDouble("amplitude") > 8
                && good.getDouble("amplitude") < 12 && good.getDouble("concentration") > .65, "Eligible trial");
        JSONObject gap = new JSONObject(core.json(core.call("analyze", dropout, 120, 6)));
        check(!gap.getBoolean("eligible"), "Dropout quality gate");

        JSONArray stages = new JSONArray().put(trial(6, 10, .8)).put(trial(5, 7, .6));
        JSONObject ratings = new JSONObject().put("6", 4).put("5", 4);
        JSONObject first = new JSONObject().put("localDay", "2026-01-01").put("ratings", ratings).put("stages", stages);
        JSONObject second = new JSONObject(first.toString()).put("localDay", "2026-01-02");
        JSONObject oneDay = new JSONObject(core.json(core.call("compare", new JSONArray().put(first))));
        check(oneDay.isNull("rate") && oneDay.getJSONArray("retest").toString().equals("[5,6]"), "One-day retest");
        JSONObject twoDays = new JSONObject(core.json(core.call("compare", new JSONArray().put(first).put(second))));
        check(twoDays.getInt("rate") == 6, "Repeatable two-day result");
    }

    private static JSONObject trial(int rate, int amplitude, double concentration) throws Exception {
        return new JSONObject().put("rate", rate).put("outcome", "completed").put("analysis",
                new JSONObject().put("eligible", true).put("amplitude", amplitude)
                        .put("concentration", concentration).put("coverage", .99));
    }

    private static void check(boolean condition, String label) {
        if (!condition) throw new AssertionError(label);
    }
}
