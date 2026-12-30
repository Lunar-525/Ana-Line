package org.analine.mc.radio.pack;

/**
 * Parsed radiopack.meta.json describing an ANA-LINE TaCZ-style Radio Pack.
 */
public record RadioPackMeta(
        int schemaVersion,
        String packId,
        String name,
        String version,
        String author,
        String license,
        String description
) {
    public static final int SUPPORTED_SCHEMA_VERSION = 1;
}
