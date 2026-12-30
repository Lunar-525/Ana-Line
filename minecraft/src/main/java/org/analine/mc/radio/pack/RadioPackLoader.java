package org.analine.mc.radio.pack;

import java.io.IOException;
import java.io.InputStream;
import java.nio.charset.StandardCharsets;
import java.nio.file.DirectoryStream;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Enumeration;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.zip.ZipEntry;
import java.util.zip.ZipFile;
import org.analine.bridge.BridgeJson;
import org.analine.mc.radio.RadioDeviceData;
import org.analine.mc.radio.RadioDeviceSpec;

/**
 * Loads ANA-LINE Radio Packs (unpacked folders or .zip archives) from config/analine/radiopacks/.
 * Enforces strict schema validation, safe relative paths (no path traversal), and per-pack fault isolation.
 */
public final class RadioPackLoader {
    private static final int MAX_SCRIPT_BYTES = 32 * 1024;
    private static final int MAX_JSON_BYTES = 256 * 1024;
    private static final String ID_REGEX = "[a-z0-9_.-]+";
    private static final String FULL_ID_REGEX = "[a-z0-9_.-]+:[a-z0-9_./-]+";

    public record LoadResult(
            List<RadioPackMeta> packs,
            Map<String, RadioPackEntry> entries,
            List<String> errors
    ) {}

    private RadioPackLoader() {}

    public static LoadResult loadDirectory(Path packsDir) {
        List<RadioPackMeta> packs = new ArrayList<>();
        Map<String, RadioPackEntry> entries = new LinkedHashMap<>();
        List<String> errors = new ArrayList<>();

        if (packsDir == null || !Files.isDirectory(packsDir)) {
            return new LoadResult(packs, entries, errors);
        }

        try (DirectoryStream<Path> stream = Files.newDirectoryStream(packsDir)) {
            for (Path candidate : stream) {
                String name = candidate.getFileName().toString();
                if (name.startsWith(".")) {
                    continue;
                }
                if (Files.isDirectory(candidate)) {
                    loadFolderPack(candidate, packs, entries, errors);
                } else if (Files.isRegularFile(candidate) && name.toLowerCase(Locale.ROOT).endsWith(".zip")) {
                    loadZipPack(candidate, packs, entries, errors);
                }
            }
        } catch (IOException e) {
            errors.add("Failed to scan radio packs directory " + packsDir + ": " + e.getMessage());
        }

        return new LoadResult(packs, entries, errors);
    }

    public static LoadResult loadClasspathPack(ClassLoader classLoader, String resourceRoot, List<String> radioJsonPaths) {
        List<RadioPackMeta> packs = new ArrayList<>();
        Map<String, RadioPackEntry> entries = new LinkedHashMap<>();
        List<String> errors = new ArrayList<>();
        ClassLoader cl = classLoader != null ? classLoader : RadioPackLoader.class.getClassLoader();
        String base = resourceRoot.endsWith("/") ? resourceRoot : resourceRoot + "/";

        PackReader reader = new PackReader() {
            @Override
            public String readUtf8(String relativePath, int maxBytes) throws IOException {
                String clean = sanitizeRelativePath(relativePath);
                try (InputStream in = cl.getResourceAsStream(base + clean)) {
                    if (in == null) {
                        throw new IOException("Missing classpath resource: " + base + clean);
                    }
                    byte[] bytes = in.readNBytes(maxBytes + 1);
                    if (bytes.length > maxBytes) {
                        throw new IOException("Resource exceeds size limit (" + maxBytes + " bytes): " + clean);
                    }
                    return new String(bytes, StandardCharsets.UTF_8);
                }
            }

            @Override
            public List<String> listRadioDefinitionPaths() {
                return radioJsonPaths == null ? List.of() : List.copyOf(radioJsonPaths);
            }
        };
        loadPack("builtin:" + resourceRoot, reader, packs, entries, errors);
        return new LoadResult(packs, entries, errors);
    }

    private interface PackReader {
        String readUtf8(String relativePath, int maxBytes) throws IOException;
        List<String> listRadioDefinitionPaths() throws IOException;
    }

    private static void loadFolderPack(Path root, List<RadioPackMeta> packs,
                                       Map<String, RadioPackEntry> entries, List<String> errors) {
        Path normRoot = root.toAbsolutePath().normalize();
        PackReader reader = new PackReader() {
            @Override
            public String readUtf8(String relativePath, int maxBytes) throws IOException {
                String clean = sanitizeRelativePath(relativePath);
                Path resolved = normRoot.resolve(clean).normalize();
                if (!resolved.startsWith(normRoot) || !Files.isRegularFile(resolved)) {
                    throw new IOException("Missing or invalid pack file: " + relativePath);
                }
                long size = Files.size(resolved);
                if (size > maxBytes) {
                    throw new IOException("File exceeds size limit (" + maxBytes + " bytes): " + relativePath);
                }
                return Files.readString(resolved, StandardCharsets.UTF_8);
            }

            @Override
            public List<String> listRadioDefinitionPaths() throws IOException {
                List<String> found = new ArrayList<>();
                Path dataDir = normRoot.resolve("data");
                if (!Files.isDirectory(dataDir)) {
                    return found;
                }
                try (var walk = Files.walk(dataDir, 4)) {
                    walk.filter(Files::isRegularFile).forEach(p -> {
                        String rel = normRoot.relativize(p).toString().replace('\\', '/');
                        if (isRadioJsonPath(rel)) {
                            found.add(rel);
                        }
                    });
                }
                found.sort(String::compareTo);
                return found;
            }
        };
        loadPack(root.getFileName().toString(), reader, packs, entries, errors);
    }

    private static void loadZipPack(Path zipPath, List<RadioPackMeta> packs,
                                    Map<String, RadioPackEntry> entries, List<String> errors) {
        try (ZipFile zip = new ZipFile(zipPath.toFile(), StandardCharsets.UTF_8)) {
            PackReader reader = new PackReader() {
                @Override
                public String readUtf8(String relativePath, int maxBytes) throws IOException {
                    String clean = sanitizeRelativePath(relativePath);
                    ZipEntry entry = zip.getEntry(clean);
                    if (entry == null || entry.isDirectory()) {
                        throw new IOException("Missing zip entry: " + relativePath);
                    }
                    try (InputStream in = zip.getInputStream(entry)) {
                        byte[] bytes = in.readNBytes(maxBytes + 1);
                        if (bytes.length > maxBytes) {
                            throw new IOException("Zip entry exceeds size limit (" + maxBytes + " bytes): " + relativePath);
                        }
                        return new String(bytes, StandardCharsets.UTF_8);
                    }
                }

                @Override
                public List<String> listRadioDefinitionPaths() {
                    List<String> found = new ArrayList<>();
                    Enumeration<? extends ZipEntry> en = zip.entries();
                    while (en.hasMoreElements()) {
                        ZipEntry e = en.nextElement();
                        if (!e.isDirectory() && isRadioJsonPath(e.getName())) {
                            found.add(e.getName());
                        }
                    }
                    found.sort(String::compareTo);
                    return found;
                }
            };
            loadPack(zipPath.getFileName().toString(), reader, packs, entries, errors);
        } catch (IOException e) {
            errors.add("[" + zipPath.getFileName() + "] Cannot open zip: " + e.getMessage());
        }
    }

    private static void loadPack(String sourceLabel, PackReader reader,
                                 List<RadioPackMeta> packs,
                                 Map<String, RadioPackEntry> entries,
                                 List<String> errors) {
        RadioPackMeta meta;
        try {
            String metaRaw = reader.readUtf8("radiopack.meta.json", MAX_JSON_BYTES);
            meta = parseMeta(BridgeJson.parseObject(metaRaw));
        } catch (Exception e) {
            errors.add("[" + sourceLabel + "] Invalid radiopack.meta.json: " + e.getMessage());
            return;
        }
        packs.add(meta);

        List<String> radioPaths;
        try {
            radioPaths = reader.listRadioDefinitionPaths();
        } catch (IOException e) {
            errors.add("[" + meta.packId() + "] Failed to list radio definitions: " + e.getMessage());
            return;
        }

        for (String relPath : radioPaths) {
            try {
                String jsonRaw = reader.readUtf8(relPath, MAX_JSON_BYTES);
                RadioPackEntry entry = parseRadioEntry(meta, relPath, BridgeJson.parseObject(jsonRaw), reader);
                entries.put(entry.id(), entry);
            } catch (Exception e) {
                errors.add("[" + meta.packId() + "] " + relPath + ": " + e.getMessage());
            }
        }
    }

    private static RadioPackMeta parseMeta(Map<String, Object> obj) {
        int schema = (int) BridgeJson.getLong(obj, "schema_version", -1);
        if (schema != RadioPackMeta.SUPPORTED_SCHEMA_VERSION) {
            throw new IllegalArgumentException("Unsupported schema_version: " + schema);
        }
        String packId = BridgeJson.getString(obj, "pack_id", "").trim();
        if (!packId.matches(ID_REGEX)) {
            throw new IllegalArgumentException("Invalid pack_id: " + packId);
        }
        String name = BridgeJson.getString(obj, "name", packId).trim();
        if (name.isEmpty() || name.length() > 64) {
            throw new IllegalArgumentException("Invalid pack name");
        }
        String version = BridgeJson.getString(obj, "version", "0.1.0").trim();
        String author = BridgeJson.getString(obj, "author", "").trim();
        String license = BridgeJson.getString(obj, "license", "").trim();
        String description = BridgeJson.getString(obj, "description", "").trim();
        return new RadioPackMeta(schema, packId, name, version, author, license, description);
    }

    @SuppressWarnings("unchecked")
    private static RadioPackEntry parseRadioEntry(RadioPackMeta meta, String relPath,
                                                  Map<String, Object> obj, PackReader reader) throws IOException {
        String derivedId = deriveIdFromPath(relPath);
        String id = BridgeJson.getString(obj, "id", derivedId).trim();
        if (!id.matches(FULL_ID_REGEX)) {
            throw new IllegalArgumentException("Invalid radio id: " + id);
        }
        String displayName = BridgeJson.getString(obj, "display_name", id).trim();
        String roleStr = BridgeJson.getString(obj, "role", "").trim().toUpperCase(Locale.ROOT);
        RadioDeviceSpec.Role role;
        try {
            role = RadioDeviceSpec.Role.valueOf(roleStr);
        } catch (IllegalArgumentException e) {
            throw new IllegalArgumentException("Invalid role (must be RX, TX, or TRX): " + roleStr);
        }

        Map<String, Object> freqObj = asMap(obj.get("frequency_hz"));
        double minFreq = getDouble(freqObj, "min", 100_000.0);
        double maxFreq = getDouble(freqObj, "max", 3_000_000_000.0);
        if (minFreq < 1_000.0 || maxFreq > 10_000_000_000.0 || minFreq > maxFreq) {
            throw new IllegalArgumentException("Invalid frequency_hz range: " + minFreq + ".." + maxFreq);
        }
        double defRx = clamp(getDouble(freqObj, "default_rx", (minFreq + maxFreq) * 0.5), minFreq, maxFreq);
        double defTx = clamp(getDouble(freqObj, "default_tx", defRx), minFreq, maxFreq);

        Map<String, Object> pwrObj = asMap(obj.get("tx_power_dbm"));
        double minPwr = getDouble(pwrObj, "min", 0.0);
        double maxPwr = getDouble(pwrObj, "max", 50.0);
        if (minPwr < -30.0 || maxPwr > 80.0 || minPwr > maxPwr) {
            throw new IllegalArgumentException("Invalid tx_power_dbm range: " + minPwr + ".." + maxPwr);
        }
        double defPwr = clamp(getDouble(pwrObj, "default", Math.min(40.0, maxPwr)), minPwr, maxPwr);

        Map<String, Object> gainObj = asMap(obj.get("rx_gain_db"));
        double minGain = getDouble(gainObj, "min", -20.0);
        double maxGain = getDouble(gainObj, "max", 80.0);
        if (minGain < -40.0 || maxGain > 100.0 || minGain > maxGain) {
            throw new IllegalArgumentException("Invalid rx_gain_db range: " + minGain + ".." + maxGain);
        }
        double defGain = clamp(getDouble(gainObj, "default", 0.0), minGain, maxGain);

        List<String> modes = asStringList(obj.get("modes"));
        if (modes.isEmpty()) {
            modes = Arrays.asList(RadioDeviceData.MODES);
        }
        String defMode = BridgeJson.getString(obj, "default_mode", modes.get(0));
        if (!modes.contains(defMode)) {
            defMode = modes.get(0);
        }

        List<String> antennas = asStringList(obj.get("antennas"));
        if (antennas.isEmpty()) {
            antennas = Arrays.asList(RadioDeviceData.ANTENNA_TYPES);
        }
        String defAntenna = BridgeJson.getString(obj, "default_antenna", antennas.get(0));
        if (!antennas.contains(defAntenna)) {
            defAntenna = antennas.get(0);
        }

        boolean forceLoadDefault = Boolean.TRUE.equals(obj.get("chunk_force_load_default"));

        String scriptPreset = "repeater";
        String luaScript = "";
        Map<String, Object> scriptObj = asMap(obj.get("script"));
        if (!scriptObj.isEmpty()) {
            scriptPreset = BridgeJson.getString(scriptObj, "preset", "repeater").trim();
            String scriptFile = BridgeJson.getString(scriptObj, "script_file", "").trim();
            String inlineLua = BridgeJson.getString(scriptObj, "lua", "");
            if (!scriptFile.isEmpty()) {
                if (!scriptFile.toLowerCase(Locale.ROOT).endsWith(".lua")) {
                    throw new IllegalArgumentException("script_file must end with .lua: " + scriptFile);
                }
                luaScript = reader.readUtf8(scriptFile, MAX_SCRIPT_BYTES);
                scriptPreset = "custom";
            } else if (!inlineLua.isBlank()) {
                if (inlineLua.getBytes(StandardCharsets.UTF_8).length > MAX_SCRIPT_BYTES) {
                    throw new IllegalArgumentException("Inline lua script exceeds " + MAX_SCRIPT_BYTES + " bytes");
                }
                luaScript = inlineLua;
                scriptPreset = "custom";
            }
        }

        Map<String, Object> panelObj = asMap(obj.get("panel"));
        String defaultTitle = displayName.length() > 32 ? displayName.substring(0, 32) : displayName;
        String panelTitle = BridgeJson.getString(panelObj, "title", defaultTitle);
        if (panelTitle.length() > 32) {
            throw new IllegalArgumentException("panel.title exceeds 32 UTF-16 chars");
        }
        String panelScreen = BridgeJson.getString(panelObj, "screen", "analine:default");
        int defaultAccent = role == RadioDeviceSpec.Role.TRX ? 0xFFA78BFA
                : (role == RadioDeviceSpec.Role.TX ? 0xFFFF9A2E : 0xFF39D3FF);
        int panelBg = parseColor(BridgeJson.getString(panelObj, "background", null), 0xF014171C);
        int panelAccent = parseColor(BridgeJson.getString(panelObj, "accent", null), defaultAccent);
        int panelFreq = parseColor(BridgeJson.getString(panelObj, "frequency", null), 0xFF8BE9FD);
        boolean showWaterfall = getBool(panelObj, "show_waterfall", true);
        boolean showSMeter = getBool(panelObj, "show_s_meter", true);
        boolean showAdvancedLua = getBool(panelObj, "show_advanced_lua", true);

        String modelId = BridgeJson.getString(obj, "model", "").trim();

        RadioDeviceSpec spec = new RadioDeviceSpec(
                id, role, minFreq, maxFreq, minPwr, maxPwr, minGain, maxGain, modes, antennas
        );

        return new RadioPackEntry(
                id, meta.packId(), displayName, spec,
                defRx, defTx, defPwr, defGain, defMode, defAntenna,
                forceLoadDefault, scriptPreset, luaScript,
                panelTitle, panelScreen, panelBg, panelAccent, panelFreq,
                showWaterfall, showSMeter, showAdvancedLua, modelId
        );
    }

    static String sanitizeRelativePath(String path) throws IOException {
        if (path == null || path.isBlank()) {
            throw new IOException("Empty relative path");
        }
        if (path.startsWith("/") || path.startsWith("\\") || path.contains("\\") || path.contains(":")) {
            throw new IOException("Absolute or backslash path forbidden: " + path);
        }
        String[] parts = path.split("/");
        for (String p : parts) {
            if (p.isEmpty() || ".".equals(p) || "..".equals(p)) {
                throw new IOException("Path traversal forbidden: " + path);
            }
        }
        return path;
    }

    private static boolean isRadioJsonPath(String rel) {
        // Matches data/<namespace>/radios/<name>.json
        if (rel == null || !rel.startsWith("data/") || !rel.endsWith(".json")) {
            return false;
        }
        String[] parts = rel.split("/");
        return parts.length == 4 && "radios".equals(parts[2]) && parts[1].matches(ID_REGEX);
    }

    private static String deriveIdFromPath(String rel) {
        String[] parts = rel.split("/");
        String ns = parts[1];
        String file = parts[3];
        String name = file.substring(0, file.length() - ".json".length());
        return ns + ":" + name;
    }

    @SuppressWarnings("unchecked")
    private static Map<String, Object> asMap(Object obj) {
        return obj instanceof Map<?, ?> m ? (Map<String, Object>) m : Map.of();
    }

    private static List<String> asStringList(Object obj) {
        List<String> out = new ArrayList<>();
        if (obj instanceof List<?> list) {
            for (Object item : list) {
                if (item instanceof String s && !s.isBlank()) {
                    out.add(s);
                }
            }
        }
        return out;
    }

    private static double getDouble(Map<String, Object> map, String key, double fallback) {
        Object v = map.get(key);
        return v instanceof Number n ? n.doubleValue() : fallback;
    }

    private static boolean getBool(Map<String, Object> map, String key, boolean fallback) {
        Object v = map.get(key);
        return v instanceof Boolean b ? b : fallback;
    }

    private static double clamp(double v, double lo, double hi) {
        return Math.max(lo, Math.min(hi, v));
    }

    private static int parseColor(String hex, int fallback) {
        if (hex == null || hex.isBlank()) {
            return fallback;
        }
        if (!hex.matches("#[a-fA-F0-9]{8}")) {
            throw new IllegalArgumentException("Invalid #AARRGGBB color: " + hex);
        }
        return Integer.parseUnsignedInt(hex.substring(1), 16);
    }
}
