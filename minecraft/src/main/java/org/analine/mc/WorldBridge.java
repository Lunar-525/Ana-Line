package org.analine.mc;

import net.minecraft.core.BlockPos;
import net.minecraft.server.MinecraftServer;
import net.minecraft.server.level.ServerLevel;
import net.minecraft.world.level.storage.LevelResource;
import org.analine.bridge.BridgeClient;
import org.analine.bridge.BridgeClient.Device;

import java.io.IOException;
import java.nio.file.*;
import java.util.*;
import java.util.concurrent.*;

import static java.nio.file.StandardCopyOption.*;

/** Game state is owned by the server thread. Persist immutable snapshots off-thread. */
final class WorldBridge {
    private static final Map<MinecraftServer, WorldBridge> LIVE = new IdentityHashMap<>();
    private static final System.Logger LOG = System.getLogger("ANA-LINE");
    private final Path file;
    private final Properties data = new Properties();
    private final BridgeClient client;
    private final ScheduledExecutorService saves = Executors.newSingleThreadScheduledExecutor();
    private ScheduledFuture<?> pending;

    private WorldBridge(Path file, int port) throws IOException {
        this.file = file;
        if (Files.exists(file)) {
            try (var in = Files.newInputStream(file)) { data.load(in); }
        } else {
            data.setProperty("world", UUID.randomUUID().toString());
            save();
        }
        UUID world = UUID.fromString(Objects.requireNonNull(data.getProperty("world"), "Missing world UUID"));
        List<Device> devices = new ArrayList<>();
        for (String key : data.stringPropertyNames()) {
            if (key.equals("world")) continue;
            String[] p = key.split(" ");
            String[] v = data.getProperty(key).split(" ");
            devices.add(new Device(UUID.fromString(v[0]), p[0], Integer.parseInt(p[1]),
                    Integer.parseInt(p[2]), Integer.parseInt(p[3]), Boolean.parseBoolean(v[1])));
        }
        if (devices.size() > 4096) throw new IOException("Device capacity exceeded");
        client = new BridgeClient(world, port);
        devices.forEach(client::put);
        LOG.log(System.Logger.Level.INFO, "ANA-LINE Bridge world " + world + " port " + port);
    }

    static void start(MinecraftServer server) {
        int port = Integer.getInteger("analine.bridge.port", 19841);
        if (port == 0 || LIVE.containsKey(server)) return;
        try {
            LIVE.put(server, new WorldBridge(server.getWorldPath(LevelResource.ROOT)
                    .resolve("analine-bridge.properties"), port));
        } catch (IOException | RuntimeException e) {
            LOG.log(System.Logger.Level.ERROR, "Bridge disabled for this save", e);
        }
    }

    static void update(ServerLevel level, BlockPos pos, boolean present) {
        WorldBridge bridge = LIVE.get(level.getServer());
        if (bridge == null) return;
        String dim = level.dimension().location().toString();
        String key = dim + " " + pos.getX() + " " + pos.getY() + " " + pos.getZ();
        String old = bridge.data.getProperty(key);
        if (!present && old == null) return;
        if (old == null && bridge.data.size() > 4096) {
            LOG.log(System.Logger.Level.WARNING, "ANA-LINE device capacity reached");
            return;
        }
        UUID id = old == null ? UUID.randomUUID() : UUID.fromString(old.split(" ")[0]);
        if (present) {
            boolean powered = level.hasNeighborSignal(pos);
            String value = id + " " + powered;
            if (value.equals(old)) return;
            bridge.data.setProperty(key, value);
            bridge.client.put(new Device(id, dim, pos.getX(), pos.getY(), pos.getZ(), powered));
        } else {
            bridge.data.remove(key);
            bridge.client.remove(id);
        }
        bridge.scheduleSave();
    }

    private synchronized void scheduleSave() {
        if (pending != null) return;
        pending = saves.schedule(() -> {
            synchronized (this) { pending = null; }
            try { save(); }
            catch (IOException e) { LOG.log(System.Logger.Level.ERROR, "Bridge save failed", e); }
        }, 500, TimeUnit.MILLISECONDS);
    }

    private void save() throws IOException {
        Properties snapshot = (Properties) data.clone();
        Path temp = Files.createTempFile(file.getParent(), ".analine-", ".tmp");
        try {
            try (var out = Files.newOutputStream(temp)) { snapshot.store(out, "ANA-LINE Bridge v1"); }
            try { Files.move(temp, file, ATOMIC_MOVE, REPLACE_EXISTING); }
            catch (AtomicMoveNotSupportedException e) { Files.move(temp, file, REPLACE_EXISTING); }
        } finally { Files.deleteIfExists(temp); }
    }

    static void stop(MinecraftServer server) {
        WorldBridge bridge = LIVE.remove(server);
        if (bridge == null) return;
        bridge.client.close();
        bridge.saves.shutdown();
        try {
            if (!bridge.saves.awaitTermination(5, TimeUnit.SECONDS))
                LOG.log(System.Logger.Level.WARNING, "Bridge save still pending");
        } catch (InterruptedException e) { Thread.currentThread().interrupt(); }
    }
}
