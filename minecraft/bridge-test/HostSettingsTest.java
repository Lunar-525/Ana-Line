package org.analine.mc;

import java.nio.file.Files;
import java.nio.file.Path;
import java.util.List;

// Run in a fresh temporary directory only.
public final class HostSettingsTest {
    public static void main(String[] args) throws Exception {
        if (Files.exists(Path.of("config"))) throw new AssertionError("Use an empty test directory");
        if (!HostSettings.DEFAULT.equals(HostSettings.read())) throw new AssertionError("default");
        String valid = "wss://[::1]:19841/ws";
        HostSettings.save("  " + valid + " ");
        for (String bad : List.of("", "https://radio/ws", "ws://:42", "ws://localhost:65536",
                "ws://user:password@example.org", "ws://localhost/ws?token=x", "ws://host/#a",
                "ws://host:", "ws://host:0", "ws://host/\nws://other")) {
            try {
                HostSettings.save(bad);
                throw new AssertionError("Accepted " + bad);
            } catch (IllegalArgumentException expected) {
                if (!valid.equals(HostSettings.read())) throw new AssertionError("lost previous setting");
            }
        }
        Files.writeString(Path.of("config/analine-host.txt"), "broken");
        if (!HostSettings.DEFAULT.equals(HostSettings.read())) throw new AssertionError("fallback");
        System.out.println("[OK] Host URL validation, persistence and fallback");
    }
}
