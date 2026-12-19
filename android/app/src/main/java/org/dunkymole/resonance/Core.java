package org.dunkymole.resonance;

import android.content.res.AssetManager;
import com.hyprmx.android.jsengine.JSEngineContext;
import com.hyprmx.android.jsengine.JavaScriptObject;
import org.json.JSONArray;
import org.json.JSONObject;
import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.nio.charset.StandardCharsets;
import java.util.HashSet;
import java.util.Set;

final class Core implements AutoCloseable {
    static final int SAMPLE_RATE = 12000;
    private final AssetManager assets;
    private final JSEngineContext engine;
    private final Set<String> installed = new HashSet<>();

    Core(AssetManager assets) throws IOException {
        this.assets = assets;
        engine = JSEngineContext.create();
        try {
            for (String asset : new String[]{"core.js", "live.js"}) engine.evaluate(text(asset), asset);
        } catch (IOException | RuntimeException problem) {
            close();
            throw problem;
        }
    }

    @Override public void close() { engine.close(); }

    private byte[] read(String path) throws IOException {
        try (InputStream stream = assets.open(path)) {
            ByteArrayOutputStream data = new ByteArrayOutputStream();
            byte[] buffer = new byte[8192];
            for (int count; (count = stream.read(buffer)) != -1;) data.write(buffer, 0, count);
            return data.toByteArray();
        }
    }

    String text(String path) throws IOException {
        return new String(read(path), StandardCharsets.UTF_8);
    }

    short[] recording(String name) throws IOException {
        if (name.equals("off")) return new short[]{0};
        byte[] data = read("Sounds/" + name + ".pcm");
        short[] samples = new short[data.length / 2];
        ByteBuffer.wrap(data).order(ByteOrder.LITTLE_ENDIAN).asShortBuffer().get(samples);
        return samples;
    }

    Object call(String name, Object... arguments) {
        Object[] values = arguments.clone();
        for (int i = 0; i < values.length; i++) {
            if (values[i] instanceof JSONArray || values[i] instanceof JSONObject) {
                values[i] = engine.evaluate("(" + values[i] + ")");
            }
        }
        return engine.getGlobalObject().callProperty(name, values);
    }

    String json(Object value) {
        return value instanceof JavaScriptObject object ? object.stringify() : String.valueOf(value);
    }

    private short[] cycle(JSONArray pattern, String tone) throws Exception {
        JSONArray recordings = new JSONArray(json(call("guidanceRecordings", tone)));
        for (int i = 0; i < recordings.length(); i++) {
            String name = recordings.getString(i);
            if (installed.contains(name)) continue;
            JSONArray values = new JSONArray();
            for (short value : recording(name)) values.put(value);
            call("installSound", name, values);
            installed.add(name);
        }
        JSONArray samples = new JSONArray(json(call("cycle", pattern, tone)));
        short[] result = new short[samples.length()];
        for (int i = 0; i < result.length; i++) result[i] = (short) samples.getInt(i);
        return result;
    }

    void render(java.io.File file, JSONArray pattern, String tone, short[] bed,
                             double level, double seconds, long offset) throws Exception {
        short[] cue = pattern == null ? new short[]{0} : cycle(pattern, tone);
        writeWave(file, cue, bed, level, (int) Math.round(seconds * SAMPLE_RATE), offset);
    }

    static void writeWave(java.io.File file, short[] cue, short[] bed, double level, int count, long offset)
            throws IOException {
        try (var stream = new java.io.BufferedOutputStream(new java.io.FileOutputStream(file))) {
            ByteBuffer buffer = ByteBuffer.allocate(16384).order(ByteOrder.LITTLE_ENDIAN);
            buffer.put("RIFF".getBytes(StandardCharsets.US_ASCII)).putInt(count * 2 + 36);
            buffer.put("WAVEfmt ".getBytes(StandardCharsets.US_ASCII)).putInt(16).putShort((short) 1)
                    .putShort((short) 1).putInt(SAMPLE_RATE).putInt(SAMPLE_RATE * 2)
                    .putShort((short) 2).putShort((short) 16);
            buffer.put("data".getBytes(StandardCharsets.US_ASCII)).putInt(count * 2);
            for (int i = 0; i < count; i++) {
                double gain = smooth(i / 300.0) * smooth((count - 1 - i) / 2160.0);
                int value = (int) (cue[i % cue.length] * gain)
                        + (int) (level * bed[(int) ((offset + i) % bed.length)]);
                buffer.putShort((short) Math.max(Short.MIN_VALUE, Math.min(Short.MAX_VALUE, value)));
                if (buffer.remaining() < 2) {
                    stream.write(buffer.array(), 0, buffer.position());
                    buffer.clear();
                }
            }
            stream.write(buffer.array(), 0, buffer.position());
        }
    }

    private static double smooth(double value) {
        double t = Math.max(0, Math.min(1, value));
        return t * t * (3 - 2 * t);
    }
}
