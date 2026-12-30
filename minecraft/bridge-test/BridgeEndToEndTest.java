import java.net.URI;
import java.time.Duration;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.UUID;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.ExecutionException;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicReference;
import org.analine.bridge.AlmpAudioFrame;
import org.analine.bridge.AnaLineBridgeClient;
import org.analine.bridge.BridgeConfig;
import org.analine.bridge.BridgeListener;
import org.analine.bridge.BridgeState;
import org.analine.bridge.DevicePos;
import org.analine.bridge.DeviceRecord;
import org.analine.bridge.DeviceTelemetry;
import org.analine.bridge.WelcomeInfo;
import org.analine.bridge.WorldInfo;

/**
 * End-to-end Phase 1 verification: Java 17 SDK <-> Rust BridgeServer over live WebSocket.
 */
public final class BridgeEndToEndTest {
    public static void main(String[] args) throws Exception {
        if (args.length < 3) {
            System.err.println("Usage: BridgeEndToEndTest <wsUrl> <authToken> <serverBinaryPath> <port>");
            System.exit(2);
        }
        URI endpoint = URI.create(args[0]);
        String token = args[1];
        String serverBin = args[2];
        int port = Integer.parseInt(args[3]);

        // 1. Incompatible protocol version rejected cleanly
        try (AnaLineBridgeClient badProto = new AnaLineBridgeClient(
                BridgeConfig.builder(endpoint)
                        .authToken(token)
                        .protocolRange(9, 10)
                        .autoReconnect(false)
                        .build())) {
            try {
                badProto.connect().get(5, TimeUnit.SECONDS);
                throw new AssertionError("Expected UNSUPPORTED_PROTOCOL failure");
            } catch (ExecutionException expected) {
                if (!(expected.getCause() instanceof AnaLineBridgeClient.BridgeProtocolException bpe)
                        || !"UNSUPPORTED_PROTOCOL".equals(bpe.code())) {
                    throw new AssertionError("Unexpected error: " + expected.getCause());
                }
            }
        }
        System.out.println("[OK] protocol version mismatch rejected");

        // 2. Wrong auth token rejected cleanly
        try (AnaLineBridgeClient badAuth = new AnaLineBridgeClient(
                BridgeConfig.builder(endpoint)
                        .authToken("wrong-token")
                        .autoReconnect(false)
                        .build())) {
            try {
                badAuth.connect().get(5, TimeUnit.SECONDS);
                throw new AssertionError("Expected AUTH_FAILED failure");
            } catch (ExecutionException expected) {
                if (!(expected.getCause() instanceof AnaLineBridgeClient.BridgeProtocolException bpe)
                        || !"AUTH_FAILED".equals(bpe.code())) {
                    throw new AssertionError("Unexpected error: " + expected.getCause());
                }
            }
        }
        System.out.println("[OK] invalid auth token rejected");

        // 3. Handshake, version negotiation, heartbeat, world register, device UUID & multi-client sync
        CountDownLatch peerSawUpsert = new CountDownLatch(1);
        CountDownLatch peerSawPatch = new CountDownLatch(1);
        CountDownLatch peerSawRemove = new CountDownLatch(1);
        CountDownLatch peerSawTelemetry = new CountDownLatch(1);
        CountDownLatch peerSawAudio = new CountDownLatch(1);
        AtomicReference<DeviceRecord> peerDevice = new AtomicReference<>();
        AtomicReference<DeviceTelemetry> peerTel = new AtomicReference<>();
        AtomicReference<AlmpAudioFrame> peerAudio = new AtomicReference<>();

        try (AnaLineBridgeClient c1 = new AnaLineBridgeClient(
                BridgeConfig.builder(endpoint)
                        .clientName("mc-1.20.1-fabric")
                        .platform("minecraft-fabric")
                        .mcVersion("1.20.1")
                        .authToken(token)
                        .protocolRange(1, 2)
                        .reconnectBackoffMs(150, 500)
                        .build());
             AnaLineBridgeClient c2 = new AnaLineBridgeClient(
                     BridgeConfig.builder(endpoint)
                             .clientName("mc-1.21.1-neoforge")
                             .platform("minecraft-neoforge")
                             .mcVersion("1.21.1")
                             .authToken(token)
                             .autoReconnect(false)
                             .build())) {

            c2.addListener(new BridgeListener() {
                @Override
                public void onDeviceUpdated(DeviceRecord device) {
                    peerDevice.set(device);
                    if (device.revision() == 1L) {
                        peerSawUpsert.countDown();
                    } else if (device.revision() == 2L) {
                        peerSawPatch.countDown();
                    }
                }

                @Override
                public void onDeviceRemoved(UUID deviceId, UUID worldId, String dimension) {
                    peerSawRemove.countDown();
                }

                @Override
                public void onDeviceTelemetry(DeviceTelemetry telemetry) {
                    peerTel.set(telemetry);
                    peerSawTelemetry.countDown();
                }

                @Override
                public void onAudioFrame(AlmpAudioFrame frame) {
                    peerAudio.set(frame);
                    peerSawAudio.countDown();
                }
            });

            WelcomeInfo w1 = c1.connect().get(5, TimeUnit.SECONDS);
            WelcomeInfo w2 = c2.connect().get(5, TimeUnit.SECONDS);
            assertEq(1, w1.protocolVersion(), "negotiated protocolVersion");
            assertEq(1, w2.protocolVersion(), "negotiated protocolVersion c2");
            assertTrue(!w1.sessionId().isEmpty(), "sessionId non-empty");
            assertTrue(w1.serverSample() > 0, "serverSample > 0");
            System.out.println("[OK] handshake & protocol version negotiation");

            // Heartbeat ping + stay alive across > heartbeatTimeoutMs (1200ms)
            long rtt = c1.ping().get(5, TimeUnit.SECONDS);
            assertTrue(rtt >= 0, "rtt >= 0");
            Thread.sleep(1_400L);
            assertEq(BridgeState.CONNECTED, c1.state(), "heartbeat kept session alive");
            System.out.println("[OK] heartbeat & clock sync (rtt=" + rtt + "ms)");

            // World registration
            UUID worldId = UUID.randomUUID();
            WorldInfo world = new WorldInfo(worldId, "minecraft:overworld", "Phase1World", "abc123", 63, -64, 320);
            List<DeviceRecord> initial1 = c1.registerWorld(world).get(5, TimeUnit.SECONDS);
            List<DeviceRecord> initial2 = c2.registerWorld(world).get(5, TimeUnit.SECONDS);
            assertEq(0, initial1.size(), "initial devices empty");
            assertEq(0, initial2.size(), "initial devices c2 empty");
            System.out.println("[OK] world registration");

            // Device upsert (server assigns UUIDv4)
            Map<String, Object> state = new LinkedHashMap<>();
            state.put("lightLevel", 7);
            state.put("powered", true);
            DeviceRecord created = c1.upsertDevice(
                    new DeviceRecord(null, worldId, "minecraft:overworld", "signal_test", new DevicePos(12, 90, -4), 0, state)
            ).get(5, TimeUnit.SECONDS);
            assertTrue(created.deviceId() != null, "server assigned device UUID");
            assertEq(1L, created.revision(), "revision 1");
            assertTrue(peerSawUpsert.await(5, TimeUnit.SECONDS), "peer received upsert");
            assertEq(created.deviceId(), peerDevice.get().deviceId(), "peer saw same deviceId");

            // Device patch
            Map<String, Object> patch = new LinkedHashMap<>();
            patch.put("powered", false);
            patch.put("frequencyHz", 100060000.0);
            DeviceRecord patched = c1.patchDevice(created.deviceId(), new DevicePos(12, 91, -4), patch)
                    .get(5, TimeUnit.SECONDS);
            assertEq(2L, patched.revision(), "revision 2");
            assertEq(91, patched.pos().y(), "patched y");
            assertTrue(peerSawPatch.await(5, TimeUnit.SECONDS), "peer received patch");

            // Snapshot sync
            List<DeviceRecord> snap = c2.requestDeviceSnapshot(worldId, "minecraft:overworld").get(5, TimeUnit.SECONDS);
            assertEq(1, snap.size(), "snapshot size");
            assertEq(created.deviceId(), snap.get(0).deviceId(), "snapshot deviceId");

            // Telemetry (S-meter + waterfall) relay c1 -> c2
            c1.sendTelemetry(new DeviceTelemetry(
                    created.deviceId(), worldId, "minecraft:overworld",
                    -63.0, 22.5, 10.5, "S9+10", false, new int[]{10, 40, 180, 255}
            ));
            assertTrue(peerSawTelemetry.await(5, TimeUnit.SECONDS), "peer received telemetry");
            assertEq("S9+10", peerTel.get().sText(), "telemetry S-meter");
            assertEq(4, peerTel.get().waterfallBins().length, "telemetry waterfall bins");

            // ALMP binary voice audio relay c1 -> c2
            byte[] pcm = new byte[]{1, 2, 3, 4, 5, 6, 7, 8};
            c1.sendAudioFrame(new AlmpAudioFrame(
                    AlmpAudioFrame.FRAME_TX_LIVE_AUDIO, AlmpAudioFrame.CODEC_PCM_S16LE,
                    AlmpAudioFrame.FLAG_DISCONTINUITY, created.deviceId(), 7, 48000L, pcm
            ));
            assertTrue(peerSawAudio.await(5, TimeUnit.SECONDS), "peer received ALMP audio");
            assertEq(7, peerAudio.get().seq(), "ALMP seq");
            assertEq(8, peerAudio.get().payload().length, "ALMP payload len");
            System.out.println("[OK] device_telemetry (S-meter/waterfall) & ALMP binary voice relay");

            // Device remove
            c1.removeDevice(created.deviceId()).get(5, TimeUnit.SECONDS);
            assertTrue(peerSawRemove.await(5, TimeUnit.SECONDS), "peer received remove");
            System.out.println("[OK] device UUID assignment, patch, snapshot & removal broadcast");

            // Multiplayer remote player device_control & player_disconnected PTT release
            CountDownLatch serverSawControl = new CountDownLatch(1);
            CountDownLatch serverSawDisconnect = new CountDownLatch(1);
            UUID remotePlayerId = UUID.randomUUID();
            c1.addListener(new BridgeListener() {
                @Override
                public void onDeviceControl(UUID devId, UUID pid, String pname, Map<String, Object> st) {
                    if (created.deviceId().equals(devId) && remotePlayerId.equals(pid)
                            && Boolean.TRUE.equals(st.get("ptt"))) {
                        serverSawControl.countDown();
                    }
                }

                @Override
                public void onPlayerDisconnected(UUID pid, String pname) {
                    if (remotePlayerId.equals(pid)) {
                        serverSawDisconnect.countDown();
                    }
                }
            });
            try (AnaLineBridgeClient remotePlayer = new AnaLineBridgeClient(
                    BridgeConfig.builder(endpoint)
                            .clientName("remote-player-B")
                            .sessionRole("player")
                            .playerIdentity(remotePlayerId, "PlayerB")
                            .authToken(token)
                            .autoReconnect(false)
                            .build())) {
                remotePlayer.connect().get(5, TimeUnit.SECONDS);
                remotePlayer.sendDeviceControl(created.deviceId(), Map.of("frequencyHz", 145_500_000.0, "ptt", true));
                assertTrue(serverSawControl.await(5, TimeUnit.SECONDS), "server received remote device_control");
            }
            assertTrue(serverSawDisconnect.await(5, TimeUnit.SECONDS), "server received player_disconnected");
            WelcomeInfo probed = AnaLineBridgeClient.probe(endpoint, token, Duration.ofSeconds(3)).get(5, TimeUnit.SECONDS);
            assertEq(1, probed.protocolVersion(), "probe negotiated version");
            System.out.println("[OK] remote player device_control, disconnect PTT release & Host probe");

            // 4. Reconnect & automatic world + device re-sync after server restart
            UUID persistentDeviceId = UUID.randomUUID();
            c1.upsertDevice(new DeviceRecord(
                    persistentDeviceId, worldId, "minecraft:overworld", "signal_test",
                    new DevicePos(1, 64, 1), 0, Map.of("powered", true)
            )).get(5, TimeUnit.SECONDS);

            CountDownLatch reconnected = new CountDownLatch(1);
            c1.addListener(new BridgeListener() {
                @Override
                public void onWelcome(WelcomeInfo welcome) {
                    reconnected.countDown();
                }
            });

            // Tell python harness to restart server by printing marker? Instead, start a fresh server on a new port
            // No, we test reconnect directly by spinning up a dedicated restartable server process right here!
            c2.close();
        }

        // Dedicated reconnect test with controlled Rust server restart on same port
        int restartPort = port + 1;
        URI restartEndpoint = URI.create("ws://127.0.0.1:" + restartPort + "/ws");
        Process p1 = startServer(serverBin, restartPort, token);
        try {
            CountDownLatch registeredAgain = new CountDownLatch(2);
            CountDownLatch secondWelcome = new CountDownLatch(2);
            try (AnaLineBridgeClient rc = new AnaLineBridgeClient(
                    BridgeConfig.builder(restartEndpoint)
                            .authToken(token)
                            .reconnectBackoffMs(100, 300)
                            .connectTimeout(Duration.ofSeconds(2))
                            .build())) {
                rc.addListener(new BridgeListener() {
                    @Override
                    public void onWelcome(WelcomeInfo welcome) {
                        secondWelcome.countDown();
                    }

                    @Override
                    public void onWorldRegistered(WorldInfo world, long revision, List<DeviceRecord> devices) {
                        if (secondWelcome.getCount() == 0) registeredAgain.countDown();
                    }
                });
                rc.connect().get(5, TimeUnit.SECONDS);
                UUID worldId = UUID.randomUUID();
                UUID devId = UUID.randomUUID();
                rc.registerWorld(new WorldInfo(worldId, "minecraft:overworld", "ReconnectWorld", "seed", 63, -64, 320))
                        .get(5, TimeUnit.SECONDS);
                rc.upsertDevice(new DeviceRecord(devId, worldId, "minecraft:overworld", "signal_test",
                        new DevicePos(5, 70, 5), 0, Map.of("powered", true)))
                        .get(5, TimeUnit.SECONDS);

                UUID rx = UUID.randomUUID();
                rc.registerWorld(new WorldInfo(worldId, "minecraft:the_nether", "ReconnectWorld", "seed", 32, 0, 256))
                        .get(5, TimeUnit.SECONDS);
                rc.upsertDevice(new DeviceRecord(rx, worldId, "minecraft:the_nether", "creative_rx",
                        new DevicePos(5, 70, 5), 0, Map.of("azimuthDeg", 90, "gainDb", 15)))
                        .get(5, TimeUnit.SECONDS);

                // Kill server and restart on same port
                p1.destroyForcibly();
                p1.waitFor(5, TimeUnit.SECONDS);
                Thread.sleep(250);
                p1 = startServer(serverBin, restartPort, token);

                assertTrue(secondWelcome.await(8, TimeUnit.SECONDS), "client reconnected after server restart");
                assertTrue(registeredAgain.await(5, TimeUnit.SECONDS), "both dimensions registered again");
                List<DeviceRecord> recovered = List.of();
                for (int i = 0; i < 20; i++) {
                    recovered = rc.requestDeviceSnapshot(worldId, "minecraft:overworld").get(5, TimeUnit.SECONDS);
                    if (recovered.size() == 1) break;
                    Thread.sleep(100);
                }
                assertEq(1, recovered.size(), "device auto-resynced after reconnect");
                assertEq(devId, recovered.get(0).deviceId(), "resynced deviceId matches");
                for (int i = 0; i < 20; i++) {
                    recovered = rc.requestDeviceSnapshot(worldId, "minecraft:the_nether").get(5, TimeUnit.SECONDS);
                    if (recovered.size() == 1) break;
                    Thread.sleep(100);
                }
                assertEq(1, recovered.size(), "second dimension recovered");
                assertEq(rx, recovered.get(0).deviceId(), "RX identity preserved");
                assertEq(90, ((Number) recovered.get(0).state().get("azimuthDeg")).intValue(), "antenna preserved");
                System.out.println("[OK] disconnect, exponential-backoff reconnect & automatic world/device resync");
            }
        } finally {
            p1.destroyForcibly();
            p1.waitFor(5, TimeUnit.SECONDS);
        }

        System.out.println("ALL PHASE 1 BRIDGE E2E TESTS PASSED");
    }

    private static Process startServer(String bin, int port, String token) throws Exception {
        Process proc = new ProcessBuilder(
                bin,
                "--bind", "127.0.0.1",
                "--port", String.valueOf(port),
                "--auth-token", token,
                "--heartbeat-interval-ms", "400",
                "--heartbeat-timeout-ms", "1200"
        ).redirectErrorStream(true).start();
        Thread.sleep(250);
        return proc;
    }

    private static void assertEq(Object expected, Object actual, String label) {
        if (!expected.equals(actual)) {
            throw new AssertionError(label + ": expected=" + expected + " actual=" + actual);
        }
    }

    private static void assertTrue(boolean cond, String label) {
        if (!cond) {
            throw new AssertionError("Assertion failed: " + label);
        }
    }
}
