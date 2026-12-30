package org.analine.mc;

import java.io.IOException;
import java.net.URI;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.StandardCopyOption;

final class HostSettings {
    static final String DEFAULT = "ws://127.0.0.1:19841/ws";
    static final int DEFAULT_BUFFER_MS = 80;
    static final int[] BUFFER_PRESETS_MS = {40, 60, 80, 120, 160, 240};
    private static final Path FILE = Path.of("config", "analine-host.txt");
    private static final Path AUDIO_FILE = Path.of("config", "analine-audio.txt");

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

    static String[] readAudioDevices() {
        String inDev = "Default";
        String outDev = "Default";
        try {
            if (Files.exists(AUDIO_FILE)) {
                for (String line : Files.readAllLines(AUDIO_FILE)) {
                    if (line.startsWith("input=")) inDev = line.substring(6).strip();
                    else if (line.startsWith("output=")) outDev = line.substring(7).strip();
                }
            }
        } catch (IOException ignored) {
        }
        return new String[]{inDev.isEmpty() ? "Default" : inDev, outDev.isEmpty() ? "Default" : outDev};
    }

    static int readAudioBufferMs() {
        try {
            if (Files.exists(AUDIO_FILE)) {
                for (String line : Files.readAllLines(AUDIO_FILE)) {
                    if (line.startsWith("bufferMs=")) {
                        int v = Integer.parseInt(line.substring(9).strip());
                        return Math.max(20, Math.min(500, v));
                    }
                }
            }
        } catch (IOException | NumberFormatException ignored) {
        }
        return DEFAULT_BUFFER_MS;
    }

    static void saveAudioDevices(String inputDevice, String outputDevice) throws IOException {
        saveAudioSettings(inputDevice, outputDevice, readAudioBufferMs());
    }

    static void saveAudioSettings(String inputDevice, String outputDevice, int bufferMs) throws IOException {
        String inDev = (inputDevice == null || inputDevice.isBlank()) ? "Default" : inputDevice.strip();
        String outDev = (outputDevice == null || outputDevice.isBlank()) ? "Default" : outputDevice.strip();
        int buf = Math.max(20, Math.min(500, bufferMs));
        Files.createDirectories(AUDIO_FILE.getParent());
        Path temp = Files.createTempFile(AUDIO_FILE.getParent(), "analine-audio", ".tmp");
        try {
            Files.writeString(temp, "input=" + inDev + System.lineSeparator()
                    + "output=" + outDev + System.lineSeparator()
                    + "bufferMs=" + buf + System.lineSeparator());
            Files.move(temp, AUDIO_FILE, StandardCopyOption.REPLACE_EXISTING);
        } finally {
            Files.deleteIfExists(temp);
        }
    }
}
