package org.analine.mc.radio.pack;

import java.io.IOException;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.Collection;
import java.util.Collections;
import java.util.List;
import java.util.Map;
import java.util.UUID;
import java.util.concurrent.ConcurrentHashMap;
import org.analine.mc.radio.RadioDeviceData;
import org.analine.mc.radio.RadioDeviceRegistry;

/**
 * Runtime registry for TaCZ-style ANA-LINE Radio Packs loaded from config/analine/radiopacks/.
 * Automatically syncs every pack radio's hardware RadioDeviceSpec into RadioDeviceRegistry
 * so server-side parameter validation works without writing any Java code.
 */
public final class RadioPackRegistry {
    public static final Path DEFAULT_DIR = Path.of("config", "analine", "radiopacks");

    private static final Map<String, RadioPackEntry> ENTRIES = new ConcurrentHashMap<>();
    private static volatile List<RadioPackMeta> loadedPacks = List.of();
    private static volatile List<String> lastErrors = List.of();

    private RadioPackRegistry() {}

    public static void loadDefault() {
        try {
            Files.createDirectories(DEFAULT_DIR);
        } catch (IOException ignored) {
        }
        reload(DEFAULT_DIR);
    }

    public static void reload(Path packsDir) {
        RadioPackLoader.LoadResult result = RadioPackLoader.loadDirectory(packsDir);
        ENTRIES.clear();
        for (RadioPackEntry entry : result.entries().values()) {
            ENTRIES.put(entry.id(), entry);
            RadioDeviceRegistry.registerOrReplace(entry.spec());
        }
        loadedPacks = Collections.unmodifiableList(result.packs());
        lastErrors = Collections.unmodifiableList(result.errors());
        for (String err : lastErrors) {
            System.getLogger("analine").log(System.Logger.Level.WARNING, "RadioPack: " + err);
        }
    }

    public static RadioPackEntry get(String id) {
        return id == null ? null : ENTRIES.get(id);
    }

    public static Collection<RadioPackEntry> all() {
        return Collections.unmodifiableCollection(ENTRIES.values());
    }

    public static List<RadioPackMeta> packs() {
        return loadedPacks;
    }

    public static List<String> errors() {
        return lastErrors;
    }

    public static RadioDeviceData createInitialData(String id, UUID deviceId) {
        RadioPackEntry entry = get(id);
        return entry == null ? null : entry.createInitialData(deviceId);
    }
}
