import org.analine.bridge.BridgeClient;
import org.analine.bridge.BridgeClient.Device;
import java.io.*;
import java.net.*;
import java.util.*;
import java.util.function.BooleanSupplier;

public class BridgeTest {
    static int port;
    static Process process;
    static String binary;

    static void start() throws Exception {
        process = new ProcessBuilder(binary, "--port", Integer.toString(port))
                .redirectError(ProcessBuilder.Redirect.INHERIT).start();
        String ready = process.inputReader().readLine();
        if (ready == null || !ready.startsWith("READY ")) throw new IOException("Server startup failed");
        port = Integer.parseInt(ready.split(":")[1]);
    }

    static String query(String hello, String command) throws IOException {
        try (var socket = new Socket("127.0.0.1", port)) {
            socket.setSoTimeout(3000);
            var out = new PrintWriter(socket.getOutputStream(), true);
            var in = new BufferedReader(new InputStreamReader(socket.getInputStream()));
            out.print(hello + "\n");
            out.flush();
            String reply = in.readLine();
            if (command == null) return reply;
            assert reply.equals("WELCOME 1");
            out.print(command + "\n");
            out.flush();
            reply = in.readLine();
            return "STATE 1".equals(reply) ? in.readLine() : reply;
        }
    }

    static String read(UUID world) throws IOException {
        return query("HELLO analine-mc 1 1", "GET " + world);
    }

    static void await(BooleanSupplier condition) throws Exception {
        for (int n = 0; n < 300; n++) {
            if (condition.getAsBoolean()) return;
            Thread.sleep(50);
        }
        throw new AssertionError("Timed out waiting for Bridge");
    }

    public static void main(String[] args) throws Exception {
        binary = args[0];
        UUID world = UUID.randomUUID(), id = UUID.randomUUID();
        try {
            start();
            assert query("HELLO analine-mc 1 3", null).equals("WELCOME 1");
            assert query("HELLO analine-mc 2 3", null).equals("ERROR VERSION 1 1");
            try (var client = new BridgeClient(world, port)) {
                client.put(new Device(id, "minecraft:overworld", -1, 90, 2, false));
                await(client::synced);
                assert read(world).equals(id + " minecraft:overworld -1 90 2 0");
                assert read(UUID.randomUUID()).equals("OFFLINE");
                assert query("HELLO analine-mc 1 1", "WORLD " + world).equals("ERROR BUSY");
                Thread.sleep(9000); // longer than the idle timeout
                assert client.synced() && read(world).startsWith(id.toString());
                process.destroyForcibly().waitFor();
                await(() -> !client.synced());
                client.put(new Device(id, "minecraft:overworld", -1, 90, 2, true));
                start();
                await(client::synced);
                assert read(world).equals(id + " minecraft:overworld -1 90 2 1");
                client.remove(id);
                await(client::synced);
                assert read(world).equals("STATE 0");
            }
            for (int n = 0; n < 50 && !read(world).equals("OFFLINE"); n++) Thread.sleep(40);
            assert read(world).equals("OFFLINE");
            System.out.println("BRIDGE_OK");
        } finally {
            if (process != null) process.destroyForcibly().waitFor();
        }
    }
}
