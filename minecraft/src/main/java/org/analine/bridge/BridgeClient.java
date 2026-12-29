package org.analine.bridge;

import java.io.*;
import java.net.*;
import java.nio.charset.StandardCharsets;
import java.util.*;
import java.util.concurrent.*;

/** Java 17 standalone SDK. Only the worker performs socket I/O. */
public final class BridgeClient implements AutoCloseable {
    public record Device(UUID id, String dimension, int x, int y, int z, boolean powered) {
        public Device {
            Objects.requireNonNull(id);
            if (dimension.length() > 128 || !dimension.matches("[a-z0-9_.-]+:[a-z0-9_./-]+"))
                throw new IllegalArgumentException("Invalid dimension");
        }

        String wire() {
            return id + " " + dimension + " " + x + " " + y + " " + z + " " + (powered ? 1 : 0);
        }
    }

    public enum State { CONNECTING, ONLINE, RETRYING, INCOMPATIBLE, CLOSED }
    private final UUID world;
    private final int port;
    private final Map<UUID, Device> devices = new HashMap<>();
    private final Thread worker;
    private final ScheduledExecutorService timer;
    private volatile Socket active;
    private volatile State state = State.CONNECTING;
    private volatile boolean closed;
    private long revision;
    private volatile long acknowledged = -1;

    public BridgeClient(UUID world, int port) {
        this.world = Objects.requireNonNull(world);
        if (port < 1 || port > 65535) throw new IllegalArgumentException("Invalid port");
        this.port = port;
        timer = Executors.newSingleThreadScheduledExecutor(r -> daemon(r, "ANA-LINE timeout"));
        worker = daemon(this::run, "ANA-LINE Bridge");
        worker.start();
    }

    private static Thread daemon(Runnable r, String name) {
        Thread t = new Thread(r, name);
        t.setDaemon(true);
        return t;
    }

    public State state() { return closed ? State.CLOSED : state; }
    public synchronized boolean synced() { return state() == State.ONLINE && revision == acknowledged; }

    public synchronized void put(Device device) {
        if (closed) throw new IllegalStateException("closed");
        if (devices.size() >= 4096 && !devices.containsKey(device.id()))
            throw new IllegalStateException("Bridge device limit");
        if (!device.equals(devices.put(device.id(), device))) {
            revision++;
            notifyAll();
        }
    }

    public synchronized void remove(UUID id) {
        if (devices.remove(id) != null) {
            revision++;
            notifyAll();
        }
    }

    private static void disconnect(Socket socket) {
        if (socket != null) try { socket.close(); } catch (IOException ignored) {}
    }

    private void exchange(Socket socket, BufferedReader in, BufferedWriter out, String request, String expected)
            throws IOException {
        ScheduledFuture<?> timeout = timer.schedule(() -> disconnect(socket), 5, TimeUnit.SECONDS);
        try {
            out.write(request);
            out.write('\n');
            out.flush();
            StringBuilder result = new StringBuilder();
            int ch;
            while ((ch = in.read()) != '\n') {
                if (ch < 0 || result.length() >= 128) throw new IOException("Invalid reply");
                result.append((char) ch);
            }
            if (result.toString().startsWith("ERROR VERSION "))
                state = State.INCOMPATIBLE;
            if (!expected.contentEquals(result)) throw new IOException("Unexpected reply: " + result);
        } finally {
            timeout.cancel(false);
        }
    }

    private void session(Socket socket) throws IOException, InterruptedException {
        socket.connect(new InetSocketAddress("127.0.0.1", port), 2000);
        socket.setTcpNoDelay(true);
        var in = new BufferedReader(new InputStreamReader(socket.getInputStream(), StandardCharsets.US_ASCII));
        var out = new BufferedWriter(new OutputStreamWriter(socket.getOutputStream(), StandardCharsets.US_ASCII));
        exchange(socket, in, out, "HELLO analine-mc 1 1", "WELCOME 1");
        exchange(socket, in, out, "WORLD " + world, "REGISTERED " + world);
        acknowledged = -1;
        while (!closed) {
            long current;
            List<Device> snapshot;
            synchronized (this) {
                if (revision == acknowledged && !closed) wait(2000);
                if (closed) return;
                current = revision;
                snapshot = current == acknowledged ? null : List.copyOf(devices.values());
            }
            if (snapshot == null) {
                exchange(socket, in, out, "PING", "PONG");
            } else {
                StringBuilder body = new StringBuilder("SYNC ").append(snapshot.size());
                for (Device d : snapshot) body.append('\n').append(d.wire());
                exchange(socket, in, out, body.toString(), "ACK " + snapshot.size());
                acknowledged = current;
                state = State.ONLINE;
            }
        }
    }

    private void run() {
        int delay = 250;
        try {
            while (!closed) {
                try (Socket socket = new Socket()) {
                    active = socket;
                    if (closed) break;
                    state = State.CONNECTING;
                    session(socket);
                } catch (IOException | RejectedExecutionException ex) {
                    if (closed || state == State.INCOMPATIBLE) break;
                    if (state == State.ONLINE) delay = 250;
                    state = State.RETRYING;
                    Thread.sleep(delay);
                    delay = Math.min(8000, delay * 2);
                }
            }
        } catch (InterruptedException stopped) {
            Thread.currentThread().interrupt();
        } finally {
            timer.shutdownNow();
        }
    }

    @Override public void close() {
        closed = true;
        disconnect(active);
        worker.interrupt();
    }
}
