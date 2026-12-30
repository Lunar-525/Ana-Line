package org.analine.mc;

import java.io.IOException;
import java.net.URI;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.StandardCopyOption;

final class HostSettings {
    static final String DEFAULT = "ws://127.0.0.1:19841/ws";
    private static final Path FILE = Path.of("config", "analine-host.txt");

    static String validate(String value) {
        String url = value.strip();
        URI uri = URI.create(url);
        if (url.length() > 512 || !("ws".equalsIgnoreCase(uri.getScheme()) || "wss".equalsIgnoreCase(uri.getScheme()))
                || uri.getHost() == null || uri.getUserInfo() != null || uri.getFragment() != null
                || uri.getQuery() != null || uri.getPort() == 0 || uri.getPort() > 65535
                || uri.getRawAuthority().endsWith(":")) throw new IllegalArgumentException("Invalid Host URL");
        return url;
    }

    static String read() {
        try {
            return Files.exists(FILE) ? validate(Files.readString(FILE)) : DEFAULT;
        } catch (IOException | IllegalArgumentException e) {
            return DEFAULT;
        }
    }

    static void save(String value) throws IOException {
        String url = validate(value);
        Files.createDirectories(FILE.getParent());
        Path temp = Files.createTempFile(FILE.getParent(), "analine-host", ".tmp");
        try {
            Files.writeString(temp, url + System.lineSeparator());
            Files.move(temp, FILE, StandardCopyOption.REPLACE_EXISTING);
        } finally {
            Files.deleteIfExists(temp);
        }
    }
}
