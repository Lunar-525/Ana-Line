package org.analine.bridge;

import java.net.URI;
import java.time.Duration;
import java.util.Objects;
import java.util.UUID;

public final class BridgeConfig {
    private final URI endpoint;
    private final String clientName;
    private final String platform;
    private final String modVersion;
    private final String mcVersion;
    private final String authToken;
    private final String sessionRole;
    private final UUID playerId;
    private final String playerName;
    private final int minProtocolVersion;
    private final int maxProtocolVersion;
    private final Duration connectTimeout;
    private final Duration requestTimeout;
    private final long reconnectInitialDelayMs;
    private final long reconnectMaxDelayMs;
    private final boolean autoReconnect;

    private BridgeConfig(Builder b) {
        this.endpoint = Objects.requireNonNull(b.endpoint, "endpoint");
        this.clientName = Objects.requireNonNull(b.clientName, "clientName");
        this.platform = Objects.requireNonNull(b.platform, "platform");
        this.modVersion = Objects.requireNonNull(b.modVersion, "modVersion");
        this.mcVersion = Objects.requireNonNull(b.mcVersion, "mcVersion");
        this.authToken = b.authToken == null ? "" : b.authToken;
        this.sessionRole = b.sessionRole == null ? "server" : b.sessionRole;
        this.playerId = b.playerId;
        this.playerName = b.playerName == null ? "" : b.playerName;
        this.minProtocolVersion = b.minProtocolVersion;
        this.maxProtocolVersion = b.maxProtocolVersion;
        this.connectTimeout = Objects.requireNonNull(b.connectTimeout, "connectTimeout");
        this.requestTimeout = Objects.requireNonNull(b.requestTimeout, "requestTimeout");
        this.reconnectInitialDelayMs = b.reconnectInitialDelayMs;
        this.reconnectMaxDelayMs = b.reconnectMaxDelayMs;
        this.autoReconnect = b.autoReconnect;
    }

    public static Builder builder(URI endpoint) {
        return new Builder(endpoint);
    }

    public URI endpoint() { return endpoint; }
    public String clientName() { return clientName; }
    public String platform() { return platform; }
    public String modVersion() { return modVersion; }
    public String mcVersion() { return mcVersion; }
    public String authToken() { return authToken; }
    public String sessionRole() { return sessionRole; }
    public UUID playerId() { return playerId; }
    public String playerName() { return playerName; }
    public int minProtocolVersion() { return minProtocolVersion; }
    public int maxProtocolVersion() { return maxProtocolVersion; }
    public Duration connectTimeout() { return connectTimeout; }
    public Duration requestTimeout() { return requestTimeout; }
    public long reconnectInitialDelayMs() { return reconnectInitialDelayMs; }
    public long reconnectMaxDelayMs() { return reconnectMaxDelayMs; }
    public boolean autoReconnect() { return autoReconnect; }

    public static final class Builder {
        private final URI endpoint;
        private String clientName = "analine-java-sdk";
        private String platform = "minecraft";
        private String modVersion = "0.1.0";
        private String mcVersion = "unknown";
        private String authToken = "";
        private String sessionRole = "server";
        private UUID playerId;
        private String playerName = "";
        private int minProtocolVersion = BridgeProtocol.MIN_PROTOCOL_VERSION;
        private int maxProtocolVersion = BridgeProtocol.MAX_PROTOCOL_VERSION;
        private Duration connectTimeout = Duration.ofSeconds(5);
        private Duration requestTimeout = Duration.ofSeconds(10);
        private long reconnectInitialDelayMs = 1_000L;
        private long reconnectMaxDelayMs = 15_000L;
        private boolean autoReconnect = true;

        private Builder(URI endpoint) {
            this.endpoint = Objects.requireNonNull(endpoint, "endpoint");
        }

        public Builder clientName(String v) { this.clientName = v; return this; }
        public Builder platform(String v) { this.platform = v; return this; }
        public Builder modVersion(String v) { this.modVersion = v; return this; }
        public Builder mcVersion(String v) { this.mcVersion = v; return this; }
        public Builder authToken(String v) { this.authToken = v; return this; }
        public Builder sessionRole(String v) { this.sessionRole = v; return this; }
        public Builder playerIdentity(UUID id, String name) {
            this.playerId = id;
            this.playerName = name == null ? "" : name;
            return this;
        }
        public Builder protocolRange(int min, int max) {
            this.minProtocolVersion = min;
            this.maxProtocolVersion = max;
            return this;
        }
        public Builder connectTimeout(Duration v) { this.connectTimeout = v; return this; }
        public Builder requestTimeout(Duration v) { this.requestTimeout = v; return this; }
        public Builder reconnectBackoffMs(long initialMs, long maxMs) {
            this.reconnectInitialDelayMs = Math.max(50L, initialMs);
            this.reconnectMaxDelayMs = Math.max(this.reconnectInitialDelayMs, maxMs);
            return this;
        }
        public Builder autoReconnect(boolean v) { this.autoReconnect = v; return this; }

        public BridgeConfig build() {
            return new BridgeConfig(this);
        }
    }
}
