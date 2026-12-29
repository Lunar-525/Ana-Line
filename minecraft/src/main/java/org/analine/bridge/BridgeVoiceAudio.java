package org.analine.bridge;

import java.util.UUID;
import java.util.concurrent.atomic.AtomicBoolean;
import java.util.concurrent.atomic.AtomicInteger;
import java.util.function.Consumer;
import javax.sound.sampled.AudioFormat;
import javax.sound.sampled.AudioSystem;
import javax.sound.sampled.DataLine;
import javax.sound.sampled.SourceDataLine;
import javax.sound.sampled.TargetDataLine;

/**
 * Pure-JDK 48 kHz mono PCM16LE microphone capture & speaker playback for Minecraft PTT voice.
 * Fails gracefully when running on headless servers without audio hardware.
 */
public final class BridgeVoiceAudio {
    public static final float SAMPLE_RATE = 48_000.0f;
    public static final int FRAME_SAMPLES = 960; // 20 ms at 48 kHz
    public static final int FRAME_BYTES = FRAME_SAMPLES * 2;
    private static final AudioFormat FORMAT = new AudioFormat(SAMPLE_RATE, 16, 1, true, false);

    private final AtomicBoolean capturing = new AtomicBoolean(false);
    private final AtomicInteger txSeq = new AtomicInteger(0);
    private final Object playLock = new Object();

    private volatile UUID activeTxDevice;
    private volatile UUID activeRxDevice;
    private volatile Thread captureThread;
    private volatile TargetDataLine micLine;
    private volatile SourceDataLine speakerLine;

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
        if (rxDeviceId == null) {
            closeSpeaker();
        }
    }

    public void playRxFrame(AlmpAudioFrame frame) {
        if (frame == null || frame.frameType() != AlmpAudioFrame.FRAME_RX_DEMOD_AUDIO) {
            return;
        }
        UUID target = activeRxDevice;
        if (target == null || !target.equals(frame.deviceId())) {
            return;
        }
        byte[] pcm = frame.payload();
        if (pcm.length == 0) {
            return;
        }
        synchronized (playLock) {
            try {
                SourceDataLine line = speakerLine;
                if (line == null || !line.isOpen()) {
                    DataLine.Info info = new DataLine.Info(SourceDataLine.class, FORMAT);
                    if (!AudioSystem.isLineSupported(info)) {
                        return;
                    }
                    line = (SourceDataLine) AudioSystem.getLine(info);
                    line.open(FORMAT, FRAME_BYTES * 8);
                    line.start();
                    speakerLine = line;
                }
                line.write(pcm, 0, pcm.length);
            } catch (Exception ignored) {
                closeSpeaker();
            }
        }
    }

    public void shutdown() {
        stopCapture();
        activeRxDevice = null;
        closeSpeaker();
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
        try {
            DataLine.Info info = new DataLine.Info(TargetDataLine.class, FORMAT);
            if (!AudioSystem.isLineSupported(info)) {
                capturing.set(false);
                return;
            }
            line = (TargetDataLine) AudioSystem.getLine(info);
            line.open(FORMAT, FRAME_BYTES * 6);
            line.start();
            micLine = line;
            byte[] buf = new byte[FRAME_BYTES];
            boolean first = true;
            while (capturing.get()) {
                int read = 0;
                while (read < buf.length && capturing.get()) {
                    int n = line.read(buf, read, buf.length - read);
                    if (n <= 0) break;
                    read += n;
                }
                if (read <= 0 || !capturing.get()) break;
                byte[] chunk = read == buf.length ? buf.clone() : java.util.Arrays.copyOf(buf, read);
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
