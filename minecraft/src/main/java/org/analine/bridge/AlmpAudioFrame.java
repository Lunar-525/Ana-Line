package org.analine.bridge;

import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.util.Objects;
import java.util.UUID;

/**
 * 40-byte little-endian ALMP binary audio frame compatible with ANA-LINE Radio MP & BridgeServer.
 */
public record AlmpAudioFrame(
        int frameType,
        int codec,
        int flags,
        UUID deviceId,
        int seq,
        long serverSample,
        byte[] payload
) {
    public static final int HEADER_SIZE = 40;
    public static final int VERSION = 1;
    public static final int FRAME_TX_LIVE_AUDIO = 1;
    public static final int FRAME_RX_DEMOD_AUDIO = 2;
    public static final int CODEC_PCM_S16LE = 3;
    public static final int FLAG_STEREO = 1;
    public static final int FLAG_DISCONTINUITY = 2;
    public static final int FLAG_EOS = 4;

    public AlmpAudioFrame {
        Objects.requireNonNull(deviceId, "deviceId");
        payload = payload == null ? new byte[0] : payload;
    }

    public ByteBuffer encode() {
        ByteBuffer buf = ByteBuffer.allocate(HEADER_SIZE + payload.length).order(ByteOrder.LITTLE_ENDIAN);
        buf.put((byte) 'A').put((byte) 'L').put((byte) 'M').put((byte) 'P');
        buf.put((byte) VERSION);
        buf.put((byte) frameType);
        buf.put((byte) codec);
        buf.put((byte) flags);
        // RFC 4122 big-endian 16-byte UUID
        buf.order(ByteOrder.BIG_ENDIAN);
        buf.putLong(deviceId.getMostSignificantBits());
        buf.putLong(deviceId.getLeastSignificantBits());
        buf.order(ByteOrder.LITTLE_ENDIAN);
        buf.putInt(seq);
        buf.putLong(serverSample);
        buf.putInt(payload.length);
        buf.put(payload);
        buf.flip();
        // Reset to default BIG_ENDIAN so JDK HttpClient WebSocket's 64-bit Frame.Masker does not byte-swap words.
        buf.order(ByteOrder.BIG_ENDIAN);
        return buf;
    }

    public static AlmpAudioFrame decode(byte[] data) {
        if (data == null || data.length < HEADER_SIZE) {
            return null;
        }
        if (data[0] != 'A' || data[1] != 'L' || data[2] != 'M' || data[3] != 'P') {
            return null;
        }
        if ((data[4] & 0xFF) != VERSION) {
            return null;
        }
        int frameType = data[5] & 0xFF;
        int codec = data[6] & 0xFF;
        int flags = data[7] & 0xFF;
        ByteBuffer bb = ByteBuffer.wrap(data);
        bb.position(8);
        bb.order(ByteOrder.BIG_ENDIAN);
        long msb = bb.getLong();
        long lsb = bb.getLong();
        bb.order(ByteOrder.LITTLE_ENDIAN);
        int seq = bb.getInt();
        long sample = bb.getLong();
        int payloadLen = bb.getInt();
        if (payloadLen < 0 || payloadLen > 65_536 || data.length != HEADER_SIZE + payloadLen) {
            return null;
        }
        byte[] payload = new byte[payloadLen];
        bb.get(payload);
        return new AlmpAudioFrame(frameType, codec, flags, new UUID(msb, lsb), seq, sample, payload);
    }
}
