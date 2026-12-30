package org.analine.bridge;

import java.util.ArrayList;
import java.util.Iterator;
import java.util.List;
import java.util.Map;
import java.util.UUID;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.ConcurrentLinkedQueue;
import java.util.concurrent.atomic.AtomicBoolean;
import java.util.concurrent.atomic.AtomicInteger;
import java.util.function.Consumer;
import javax.sound.sampled.AudioFormat;
import javax.sound.sampled.AudioSystem;
import javax.sound.sampled.DataLine;
import javax.sound.sampled.LineUnavailableException;
import javax.sound.sampled.Mixer;
import javax.sound.sampled.SourceDataLine;
import javax.sound.sampled.TargetDataLine;

/**
 * Pure-JDK 48 kHz PCM16LE microphone capture (mono) and 3D world-space speaker mixer (stereo).
 * Supports multiple simultaneous radio blocks in the world with live distance attenuation & panning,
 * plus input/output mixer selection and graceful fallback on headless servers.
 */
public final class BridgeVoiceAudio {
    @FunctionalInterface
    public interface SpatialGainProvider {
        /**
         * Returns {leftGain, rightGain} in [0..1] for the given radio block,
         * or null if the block is inaudible (out of range, powered off, unloaded, or wrong dimension).
         */
        float[] gainFor(UUID deviceId);
    }

    public static final String DEFAULT_DEVICE = "Default";
    public static final float SAMPLE_RATE = 48_000.0f;
    public static final int FRAME_SAMPLES = 960; // 20 ms at 48 kHz
    public static final int FRAME_BYTES = FRAME_SAMPLES * 2;
    public static final int STEREO_FRAME_BYTES = FRAME_SAMPLES * 4;
    private static final int MAX_QUEUED_FRAMES_PER_SOURCE = 6;

    private static final AudioFormat CAPTURE_FORMAT = new AudioFormat(SAMPLE_RATE, 16, 1, true, false);
    private static final AudioFormat PLAYBACK_FORMAT = new AudioFormat(SAMPLE_RATE, 16, 2, true, false);

    private final AtomicBoolean capturing = new AtomicBoolean(false);
    private final AtomicBoolean mixerRunning = new AtomicBoolean(false);
    private final AtomicInteger txSeq = new AtomicInteger(0);
    private final Object playLock = new Object();
    private final ConcurrentHashMap<UUID, ConcurrentLinkedQueue<short[]>> rxQueues = new ConcurrentHashMap<>();
    private final ConcurrentLinkedQueue<short[]> heardForMicQueue = new ConcurrentLinkedQueue<>();

    private volatile String inputDevice = DEFAULT_DEVICE;
    private volatile String outputDevice = DEFAULT_DEVICE;
    private volatile UUID activeTxDevice;
    private volatile UUID activeRxDevice;
    private volatile SpatialGainProvider spatialGainProvider;
    private volatile Thread captureThread;
    private volatile Thread mixerThread;
    private volatile TargetDataLine micLine;
    private volatile SourceDataLine speakerLine;

    public static List<String> listInputDevices() {
        return listDevices(TargetDataLine.class, CAPTURE_FORMAT);
    }

    public static List<String> listOutputDevices() {
        return listDevices(SourceDataLine.class, PLAYBACK_FORMAT);
    }

    private static List<String> listDevices(Class<?> lineClass, AudioFormat fmt) {
        List<String> out = new ArrayList<>();
        out.add(DEFAULT_DEVICE);
        DataLine.Info info = new DataLine.Info(lineClass, fmt);
        try {
            for (Mixer.Info mi : AudioSystem.getMixerInfo()) {
                Mixer m = AudioSystem.getMixer(mi);
                if (m.isLineSupported(info) && !out.contains(mi.getName())) {
                    out.add(mi.getName());
                }
            }
        } catch (Exception ignored) {
        }
        return out;
    }

    public String inputDevice() {
        return inputDevice;
    }

    public String outputDevice() {
        return outputDevice;
    }

    public void setInputDevice(String name) {
        inputDevice = (name == null || name.isBlank()) ? DEFAULT_DEVICE : name.trim();
    }

    public void setOutputDevice(String name) {
        String normalized = (name == null || name.isBlank()) ? DEFAULT_DEVICE : name.trim();
        if (!normalized.equals(outputDevice)) {
            outputDevice = normalized;
            closeSpeaker();
        }
    }

    public void setSpatialGainProvider(SpatialGainProvider provider) {
        this.spatialGainProvider = provider;
    }

    public void startCapture(UUID txDeviceId, Consumer<AlmpAudioFrame> frameSink) {
        if (txDeviceId == null || frameSink == null) {
            return;
        }
        if (capturing.get() && txDeviceId.equals(activeTxDevice)) {
            return;
        }
        stopCapture();
        activeTxDevice = txDeviceId;
        capturing.set(true);
        Thread t = new Thread(() -> captureLoop(txDeviceId, frameSink), "analine-voice-tx");
        t.setDaemon(true);
        captureThread = t;
        t.start();
    }

    public void stopCapture() {
        capturing.set(false);
        activeTxDevice = null;
        TargetDataLine line = micLine;
        micLine = null;
        if (line != null) {
            try {
                line.stop();
                line.close();
            } catch (Exception ignored) {
            }
        }
        Thread t = captureThread;
        captureThread = null;
        if (t != null) {
            t.interrupt();
        }
    }

    public void setMonitoringRx(UUID rxDeviceId) {
        activeRxDevice = rxDeviceId;
        if (rxDeviceId == null && spatialGainProvider == null) {
            closeSpeaker();
        }
    }

    public void playRxFrame(AlmpAudioFrame frame) {
        if (frame == null || frame.frameType() != AlmpAudioFrame.FRAME_RX_DEMOD_AUDIO) {
            return;
        }
        byte[] pcm = frame.payload();
        if (pcm.length < 2) {
            return;
        }
        UUID devId = frame.deviceId();
        SpatialGainProvider provider = this.spatialGainProvider;
        if (provider != null) {
            float[] gain = provider.gainFor(devId);
            if (gain == null || (gain[0] <= 0.0005f && gain[1] <= 0.0005f)) {
                return;
            }
        } else {
            UUID target = activeRxDevice;
            if (target == null || !target.equals(devId)) {
                return;
            }
        }

        int samples = pcm.length / 2;
        short[] mono = new short[samples];
        for (int i = 0; i < samples; i++) {
            int lo = pcm[i * 2] & 0xFF;
            int hi = pcm[i * 2 + 1];
            mono[i] = (short) ((hi << 8) | lo);
        }

        ConcurrentLinkedQueue<short[]> q = rxQueues.computeIfAbsent(devId, k -> new ConcurrentLinkedQueue<>());
        while (q.size() >= MAX_QUEUED_FRAMES_PER_SOURCE) {
            q.poll();
        }
        q.offer(mono);
        ensureMixerStarted();
    }

    public void shutdown() {
        stopCapture();
        activeRxDevice = null;
        rxQueues.clear();
        heardForMicQueue.clear();
        mixerRunning.set(false);
        Thread mt = mixerThread;
        mixerThread = null;
        if (mt != null) {
            mt.interrupt();
        }
        closeSpeaker();
    }

    private void ensureMixerStarted() {
        if (mixerRunning.compareAndSet(false, true)) {
            Thread t = new Thread(this::mixerLoop, "analine-world-audio");
            t.setDaemon(true);
            mixerThread = t;
            t.start();
        }
    }

    private void mixerLoop() {
        float[] mixL = new float[FRAME_SAMPLES];
        float[] mixR = new float[FRAME_SAMPLES];
        byte[] stereoBytes = new byte[STEREO_FRAME_BYTES];
        int idleTicks = 0;

        try {
            while (mixerRunning.get()) {
                java.util.Arrays.fill(mixL, 0.0f);
                java.util.Arrays.fill(mixR, 0.0f);
                int maxSamples = 0;
                boolean anyAudible = false;

                SpatialGainProvider provider = this.spatialGainProvider;
                UUID fallbackRx = this.activeRxDevice;

                Iterator<Map.Entry<UUID, ConcurrentLinkedQueue<short[]>>> it = rxQueues.entrySet().iterator();
                while (it.hasNext()) {
                    Map.Entry<UUID, ConcurrentLinkedQueue<short[]>> entry = it.next();
                    short[] frame = entry.getValue().poll();
                    if (frame == null) {
                        continue;
                    }
                    float gL;
                    float gR;
                    if (provider != null) {
                        float[] g = provider.gainFor(entry.getKey());
                        if (g == null || (g[0] <= 0.0005f && g[1] <= 0.0005f)) {
                            continue;
                        }
                        gL = g[0];
                        gR = g[1];
                    } else if (fallbackRx != null && fallbackRx.equals(entry.getKey())) {
                        gL = 1.0f;
                        gR = 1.0f;
                    } else {
                        continue;
                    }
                    int count = Math.min(frame.length, FRAME_SAMPLES);
                    for (int i = 0; i < count; i++) {
                        float s = frame[i];
                        mixL[i] += s * gL;
                        mixR[i] += s * gR;
                    }
                    if (count > maxSamples) {
                        maxSamples = count;
                    }
                    anyAudible = true;
                }

                if (!anyAudible) {
                    idleTicks++;
                    if (idleTicks >= 100) { // ~2 seconds of silence -> close speaker & park thread
                        closeSpeaker();
                        rxQueues.entrySet().removeIf(e -> e.getValue().isEmpty());
                        if (rxQueues.isEmpty()) {
                            break;
                        }
                        idleTicks = 0;
                    }
                    try {
                        Thread.sleep(20L);
                    } catch (InterruptedException ignored) {
                        break;
                    }
                    continue;
                }

                idleTicks = 0;
                int outSamples = maxSamples > 0 ? maxSamples : FRAME_SAMPLES;
                short[] heardMono = capturing.get() ? new short[outSamples] : null;
                for (int i = 0; i < outSamples; i++) {
                    int sL = Math.max(-32768, Math.min(32767, Math.round(mixL[i])));
                    int sR = Math.max(-32768, Math.min(32767, Math.round(mixR[i])));
                    if (heardMono != null) {
                        heardMono[i] = (short) ((sL + sR) >> 1);
                    }
                    int idx = i * 4;
                    stereoBytes[idx] = (byte) (sL & 0xFF);
                    stereoBytes[idx + 1] = (byte) ((sL >> 8) & 0xFF);
                    stereoBytes[idx + 2] = (byte) (sR & 0xFF);
                    stereoBytes[idx + 3] = (byte) ((sR >> 8) & 0xFF);
                }
                if (heardMono != null) {
                    while (heardForMicQueue.size() >= MAX_QUEUED_FRAMES_PER_SOURCE) {
                        heardForMicQueue.poll();
                    }
                    heardForMicQueue.offer(heardMono);
                }

                synchronized (playLock) {
                    try {
                        SourceDataLine line = speakerLine;
                        if (line == null || !line.isOpen()) {
                            line = openSourceLine();
                            if (line == null) {
                                Thread.sleep(20L);
                                continue;
                            }
                            line.open(PLAYBACK_FORMAT, STEREO_FRAME_BYTES * 8);
                            line.start();
                            speakerLine = line;
                        }
                        line.write(stereoBytes, 0, outSamples * 4);
                    } catch (Exception ignored) {
                        closeSpeaker();
                    }
                }
            }
        } finally {
            mixerRunning.set(false);
            if (!rxQueues.isEmpty() && (spatialGainProvider != null || activeRxDevice != null)) {
                boolean hasPending = false;
                for (ConcurrentLinkedQueue<short[]> q : rxQueues.values()) {
                    if (!q.isEmpty()) {
                        hasPending = true;
                        break;
                    }
                }
                if (hasPending) {
                    ensureMixerStarted();
                }
            }
        }
    }

    private TargetDataLine openTargetLine() throws LineUnavailableException {
        DataLine.Info info = new DataLine.Info(TargetDataLine.class, CAPTURE_FORMAT);
        String chosen = inputDevice;
        if (chosen != null && !DEFAULT_DEVICE.equals(chosen)) {
            for (Mixer.Info mi : AudioSystem.getMixerInfo()) {
                if (chosen.equals(mi.getName())) {
                    Mixer m = AudioSystem.getMixer(mi);
                    if (m.isLineSupported(info)) {
                        return (TargetDataLine) m.getLine(info);
                    }
                }
            }
        }
        return AudioSystem.isLineSupported(info) ? (TargetDataLine) AudioSystem.getLine(info) : null;
    }

    private SourceDataLine openSourceLine() throws LineUnavailableException {
        DataLine.Info info = new DataLine.Info(SourceDataLine.class, PLAYBACK_FORMAT);
        String chosen = outputDevice;
        if (chosen != null && !DEFAULT_DEVICE.equals(chosen)) {
            for (Mixer.Info mi : AudioSystem.getMixerInfo()) {
                if (chosen.equals(mi.getName())) {
                    Mixer m = AudioSystem.getMixer(mi);
                    if (m.isLineSupported(info)) {
                        return (SourceDataLine) m.getLine(info);
                    }
                }
            }
        }
        return AudioSystem.isLineSupported(info) ? (SourceDataLine) AudioSystem.getLine(info) : null;
    }

    private void closeSpeaker() {
        synchronized (playLock) {
            SourceDataLine line = speakerLine;
            speakerLine = null;
            if (line != null) {
                try {
                    line.stop();
                    line.flush();
                    line.close();
                } catch (Exception ignored) {
                }
            }
        }
    }

    private void captureLoop(UUID txDeviceId, Consumer<AlmpAudioFrame> frameSink) {
        TargetDataLine line = null;
        heardForMicQueue.clear();
        try {
            try {
                line = openTargetLine();
                if (line != null) {
                    line.open(CAPTURE_FORMAT, FRAME_BYTES * 6);
                    line.start();
                    micLine = line;
                }
            } catch (Exception ignored) {
                line = null;
            }
            byte[] buf = new byte[FRAME_BYTES];
            boolean first = true;
            while (capturing.get()) {
                int read;
                if (line != null) {
                    read = 0;
                    while (read < buf.length && capturing.get()) {
                        int n = line.read(buf, read, buf.length - read);
                        if (n <= 0) break;
                        read += n;
                    }
                    if (read <= 0 || !capturing.get()) break;
                } else {
                    // No physical microphone available: still transmit in-world heard radio audio
                    java.util.Arrays.fill(buf, (byte) 0);
                    read = FRAME_BYTES;
                    try {
                        Thread.sleep(20L);
                    } catch (InterruptedException ignored) {
                        break;
                    }
                    if (!capturing.get()) break;
                }
                byte[] chunk = read == buf.length ? buf.clone() : java.util.Arrays.copyOf(buf, read);
                short[] heard = heardForMicQueue.poll();
                if (heard != null) {
                    int samples = Math.min(chunk.length / 2, heard.length);
                    for (int i = 0; i < samples; i++) {
                        int lo = chunk[i * 2] & 0xFF;
                        int hi = chunk[i * 2 + 1];
                        int micSample = (short) ((hi << 8) | lo);
                        int mixed = Math.max(-32768, Math.min(32767, micSample + heard[i]));
                        chunk[i * 2] = (byte) (mixed & 0xFF);
                        chunk[i * 2 + 1] = (byte) ((mixed >> 8) & 0xFF);
                    }
                }
                int flags = first ? AlmpAudioFrame.FLAG_DISCONTINUITY : 0;
                first = false;
                long sample = System.currentTimeMillis() * 48L;
                frameSink.accept(new AlmpAudioFrame(
                        AlmpAudioFrame.FRAME_TX_LIVE_AUDIO,
                        AlmpAudioFrame.CODEC_PCM_S16LE,
                        flags,
                        txDeviceId,
                        txSeq.getAndIncrement(),
                        sample,
                        chunk
                ));
            }
        } catch (Exception ignored) {
        } finally {
            heardForMicQueue.clear();
            if (line != null) {
                try {
                    line.stop();
                    line.close();
                } catch (Exception ignored) {
                }
            }
            capturing.set(false);
        }
    }
}
