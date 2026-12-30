package org.analine.bridge;

import java.io.ByteArrayOutputStream;
import java.net.http.HttpClient;
import java.net.http.WebSocket;
import java.nio.ByteBuffer;
import java.util.ArrayList;
import java.util.Collection;
import java.util.Collections;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.UUID;
import java.util.concurrent.CompletableFuture;
import java.util.concurrent.CompletionStage;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.CopyOnWriteArrayList;
import java.util.concurrent.Executors;
import java.util.concurrent.ScheduledExecutorService;
import java.util.concurrent.ScheduledFuture;
import java.util.concurrent.ThreadLocalRandom;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.TimeoutException;
import java.util.concurrent.atomic.AtomicBoolean;
import java.util.concurrent.atomic.AtomicLong;
import java.util.concurrent.atomic.AtomicReference;

/**
 * Asynchronous Java 17 WebSocket client for the ANA-LINE Rust Bridge Server.
 * Supports handshake & protocol version negotiation, heartbeat/clock sync,
 * exponential-backoff auto-reconnect, world registration, and device UUID/state sync.
 */
public final class AnaLineBridgeClient implements AutoCloseable {
    private final BridgeConfig config;
    private final HttpClient httpClient;
    private final ScheduledExecutorService scheduler;
    private final List<BridgeListener> listeners = new CopyOnWriteArrayList<>();
    private final ConcurrentHashMap<String, CompletableFuture<Map<String, Object>>> pending = new ConcurrentHashMap<>();
    private final ConcurrentHashMap<String, WorldInfo> worlds = new ConcurrentHashMap<>();
    private final ConcurrentHashMap<UUID, DeviceRecord> knownDevices = new ConcurrentHashMap<>();
    private final ConcurrentHashMap<UUID, DeviceRecord> localDevices = new ConcurrentHashMap<>();
    private final ConcurrentHashMap<UUID, Object> pendingRemovals = new ConcurrentHashMap<>();
    private final ConcurrentHashMap<UUID, DeviceTelemetry> telemetryByDevice = new ConcurrentHashMap<>();

    private final AtomicReference<BridgeState> state = new AtomicReference<>(BridgeState.DISCONNECTED);
    private final AtomicReference<WelcomeInfo> welcomeInfo = new AtomicReference<>();
    private final AtomicReference<String> lastError = new AtomicReference<>("");
    private final AtomicLong reqSeq = new AtomicLong(1);
    private final AtomicBoolean closed = new AtomicBoolean(false);
    private final Object sendLock = new Object();

    private volatile WebSocket socket;
    private volatile ScheduledFuture<?> heartbeatTask;
    private volatile ScheduledFuture<?> reconnectTask;
    private volatile long lastPongAtMs;
    private volatile long lastRttMs;
    private volatile long estimatedSampleOffset;
    private volatile int reconnectAttempt;

    public AnaLineBridgeClient(BridgeConfig config) {
        this.config = Objects.requireNonNull(config, "config");
        this.httpClient = HttpClient.newBuilder()
                .connectTimeout(config.connectTimeout())
                .build();
        this.scheduler = Executors.newSingleThreadScheduledExecutor(r -> {
            Thread t = new Thread(r, "analine-bridge-client");
            t.setDaemon(true);
            return t;
        });
    }

    public void addListener(BridgeListener listener) {
        if (listener != null) {
            listeners.add(listener);
        }
    }

    public void removeListener(BridgeListener listener) {
        listeners.remove(listener);
    }

    public BridgeState state() {
        return state.get();
    }

    public WelcomeInfo welcomeInfo() {
        return welcomeInfo.get();
    }

    public String lastError() {
        return lastError.get();
    }

    public BridgeConfig config() {
        return config;
    }

    public static CompletableFuture<WelcomeInfo> probe(java.net.URI endpoint, String authToken, java.time.Duration timeout) {
        BridgeConfig cfg = BridgeConfig.builder(endpoint)
                .clientName("analine-probe")
                .platform("minecraft-probe")
                .sessionRole("player")
                .authToken(authToken == null ? "" : authToken)
                .connectTimeout(timeout)
                .requestTimeout(timeout)
                .autoReconnect(false)
                .build();
        AnaLineBridgeClient probeClient = new AnaLineBridgeClient(cfg);
        return probeClient.connect().whenComplete((w, e) -> probeClient.close());
    }

    public long lastRttMs() {
        return lastRttMs;
    }

    public long estimatedSampleOffset() {
        return estimatedSampleOffset;
    }

    public Collection<DeviceRecord> knownDevices() {
        return Collections.unmodifiableCollection(knownDevices.values());
    }

    public DeviceTelemetry latestTelemetry(UUID deviceId) {
        return deviceId == null ? null : telemetryByDevice.get(deviceId);
    }

    public void sendTelemetry(DeviceTelemetry telemetry) {
        Objects.requireNonNull(telemetry, "telemetry");
        WebSocket ws = this.socket;
        if (ws == null || state.get() != BridgeState.CONNECTED) {
            return;
        }
        String encoded = BridgeJson.stringify(
                BridgeProtocol.envelope(BridgeProtocol.TYPE_DEVICE_TELEMETRY, null, telemetry.toPayload())
        );
        try {
            synchronized (sendLock) {
                ws.sendText(encoded, true).join();
            }
        } catch (Exception ignored) {
        }
    }

    public void sendAudioFrame(AlmpAudioFrame frame) {
        Objects.requireNonNull(frame, "frame");
        WebSocket ws = this.socket;
        if (ws == null || state.get() != BridgeState.CONNECTED) {
            return;
        }
        ByteBuffer encoded = frame.encode();
        try {
            synchronized (sendLock) {
                ws.sendBinary(encoded, true).join();
            }
        } catch (Exception ignored) {
        }
    }

    public void sendDeviceControl(UUID deviceId, Map<String, Object> stateMap) {
        Objects.requireNonNull(deviceId, "deviceId");
        Objects.requireNonNull(stateMap, "stateMap");
        WebSocket ws = this.socket;
        if (ws == null || state.get() != BridgeState.CONNECTED) {
            return;
        }
        Map<String, Object> payload = new LinkedHashMap<>();
        payload.put("deviceId", deviceId.toString());
        if (config.playerId() != null) {
            payload.put("playerId", config.playerId().toString());
        }
        if (!config.playerName().isEmpty()) {
            payload.put("playerName", config.playerName());
        }
        payload.put("state", stateMap);
        String encoded = BridgeJson.stringify(
                BridgeProtocol.envelope(BridgeProtocol.TYPE_DEVICE_CONTROL, null, payload)
        );
        try {
            synchronized (sendLock) {
                ws.sendText(encoded, true).join();
            }
        } catch (Exception ignored) {
        }
    }

    public CompletableFuture<WelcomeInfo> connect() {
        if (closed.get()) {
            return CompletableFuture.failedFuture(new IllegalStateException("Bridge client is closed"));
        }
        cancelReconnect();
        transition(BridgeState.CONNECTING);

        CompletableFuture<WelcomeInfo> result = new CompletableFuture<>();
        httpClient.newWebSocketBuilder()
                .connectTimeout(config.connectTimeout())
                .subprotocols(BridgeProtocol.SUBPROTOCOL)
                .buildAsync(config.endpoint(), new SocketHandler())
                .whenComplete((ws, err) -> {
                    if (err != null) {
                        recordError(err);
                        result.completeExceptionally(err);
                        handleDisconnect(false);
                        return;
                    }
                    this.socket = ws;
                    transition(BridgeState.HANDSHAKING);
                    sendHello().whenComplete((welcome, helloErr) -> {
                        if (helloErr != null) {
                            recordError(helloErr);
                            result.completeExceptionally(helloErr);
                            boolean fatal = isFatalHandshakeError(helloErr);
                            abortSocket();
                            handleDisconnect(fatal);
                            return;
                        }
                        this.lastError.set("");
                        this.welcomeInfo.set(welcome);
                        this.reconnectAttempt = 0;
                        this.lastPongAtMs = System.currentTimeMillis();
                        transition(BridgeState.CONNECTED);
                        startHeartbeat(welcome);
                        for (BridgeListener l : listeners) {
                            l.onWelcome(welcome);
                        }
                        resyncAfterConnect();
                        result.complete(welcome);
                    });
                });
        return result;
    }

    public CompletableFuture<Long> ping() {
        long t0 = System.currentTimeMillis();
        Map<String, Object> payload = new LinkedHashMap<>();
        payload.put("t0", t0);
        return sendRequest(BridgeProtocol.TYPE_PING, payload).thenApply(env -> {
            long t3 = System.currentTimeMillis();
            Map<String, Object> p = BridgeJson.getObject(env, "payload");
            long t1 = p != null ? BridgeJson.getLong(p, "t1", t0) : t0;
            long t2 = p != null ? BridgeJson.getLong(p, "t2", t1) : t1;
            long serverSample = p != null ? BridgeJson.getLong(p, "serverSample", t2 * 48L) : t2 * 48L;
            long rtt = Math.max(0L, (t3 - t0) - Math.max(0L, t2 - t1));
            this.lastPongAtMs = t3;
            this.lastRttMs = rtt;
            long estimatedServerSample = serverSample + ((t3 - t2 + rtt / 2L) * 48L);
            this.estimatedSampleOffset = estimatedServerSample - (t3 * 48L);
            return rtt;
        });
    }

    public synchronized CompletableFuture<List<DeviceRecord>> registerWorld(WorldInfo world) {
        Objects.requireNonNull(world, "world");
        if (worlds.values().stream().anyMatch(w -> !w.worldId().equals(world.worldId()))) {
            worlds.clear();
            localDevices.clear();
            knownDevices.clear();
            pendingRemovals.clear();
        }
        worlds.put(world.key(), world);
        return sendRegistration(world);
    }

    private CompletableFuture<List<DeviceRecord>> sendRegistration(WorldInfo world) {
        if (state.get() != BridgeState.CONNECTED) {
            return CompletableFuture.completedFuture(Collections.emptyList());
        }
        return sendRequest(BridgeProtocol.TYPE_WORLD_REGISTER, world.toPayload()).thenApply(env -> {
            Map<String, Object> p = BridgeJson.getObject(env, "payload");
            long rev = p != null ? BridgeJson.getLong(p, "revision", 1L) : 1L;
            List<DeviceRecord> devices = parseDeviceList(p != null ? BridgeJson.getList(p, "devices") : null);
            for (DeviceRecord d : devices) {
                knownDevices.put(d.deviceId(), d);
            }
            for (BridgeListener l : listeners) {
                l.onWorldRegistered(world, rev, devices);
            }
            return devices;
        });
    }

    public CompletableFuture<Void> unregisterWorld(UUID worldId, String dimension) {
        Objects.requireNonNull(worldId, "worldId");
        Objects.requireNonNull(dimension, "dimension");
        String targetKey = worldId + "|" + dimension;
        worlds.remove(targetKey);
        localDevices.values().removeIf(d -> d.worldId().equals(worldId) && d.dimension().equals(dimension));
        knownDevices.values().removeIf(d -> d.worldId().equals(worldId) && d.dimension().equals(dimension));
        if (state.get() != BridgeState.CONNECTED) {
            return CompletableFuture.completedFuture(null);
        }
        Map<String, Object> payload = new LinkedHashMap<>();
        payload.put("worldId", worldId.toString());
        payload.put("dimension", dimension);
        return sendRequest(BridgeProtocol.TYPE_WORLD_UNREGISTER, payload).thenApply(ignored -> null);
    }

    public synchronized CompletableFuture<DeviceRecord> upsertDevice(DeviceRecord device) {
        Objects.requireNonNull(device, "device");
        if (device.deviceId() != null) {
            pendingRemovals.remove(device.deviceId());
            localDevices.put(device.deviceId(), device);
        }
        if (state.get() != BridgeState.CONNECTED) {
            return CompletableFuture.failedFuture(new IllegalStateException("Bridge client is not connected"));
        }
        return sendRequest(BridgeProtocol.TYPE_DEVICE_UPSERT, device.toUpsertPayload()).thenApply(env -> {
            Map<String, Object> p = BridgeJson.getObject(env, "payload");
            DeviceRecord updated = DeviceRecord.fromPayload(p);
            // A delayed response must not resurrect an unloaded radio or undo a newer edit.
            if (device.deviceId() == null) {
                localDevices.put(updated.deviceId(), updated);
                knownDevices.put(updated.deviceId(), updated);
            } else if (localDevices.replace(updated.deviceId(), device, updated)) {
                knownDevices.put(updated.deviceId(), updated);
            }
            return updated;
        });
    }

    /**
     * Records a local device immediately and syncs it now if connected,
     * or automatically on the next successful handshake/reconnect.
     */
    public synchronized void trackAndSyncDevice(DeviceRecord device) {
        upsertDevice(device).exceptionally(err -> null);
    }

    public CompletableFuture<DeviceRecord> patchDevice(UUID deviceId, DevicePos pos, Map<String, Object> statePatch) {
        Objects.requireNonNull(deviceId, "deviceId");
        Map<String, Object> payload = new LinkedHashMap<>();
        payload.put("deviceId", deviceId.toString());
        if (pos != null) {
            payload.put("pos", pos.toMap());
        }
        if (statePatch != null) {
            payload.put("state", statePatch);
        }
        return sendRequest(BridgeProtocol.TYPE_DEVICE_PATCH, payload).thenApply(env -> {
            Map<String, Object> p = BridgeJson.getObject(env, "payload");
            DeviceRecord updated = DeviceRecord.fromPayload(p);
            if (localDevices.containsKey(updated.deviceId())) {
                localDevices.put(updated.deviceId(), updated);
            }
            knownDevices.put(updated.deviceId(), updated);
            return updated;
        });
    }

    public synchronized CompletableFuture<Void> removeDevice(UUID deviceId) {
        Objects.requireNonNull(deviceId, "deviceId");
        localDevices.remove(deviceId);
        knownDevices.remove(deviceId);
        telemetryByDevice.remove(deviceId);
        Object token = new Object();
        pendingRemovals.put(deviceId, token);
        if (state.get() != BridgeState.CONNECTED) {
            return CompletableFuture.completedFuture(null);
        }
        Map<String, Object> payload = new LinkedHashMap<>();
        payload.put("deviceId", deviceId.toString());
        return sendRequest(BridgeProtocol.TYPE_DEVICE_REMOVE, payload).whenComplete((reply, error) -> {
            if (error == null || (error instanceof BridgeProtocolException e && "NOT_FOUND".equals(e.code()))) {
                pendingRemovals.remove(deviceId, token);
            }
        }).thenApply(ignored -> null);
    }

    public CompletableFuture<List<DeviceRecord>> requestDeviceSnapshot(UUID worldId, String dimension) {
        Objects.requireNonNull(worldId, "worldId");
        Objects.requireNonNull(dimension, "dimension");
        Map<String, Object> payload = new LinkedHashMap<>();
        payload.put("worldId", worldId.toString());
        payload.put("dimension", dimension);
        return sendRequest(BridgeProtocol.TYPE_DEVICE_SYNC_REQUEST, payload).thenApply(env -> {
            Map<String, Object> p = BridgeJson.getObject(env, "payload");
            List<DeviceRecord> devices = parseDeviceList(p != null ? BridgeJson.getList(p, "devices") : null);
            for (DeviceRecord d : devices) {
                knownDevices.put(d.deviceId(), d);
            }
            for (BridgeListener l : listeners) {
                l.onDeviceSnapshot(worldId, dimension, devices);
            }
            return devices;
        });
    }

    @Override
    public void close() {
        if (!closed.compareAndSet(false, true)) {
            return;
        }
        cancelHeartbeat();
        cancelReconnect();
        transition(BridgeState.CLOSED);
        failAllPending(new IllegalStateException("Bridge client closed"));
        WebSocket ws = this.socket;
        this.socket = null;
        if (ws != null) {
            try {
                ws.sendClose(WebSocket.NORMAL_CLOSURE, "client closed").get(1, TimeUnit.SECONDS);
            } catch (Exception ignored) {
                ws.abort();
            }
        }
        scheduler.shutdownNow();
    }

    private CompletableFuture<WelcomeInfo> sendHello() {
        Map<String, Object> payload = new LinkedHashMap<>();
        payload.put("minProtocolVersion", config.minProtocolVersion());
        payload.put("maxProtocolVersion", config.maxProtocolVersion());
        payload.put("clientName", config.clientName());
        payload.put("platform", config.platform());
        payload.put("modVersion", config.modVersion());
        payload.put("mcVersion", config.mcVersion());
        payload.put("sessionRole", config.sessionRole());
        if (config.playerId() != null) {
            payload.put("playerId", config.playerId().toString());
        }
        if (!config.playerName().isEmpty()) {
            payload.put("playerName", config.playerName());
        }
        if (!config.authToken().isEmpty()) {
            payload.put("authToken", config.authToken());
        }
        return sendRequest(BridgeProtocol.TYPE_HELLO, payload).thenApply(env -> {
            Map<String, Object> p = BridgeJson.getObject(env, "payload");
            return WelcomeInfo.fromPayload(p);
        });
    }

    private CompletableFuture<Map<String, Object>> sendRequest(String type, Map<String, Object> payload) {
        WebSocket ws = this.socket;
        if (ws == null) {
            return CompletableFuture.failedFuture(new IllegalStateException("WebSocket not connected"));
        }
        String reqId = String.valueOf(reqSeq.getAndIncrement());
        CompletableFuture<Map<String, Object>> fut = new CompletableFuture<>();
        pending.put(reqId, fut);

        ScheduledFuture<?> timeout = scheduler.schedule(() -> {
            CompletableFuture<Map<String, Object>> removed = pending.remove(reqId);
            if (removed != null) {
                removed.completeExceptionally(new TimeoutException("Bridge request timed out: " + type));
            }
        }, config.requestTimeout().toMillis(), TimeUnit.MILLISECONDS);
        fut.whenComplete((r, e) -> timeout.cancel(false));

        String encoded = BridgeJson.stringify(BridgeProtocol.envelope(type, reqId, payload));
        try {
            synchronized (sendLock) {
                ws.sendText(encoded, true).join();
            }
        } catch (Exception e) {
            pending.remove(reqId);
            fut.completeExceptionally(e);
        }
        return fut;
    }

    private void startHeartbeat(WelcomeInfo welcome) {
        cancelHeartbeat();
        long intervalMs = Math.max(200L, welcome.heartbeatIntervalMs());
        long timeoutMs = Math.max(intervalMs * 2L, welcome.heartbeatTimeoutMs());
        heartbeatTask = scheduler.scheduleAtFixedRate(() -> {
            if (closed.get() || state.get() != BridgeState.CONNECTED) {
                return;
            }
            long now = System.currentTimeMillis();
            if (now - lastPongAtMs > timeoutMs) {
                abortSocket();
                handleDisconnect(false);
                return;
            }
            ping().exceptionally(err -> null);
        }, intervalMs, intervalMs, TimeUnit.MILLISECONDS);
    }

    private void cancelHeartbeat() {
        ScheduledFuture<?> task = this.heartbeatTask;
        this.heartbeatTask = null;
        if (task != null) {
            task.cancel(false);
        }
    }

    private void cancelReconnect() {
        ScheduledFuture<?> task = this.reconnectTask;
        this.reconnectTask = null;
        if (task != null) {
            task.cancel(false);
        }
    }

    private void resyncAfterConnect() {
        var snapshot = List.copyOf(worlds.values());
        if (snapshot.isEmpty() && pendingRemovals.isEmpty() && localDevices.isEmpty()) return;
        scheduler.execute(() -> {
            var worldFut = CompletableFuture.allOf(snapshot.stream()
                    .map(world -> sendRegistration(world).exceptionally(err -> Collections.emptyList()))
                    .toArray(CompletableFuture<?>[]::new));
            worldFut.whenComplete((ignored, err) -> {
                synchronized (this) {
                    if (state.get() != BridgeState.CONNECTED) return;
                    for (UUID id : List.copyOf(pendingRemovals.keySet())) {
                        removeDevice(id).exceptionally(e -> null);
                    }
                    for (DeviceRecord dev : localDevices.values()) {
                        upsertDevice(dev).exceptionally(e -> null);
                    }
                }
            });
        });
    }

    private void handleDisconnect(boolean fatal) {
        cancelHeartbeat();
        this.socket = null;
        failAllPending(new IllegalStateException("Bridge connection lost"));
        if (closed.get()) {
            return;
        }
        if (fatal || !config.autoReconnect()) {
            transition(BridgeState.DISCONNECTED);
            return;
        }
        transition(BridgeState.RECONNECTING);
        int attempt = reconnectAttempt++;
        long exp = config.reconnectInitialDelayMs() * (1L << Math.min(attempt, 10));
        long capped = Math.min(exp, config.reconnectMaxDelayMs());
        long jitter = capped > 200L ? ThreadLocalRandom.current().nextLong(0, Math.max(1L, capped / 5L)) : 0L;
        long delayMs = capped + jitter;
        cancelReconnect();
        reconnectTask = scheduler.schedule(() -> {
            if (!closed.get()) {
                connect();
            }
        }, delayMs, TimeUnit.MILLISECONDS);
    }

    private void abortSocket() {
        WebSocket ws = this.socket;
        this.socket = null;
        if (ws != null) {
            ws.abort();
        }
    }

    private void failAllPending(Throwable cause) {
        for (Map.Entry<String, CompletableFuture<Map<String, Object>>> entry : pending.entrySet()) {
            if (pending.remove(entry.getKey(), entry.getValue())) {
                entry.getValue().completeExceptionally(cause);
            }
        }
    }

    private void transition(BridgeState next) {
        BridgeState prev = state.getAndSet(next);
        if (prev != next) {
            for (BridgeListener l : listeners) {
                l.onStateChanged(prev, next);
            }
        }
    }

    private boolean isFatalHandshakeError(Throwable err) {
        Throwable cursor = err;
        while (cursor != null) {
            if (cursor instanceof BridgeProtocolException bpe) {
                String code = bpe.code();
                return "UNSUPPORTED_PROTOCOL".equals(code) || "AUTH_FAILED".equals(code);
            }
            cursor = cursor.getCause();
        }
        return false;
    }

    private void handleIncomingText(String text) {
        Map<String, Object> env;
        try {
            env = BridgeJson.parseObject(text);
        } catch (Exception e) {
            return;
        }
        String type = BridgeJson.getString(env, "type", "");
        String reqId = BridgeJson.getString(env, "reqId", null);
        Map<String, Object> payload = BridgeJson.getObject(env, "payload");

        if (BridgeProtocol.TYPE_ERROR.equals(type)) {
            String code = payload != null ? BridgeJson.getString(payload, "code", "UNKNOWN") : "UNKNOWN";
            String msg = payload != null ? BridgeJson.getString(payload, "message", "") : "";
            if (reqId != null) {
                CompletableFuture<Map<String, Object>> fut = pending.remove(reqId);
                if (fut != null) {
                    fut.completeExceptionally(new BridgeProtocolException(code, msg));
                }
            }
            for (BridgeListener l : listeners) {
                l.onError(code, msg);
            }
            return;
        }

        if (reqId != null) {
            CompletableFuture<Map<String, Object>> fut = pending.remove(reqId);
            if (fut != null) {
                fut.complete(env);
            }
        }

        if (payload == null) {
            return;
        }

        switch (type) {
            case BridgeProtocol.TYPE_DEVICE_STATE -> {
                DeviceRecord dev = DeviceRecord.fromPayload(payload);
                knownDevices.put(dev.deviceId(), dev);
                for (BridgeListener l : listeners) {
                    l.onDeviceUpdated(dev);
                }
            }
            case BridgeProtocol.TYPE_DEVICE_REMOVED -> {
                UUID devId = UUID.fromString(BridgeJson.getString(payload, "deviceId", ""));
                UUID worldId = UUID.fromString(BridgeJson.getString(payload, "worldId", ""));
                String dim = BridgeJson.getString(payload, "dimension", "minecraft:overworld");
                knownDevices.remove(devId);
                telemetryByDevice.remove(devId);
                for (BridgeListener l : listeners) {
                    l.onDeviceRemoved(devId, worldId, dim);
                }
            }
            case BridgeProtocol.TYPE_DEVICE_TELEMETRY -> {
                DeviceTelemetry tel = DeviceTelemetry.fromPayload(payload);
                telemetryByDevice.put(tel.deviceId(), tel);
                for (BridgeListener l : listeners) {
                    l.onDeviceTelemetry(tel);
                }
            }
            case BridgeProtocol.TYPE_DEVICE_CONTROL -> {
                String rawDev = BridgeJson.getString(payload, "deviceId", "");
                String rawPlayer = BridgeJson.getString(payload, "playerId", null);
                String playerName = BridgeJson.getString(payload, "playerName", "");
                Map<String, Object> st = BridgeJson.getObject(payload, "state");
                if (!rawDev.isEmpty() && st != null) {
                    UUID devId = UUID.fromString(rawDev);
                    UUID pid = rawPlayer != null && !rawPlayer.isEmpty() ? UUID.fromString(rawPlayer) : null;
                    for (BridgeListener l : listeners) {
                        l.onDeviceControl(devId, pid, playerName, st);
                    }
                }
            }
            case BridgeProtocol.TYPE_PLAYER_DISCONNECTED -> {
                String rawPlayer = BridgeJson.getString(payload, "playerId", "");
                String playerName = BridgeJson.getString(payload, "playerName", "");
                if (!rawPlayer.isEmpty()) {
                    UUID pid = UUID.fromString(rawPlayer);
                    for (BridgeListener l : listeners) {
                        l.onPlayerDisconnected(pid, playerName);
                    }
                }
            }
            default -> {
                // welcome, pong, world_registered, device_snapshot handled via reqId futures
            }
        }
    }

    private void recordError(Throwable err) {
        Throwable cursor = err;
        while (cursor.getCause() != null) {
            cursor = cursor.getCause();
        }
        String msg = cursor.getMessage();
        this.lastError.set(msg != null && !msg.isBlank() ? msg : cursor.getClass().getSimpleName());
    }

    private static List<DeviceRecord> parseDeviceList(List<Object> raw) {
        if (raw == null || raw.isEmpty()) {
            return Collections.emptyList();
        }
        List<DeviceRecord> out = new ArrayList<>(raw.size());
        for (Object item : raw) {
            if (item instanceof Map<?, ?>) {
                @SuppressWarnings("unchecked")
                Map<String, Object> m = (Map<String, Object>) item;
                out.add(DeviceRecord.fromPayload(m));
            }
        }
        return out;
    }

    public static final class BridgeProtocolException extends RuntimeException {
        private final String code;

        public BridgeProtocolException(String code, String message) {
            super(code + ": " + message);
            this.code = code;
        }

        public String code() {
            return code;
        }
    }

    private final class SocketHandler implements WebSocket.Listener {
        private final StringBuilder buffer = new StringBuilder();
        private final ByteArrayOutputStream binaryBuffer = new ByteArrayOutputStream();

        @Override
        public void onOpen(WebSocket webSocket) {
            webSocket.request(1);
        }

        @Override
        public CompletionStage<?> onText(WebSocket webSocket, CharSequence data, boolean last) {
            buffer.append(data);
            if (last) {
                String full = buffer.toString();
                buffer.setLength(0);
                handleIncomingText(full);
            }
            webSocket.request(1);
            return null;
        }

        @Override
        public CompletionStage<?> onBinary(WebSocket webSocket, ByteBuffer data, boolean last) {
            byte[] chunk = new byte[data.remaining()];
            data.get(chunk);
            binaryBuffer.writeBytes(chunk);
            if (last) {
                byte[] full = binaryBuffer.toByteArray();
                binaryBuffer.reset();
                AlmpAudioFrame frame = AlmpAudioFrame.decode(full);
                if (frame != null) {
                    for (BridgeListener l : listeners) {
                        l.onAudioFrame(frame);
                    }
                }
            }
            webSocket.request(1);
            return null;
        }

        @Override
        public CompletionStage<?> onClose(WebSocket webSocket, int statusCode, String reason) {
            boolean fatal = statusCode == 4001 || statusCode == 4003;
            handleDisconnect(fatal);
            return null;
        }

        @Override
        public void onError(WebSocket webSocket, Throwable error) {
            handleDisconnect(false);
        }
    }
}
