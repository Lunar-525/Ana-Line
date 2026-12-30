use crate::json::{parse_json, JsonValue};
use crate::protocol::{
    make_envelope, make_error, negotiate_protocol, new_uuid_v4, normalize_uuid, unix_time_ms,
    utc_server_sample, DevicePos, DeviceRecord, WorldKey, WorldRecord, DEFAULT_PORT,
    SERVER_MAX_PROTOCOL, SERVER_MIN_PROTOCOL, SERVER_VERSION, SUBPROTOCOL,
};
use crate::ws::{
    accept_websocket, read_http_request, read_ws_frame, write_http_json, write_ws_close,
    write_ws_frame, write_ws_text, Opcode,
};
use std::collections::{BTreeMap, HashMap, HashSet};
use std::io;
use std::net::{Shutdown, SocketAddr, TcpListener, TcpStream};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex};
use std::thread::{self, JoinHandle};
use std::time::{Duration, Instant};

#[derive(Debug, Clone)]
pub struct ServerConfig {
    pub bind_addr: String,
    pub port: u16,
    pub auth_token: Option<String>,
    pub heartbeat_interval_ms: u64,
    pub heartbeat_timeout_ms: u64,
}

impl Default for ServerConfig {
    fn default() -> Self {
        Self {
            bind_addr: "127.0.0.1".to_string(),
            port: DEFAULT_PORT,
            auth_token: None,
            heartbeat_interval_ms: 5_000,
            heartbeat_timeout_ms: 15_000,
        }
    }
}

#[derive(Debug, Clone, Copy)]
pub struct ServerStats {
    pub sessions: usize,
    pub worlds: usize,
    pub devices: usize,
}

struct SessionEntry {
    session_id: String,
    writer: Arc<Mutex<TcpStream>>,
    last_seen: Instant,
    worlds: HashSet<WorldKey>,
    handshaken: bool,
    is_host_engine: bool,
    is_player_client: bool,
    player_id: Option<String>,
    player_name: Option<String>,
}

struct SharedState {
    config: ServerConfig,
    sessions: HashMap<String, SessionEntry>,
    dimensions: BTreeMap<String, WorldRecord>,
    devices: BTreeMap<String, DeviceRecord>,
}

impl SharedState {
    fn new(config: ServerConfig) -> Self {
        Self {
            config,
            sessions: HashMap::new(),
            dimensions: BTreeMap::new(),
            devices: BTreeMap::new(),
        }
    }

    fn has_world(&self, key: &WorldKey) -> bool {
        self.dimensions
            .get(&key.dimension)
            .map(|w| w.world_id == key.world_id && w.dimension == key.dimension)
            .unwrap_or(false)
    }

    fn world_count(&self) -> usize {
        self.dimensions.len()
    }

    fn devices_in_world(&self, key: &WorldKey) -> Vec<JsonValue> {
        self.devices
            .values()
            .filter(|d| d.world_id == key.world_id && d.dimension == key.dimension)
            .map(DeviceRecord::to_json)
            .collect()
    }

    fn peer_writers_for_world(
        &self,
        key: &WorldKey,
        exclude_session: &str,
    ) -> Vec<Arc<Mutex<TcpStream>>> {
        self.sessions
            .values()
            .filter(|s| {
                s.handshaken
                    && s.session_id != exclude_session
                    && (s.is_host_engine || s.is_player_client || s.worlds.contains(key))
            })
            .map(|s| Arc::clone(&s.writer))
            .collect()
    }

    fn server_writers(&self, exclude_session: &str) -> Vec<Arc<Mutex<TcpStream>>> {
        self.sessions
            .values()
            .filter(|s| {
                s.handshaken
                    && s.session_id != exclude_session
                    && !s.is_host_engine
                    && !s.is_player_client
            })
            .map(|s| Arc::clone(&s.writer))
            .collect()
    }
}

pub struct BridgeServer {
    local_addr: SocketAddr,
    running: Arc<AtomicBool>,
    state: Arc<Mutex<SharedState>>,
    accept_thread: Option<JoinHandle<()>>,
    sweeper_thread: Option<JoinHandle<()>>,
}

impl BridgeServer {
    pub fn start(config: ServerConfig) -> io::Result<Self> {
        let listener = TcpListener::bind((config.bind_addr.as_str(), config.port))?;
        let local_addr = listener.local_addr()?;
        listener.set_nonblocking(true)?;

        let running = Arc::new(AtomicBool::new(true));
        let state = Arc::new(Mutex::new(SharedState::new(config)));

        let accept_running = Arc::clone(&running);
        let accept_state = Arc::clone(&state);
        let accept_thread = thread::spawn(move || {
            while accept_running.load(Ordering::Relaxed) {
                match listener.accept() {
                    Ok((stream, _addr)) => {
                        let st = Arc::clone(&accept_state);
                        let run = Arc::clone(&accept_running);
                        thread::spawn(move || handle_connection(stream, st, run));
                    }
                    Err(e) if e.kind() == io::ErrorKind::WouldBlock => {
                        thread::sleep(Duration::from_millis(15));
                    }
                    Err(_) => {
                        thread::sleep(Duration::from_millis(25));
                    }
                }
            }
        });

        let sweep_running = Arc::clone(&running);
        let sweep_state = Arc::clone(&state);
        let sweeper_thread = thread::spawn(move || {
            while sweep_running.load(Ordering::Relaxed) {
                thread::sleep(Duration::from_millis(200));
                let mut expired = Vec::new();
                let mut disconnected_players: Vec<(String, Option<String>)> = Vec::new();
                let server_targets: Vec<Arc<Mutex<TcpStream>>>;
                {
                    let mut guard = sweep_state.lock().unwrap();
                    let timeout = Duration::from_millis(guard.config.heartbeat_timeout_ms);
                    let now = Instant::now();
                    let ids: Vec<String> = guard
                        .sessions
                        .iter()
                        .filter(|(_, s)| now.duration_since(s.last_seen) > timeout)
                        .map(|(id, _)| id.clone())
                        .collect();
                    for id in ids {
                        if let Some(entry) = guard.sessions.remove(&id) {
                            if let Some(pid) = entry.player_id {
                                disconnected_players.push((pid, entry.player_name));
                            }
                            expired.push(entry.writer);
                        }
                    }
                    server_targets = if disconnected_players.is_empty() {
                        Vec::new()
                    } else {
                        guard.server_writers("")
                    };
                }
                for writer in expired {
                    if let Ok(mut s) = writer.lock() {
                        let _ = write_ws_close(&mut s, 4000, "heartbeat timeout");
                        let _ = s.shutdown(Shutdown::Both);
                    }
                }
                for (pid, pname) in disconnected_players {
                    let mut payload = JsonValue::object();
                    payload.insert("playerId", pid);
                    if let Some(n) = pname {
                        payload.insert("playerName", n);
                    }
                    let msg = make_envelope("player_disconnected", None, payload);
                    for target in &server_targets {
                        send_json(target, &msg);
                    }
                }
            }
        });

        Ok(Self {
            local_addr,
            running,
            state,
            accept_thread: Some(accept_thread),
            sweeper_thread: Some(sweeper_thread),
        })
    }

    pub fn local_addr(&self) -> SocketAddr {
        self.local_addr
    }

    pub fn ws_url(&self) -> String {
        format!("ws://{}/ws", self.local_addr)
    }

    pub fn stats(&self) -> ServerStats {
        let guard = self.state.lock().unwrap();
        ServerStats {
            sessions: guard.sessions.len(),
            worlds: guard.world_count(),
            devices: guard.devices.len(),
        }
    }

    pub fn shutdown(&mut self) {
        if !self.running.swap(false, Ordering::SeqCst) {
            return;
        }
        let writers: Vec<Arc<Mutex<TcpStream>>> = {
            let mut guard = self.state.lock().unwrap();
            guard.sessions.drain().map(|(_, s)| s.writer).collect()
        };
        for w in writers {
            if let Ok(mut s) = w.lock() {
                let _ = write_ws_close(&mut s, 1001, "server shutting down");
                let _ = s.shutdown(Shutdown::Both);
            }
        }
        if let Some(h) = self.accept_thread.take() {
            let _ = h.join();
        }
        if let Some(h) = self.sweeper_thread.take() {
            let _ = h.join();
        }
    }
}

impl Drop for BridgeServer {
    fn drop(&mut self) {
        self.shutdown();
    }
}

fn handle_connection(
    mut stream: TcpStream,
    state: Arc<Mutex<SharedState>>,
    running: Arc<AtomicBool>,
) {
    let _ = stream.set_nonblocking(false);
    let _ = stream.set_nodelay(true);
    let _ = stream.set_write_timeout(Some(Duration::from_millis(250)));
    let _ = stream.set_read_timeout(Some(Duration::from_secs(5)));

    let req = match read_http_request(&mut stream) {
        Ok(r) => r,
        Err(_) => return,
    };

    if req.method != "GET" {
        let _ = write_http_json(
            &mut stream,
            "405 Method Not Allowed",
            r#"{"error":"method not allowed"}"#,
        );
        return;
    }

    match req.path.as_str() {
        "/api/v1/health" => {
            let _ = write_http_json(&mut stream, "200 OK", r#"{"status":"ok"}"#);
            return;
        }
        "/api/v1/info" => {
            let info = {
                let guard = state.lock().unwrap();
                let mut obj = JsonValue::object();
                obj.insert("serverVersion", SERVER_VERSION);
                obj.insert("subprotocol", SUBPROTOCOL);
                obj.insert("minProtocolVersion", SERVER_MIN_PROTOCOL);
                obj.insert("maxProtocolVersion", SERVER_MAX_PROTOCOL);
                obj.insert("sessions", guard.sessions.len());
                obj.insert("worlds", guard.world_count());
                obj.insert("devices", guard.devices.len());
                obj.to_json_string()
            };
            let _ = write_http_json(&mut stream, "200 OK", &info);
            return;
        }
        "/api/v1/state" => {
            let body = {
                let guard = state.lock().unwrap();
                let mut obj = JsonValue::object();
                obj.insert("serverVersion", SERVER_VERSION);
                obj.insert("subprotocol", SUBPROTOCOL);
                obj.insert("sessions", guard.sessions.len());
                let mut worlds = JsonValue::array();
                // Keep the legacy single-scene field deterministic, preferring a populated overworld.
                let populated: HashSet<&str> = guard.devices.values()
                    .map(|d| d.dimension.as_str()).collect();
                let primary = guard.dimensions.keys().min_by_key(|dim| {
                    (!populated.contains(dim.as_str()), dim.as_str() != "minecraft:overworld")
                });
                obj.insert("world", JsonValue::Null);
                for w in guard.dimensions.values() {
                    let mut wj = JsonValue::object();
                    wj.insert("worldId", w.world_id.as_str());
                    wj.insert("dimension", w.dimension.as_str());
                    wj.insert("worldName", w.world_name.as_str());
                    if let Some(seed) = w.seed {
                        wj.insert("seed", seed);
                    }
                    wj.insert("seedHash", w.seed_hash.as_str());
                    wj.insert("seaLevel", w.sea_level);
                    wj.insert("minY", w.min_y);
                    wj.insert("maxY", w.max_y);
                    wj.insert("revision", w.revision);
                    if primary == Some(&w.dimension) {
                        obj.insert("world", wj.clone());
                    }
                    worlds.push(wj);
                }
                obj.insert("worlds", worlds);
                let mut devices = JsonValue::array();
                for d in guard.devices.values() {
                    devices.push(d.to_json());
                }
                obj.insert("devices", devices);
                obj.to_json_string()
            };
            let _ = write_http_json(&mut stream, "200 OK", &body);
            return;
        }
        "/ws" => {
            let is_upgrade = req
                .headers
                .get("upgrade")
                .map(|v| v.eq_ignore_ascii_case("websocket"))
                .unwrap_or(false);
            if !is_upgrade {
                let _ = write_http_json(
                    &mut stream,
                    "426 Upgrade Required",
                    r#"{"error":"websocket upgrade required"}"#,
                );
                return;
            }
            if accept_websocket(&mut stream, &req, SUBPROTOCOL).is_err() {
                return;
            }
        }
        _ => {
            let _ = write_http_json(&mut stream, "404 Not Found", r#"{"error":"not found"}"#);
            return;
        }
    }

    let writer_stream = match stream.try_clone() {
        Ok(s) => Arc::new(Mutex::new(s)),
        Err(_) => return,
    };
    let _ = stream.set_read_timeout(Some(Duration::from_millis(300)));

    let session_id = new_uuid_v4();
    {
        let mut guard = state.lock().unwrap();
        guard.sessions.insert(
            session_id.clone(),
            SessionEntry {
                session_id: session_id.clone(),
                writer: Arc::clone(&writer_stream),
                last_seen: Instant::now(),
                worlds: HashSet::new(),
                handshaken: false,
                is_host_engine: false,
                is_player_client: false,
                player_id: None,
                player_name: None,
            },
        );
    }

    let mut handshaken = false;
    while running.load(Ordering::Relaxed) {
        let frame = match read_ws_frame(&mut stream) {
            Ok(f) => f,
            Err(e)
                if e.kind() == io::ErrorKind::WouldBlock
                    || e.kind() == io::ErrorKind::TimedOut =>
            {
                let still_alive = state.lock().unwrap().sessions.contains_key(&session_id);
                if !still_alive {
                    break;
                }
                continue;
            }
            Err(_) => break,
        };

        {
            let mut guard = state.lock().unwrap();
            if let Some(entry) = guard.sessions.get_mut(&session_id) {
                entry.last_seen = Instant::now();
            } else {
                break;
            }
        }

        match frame.opcode {
            Opcode::Close => {
                if let Ok(mut w) = writer_stream.lock() {
                    let _ = write_ws_close(&mut w, 1000, "normal closure");
                }
                break;
            }
            Opcode::Ping => {
                if let Ok(mut w) = writer_stream.lock() {
                    let _ = write_ws_frame(&mut w, Opcode::Pong, &frame.payload, None);
                }
            }
            Opcode::Pong => {}
            Opcode::Binary => {
                if handshaken {
                    handle_binary_audio(&session_id, &frame.payload, &state);
                }
            }
            Opcode::Text => {
                let text = match std::str::from_utf8(&frame.payload) {
                    Ok(t) => t,
                    Err(_) => {
                        send_json(
                            &writer_stream,
                            &make_error(None, "INVALID_MESSAGE", "UTF-8 decode failed", None),
                        );
                        continue;
                    }
                };
                let should_close =
                    handle_text_message(&session_id, text, &mut handshaken, &state, &writer_stream);
                if should_close {
                    break;
                }
            }
        }
    }

    let (removed_player, server_targets) = {
        let mut guard = state.lock().unwrap();
        let removed = guard.sessions.remove(&session_id);
        let player = removed.and_then(|e| e.player_id.map(|pid| (pid, e.player_name)));
        let targets = if player.is_some() {
            guard.server_writers(&session_id)
        } else {
            Vec::new()
        };
        (player, targets)
    };
    if let Some((pid, pname)) = removed_player {
        let mut payload = JsonValue::object();
        payload.insert("playerId", pid);
        if let Some(n) = pname {
            payload.insert("playerName", n);
        }
        let msg = make_envelope("player_disconnected", None, payload);
        for target in server_targets {
            send_json(&target, &msg);
        }
    }
}

fn send_json(writer: &Arc<Mutex<TcpStream>>, value: &JsonValue) {
    let encoded = value.to_json_string();
    if let Ok(mut w) = writer.lock() {
        let _ = write_ws_text(&mut w, &encoded);
    }
}

fn handle_text_message(
    session_id: &str,
    text: &str,
    handshaken: &mut bool,
    state: &Arc<Mutex<SharedState>>,
    writer: &Arc<Mutex<TcpStream>>,
) -> bool {
    let env = match parse_json(text) {
        Ok(v) => v,
        Err(err) => {
            send_json(
                writer,
                &make_error(None, "INVALID_MESSAGE", &format!("JSON parse error: {err}"), None),
            );
            return false;
        }
    };

    let msg_type = match env.get("type").and_then(JsonValue::as_str) {
        Some(t) => t,
        None => {
            send_json(
                writer,
                &make_error(None, "INVALID_MESSAGE", "missing 'type'", None),
            );
            return false;
        }
    };
    let req_id = env.get("reqId").and_then(JsonValue::as_str);
    let payload = match env.get("payload") {
        Some(p) if p.as_object().is_some() => p,
        _ => {
            send_json(
                writer,
                &make_error(req_id, "INVALID_MESSAGE", "missing object 'payload'", None),
            );
            return false;
        }
    };

    if msg_type == "hello" {
        return handle_hello(session_id, req_id, payload, handshaken, state, writer);
    }

    if !*handshaken {
        send_json(
            writer,
            &make_error(
                req_id,
                "NOT_HANDSHAKEN",
                "must complete 'hello' handshake first",
                None,
            ),
        );
        return false;
    }

    match msg_type {
        "ping" => handle_ping(req_id, payload, writer),
        "world_register" => handle_world_register(session_id, req_id, payload, state, writer),
        "world_unregister" => handle_world_unregister(session_id, req_id, payload, state, writer),
        "device_upsert" => handle_device_upsert(session_id, req_id, payload, state, writer),
        "device_patch" => handle_device_patch(session_id, req_id, payload, state, writer),
        "device_remove" => handle_device_remove(session_id, req_id, payload, state, writer),
        "device_sync_request" => handle_device_sync_request(req_id, payload, state, writer),
        "device_telemetry" => handle_device_telemetry(session_id, payload, state),
        "device_control" => handle_device_control(session_id, req_id, payload, state, writer),
        other => {
            send_json(
                writer,
                &make_error(
                    req_id,
                    "INVALID_MESSAGE",
                    &format!("unknown message type '{other}'"),
                    None,
                ),
            );
        }
    }
    false
}

fn handle_hello(
    session_id: &str,
    req_id: Option<&str>,
    payload: &JsonValue,
    handshaken: &mut bool,
    state: &Arc<Mutex<SharedState>>,
    writer: &Arc<Mutex<TcpStream>>,
) -> bool {
    let client_min = payload
        .get("minProtocolVersion")
        .and_then(JsonValue::as_i64)
        .or_else(|| payload.get("protocolVersion").and_then(JsonValue::as_i64))
        .unwrap_or(0);
    let client_max = payload
        .get("maxProtocolVersion")
        .and_then(JsonValue::as_i64)
        .or_else(|| payload.get("protocolVersion").and_then(JsonValue::as_i64))
        .unwrap_or(0);

    let negotiated = match negotiate_protocol(
        client_min,
        client_max,
        SERVER_MIN_PROTOCOL,
        SERVER_MAX_PROTOCOL,
    ) {
        Some(v) => v,
        None => {
            let mut details = JsonValue::object();
            details.insert("serverMinProtocolVersion", SERVER_MIN_PROTOCOL);
            details.insert("serverMaxProtocolVersion", SERVER_MAX_PROTOCOL);
            send_json(
                writer,
                &make_error(
                    req_id,
                    "UNSUPPORTED_PROTOCOL",
                    "no overlapping protocol version",
                    Some(details),
                ),
            );
            if let Ok(mut w) = writer.lock() {
                let _ = write_ws_close(&mut w, 4001, "unsupported protocol");
            }
            return true;
        }
    };

    let (heartbeat_interval_ms, heartbeat_timeout_ms) = {
        let mut guard = state.lock().unwrap();
        if let Some(expected) = guard.config.auth_token.as_deref() {
            let provided = payload
                .get("authToken")
                .and_then(JsonValue::as_str)
                .unwrap_or("");
            if provided != expected {
                send_json(
                    writer,
                    &make_error(req_id, "AUTH_FAILED", "invalid authToken", None),
                );
                if let Ok(mut w) = writer.lock() {
                    let _ = write_ws_close(&mut w, 4003, "auth failed");
                }
                return true;
            }
        }
        let is_host = payload
            .get("platform")
            .and_then(JsonValue::as_str)
            .map(|p| p == "analine-host")
            .unwrap_or(false);
        let is_player = payload
            .get("sessionRole")
            .and_then(JsonValue::as_str)
            .map(|r| r == "player")
            .unwrap_or(false);
        let player_id = payload
            .get("playerId")
            .and_then(JsonValue::as_str)
            .and_then(normalize_uuid);
        let player_name = payload
            .get("playerName")
            .and_then(JsonValue::as_str)
            .filter(|s| !s.is_empty())
            .map(|s| s.to_string());
        if let Some(entry) = guard.sessions.get_mut(session_id) {
            entry.handshaken = true;
            entry.is_host_engine = is_host;
            entry.is_player_client = is_player;
            entry.player_id = player_id;
            entry.player_name = player_name;
            entry.last_seen = Instant::now();
        }
        (
            guard.config.heartbeat_interval_ms,
            guard.config.heartbeat_timeout_ms,
        )
    };

    *handshaken = true;
    let mut caps = JsonValue::array();
    caps.push("world_registry");
    caps.push("device_sync");
    caps.push("clock_sync");
    caps.push("telemetry");
    caps.push("live_audio");
    caps.push("multiplayer_control");

    let mut resp = JsonValue::object();
    resp.insert("sessionId", session_id);
    resp.insert("protocolVersion", negotiated);
    resp.insert("serverVersion", SERVER_VERSION);
    resp.insert("heartbeatIntervalMs", heartbeat_interval_ms);
    resp.insert("heartbeatTimeoutMs", heartbeat_timeout_ms);
    resp.insert("serverSample", utc_server_sample());
    resp.insert("capabilities", caps);

    send_json(writer, &make_envelope("welcome", req_id, resp));
    false
}

fn handle_ping(req_id: Option<&str>, payload: &JsonValue, writer: &Arc<Mutex<TcpStream>>) {
    let t1 = unix_time_ms();
    let t0 = payload.get("t0").and_then(JsonValue::as_i64).unwrap_or(t1);
    let t2 = unix_time_ms();
    let mut resp = JsonValue::object();
    resp.insert("t0", t0);
    resp.insert("t1", t1);
    resp.insert("t2", t2);
    resp.insert("serverSample", utc_server_sample());
    send_json(writer, &make_envelope("pong", req_id, resp));
}

fn handle_world_register(
    session_id: &str,
    req_id: Option<&str>,
    payload: &JsonValue,
    state: &Arc<Mutex<SharedState>>,
    writer: &Arc<Mutex<TcpStream>>,
) {
    let world_id = match payload
        .get("worldId")
        .and_then(JsonValue::as_str)
        .and_then(normalize_uuid)
    {
        Some(id) => id,
        None => {
            send_json(
                writer,
                &make_error(req_id, "INVALID_MESSAGE", "valid UUID 'worldId' required", None),
            );
            return;
        }
    };
    let dimension = match payload
        .get("dimension")
        .and_then(JsonValue::as_str)
        .filter(|s| !s.is_empty())
    {
        Some(d) => d.to_string(),
        None => {
            send_json(
                writer,
                &make_error(req_id, "INVALID_MESSAGE", "non-empty 'dimension' required", None),
            );
            return;
        }
    };
    let world_name = payload
        .get("worldName")
        .and_then(JsonValue::as_str)
        .unwrap_or("world")
        .to_string();
    let seed = payload.get("seed").and_then(JsonValue::as_i64);
    let seed_hash = payload
        .get("seedHash")
        .and_then(JsonValue::as_str)
        .unwrap_or("")
        .to_string();
    let sea_level = payload
        .get("seaLevel")
        .and_then(JsonValue::as_i64)
        .unwrap_or(63);
    let min_y = payload.get("minY").and_then(JsonValue::as_i64).unwrap_or(-64);
    let max_y = payload.get("maxY").and_then(JsonValue::as_i64).unwrap_or(320);

    let key = WorldKey {
        world_id: world_id.clone(),
        dimension: dimension.clone(),
    };

    let (revision, devices) = {
        let mut guard = state.lock().unwrap();
        let same_world = guard.has_world(&key);
        let rev = if same_world {
            let existing = guard.dimensions.get_mut(&dimension).unwrap();
            existing.world_name = world_name;
            if seed.is_some() {
                existing.seed = seed;
            }
            existing.seed_hash = seed_hash;
            existing.sea_level = sea_level;
            existing.min_y = min_y;
            existing.max_y = max_y;
            existing.revision += 1;
            existing.revision
        } else {
            // Changing saves resets the scene. Loading another dimension in this save does not.
            if guard.dimensions.values().any(|w| w.world_id != world_id) {
                guard.dimensions.clear();
                guard.devices.clear();
                for sess in guard.sessions.values_mut() {
                    sess.worlds.clear();
                }
            }
            guard.dimensions.insert(dimension.clone(), WorldRecord {
                world_id: world_id.clone(),
                dimension: dimension.clone(),
                world_name,
                seed,
                seed_hash,
                sea_level,
                min_y,
                max_y,
                revision: 1,
            });
            1
        };
        if let Some(sess) = guard.sessions.get_mut(session_id) {
            sess.worlds.insert(key.clone());
        }
        (rev, guard.devices_in_world(&key))
    };

    let mut resp = JsonValue::object();
    resp.insert("worldId", world_id);
    resp.insert("dimension", dimension);
    if let Some(s) = seed {
        resp.insert("seed", s);
    }
    resp.insert("revision", revision);
    resp.insert("devices", JsonValue::Array(devices));
    send_json(writer, &make_envelope("world_registered", req_id, resp));
}

fn handle_world_unregister(
    session_id: &str,
    req_id: Option<&str>,
    payload: &JsonValue,
    state: &Arc<Mutex<SharedState>>,
    writer: &Arc<Mutex<TcpStream>>,
) {
    let world_id = match payload
        .get("worldId")
        .and_then(JsonValue::as_str)
        .and_then(normalize_uuid)
    {
        Some(id) => id,
        None => {
            send_json(
                writer,
                &make_error(req_id, "INVALID_MESSAGE", "valid UUID 'worldId' required", None),
            );
            return;
        }
    };
    let dimension = match payload
        .get("dimension")
        .and_then(JsonValue::as_str)
        .filter(|s| !s.is_empty())
    {
        Some(d) => d.to_string(),
        None => {
            send_json(
                writer,
                &make_error(req_id, "INVALID_MESSAGE", "non-empty 'dimension' required", None),
            );
            return;
        }
    };

    let key = WorldKey {
        world_id: world_id.clone(),
        dimension: dimension.clone(),
    };
    {
        let mut guard = state.lock().unwrap();
        if let Some(sess) = guard.sessions.get_mut(session_id) {
            sess.worlds.remove(&key);
        }
    }

    let mut resp = JsonValue::object();
    resp.insert("worldId", world_id);
    resp.insert("dimension", dimension);
    send_json(writer, &make_envelope("world_unregistered", req_id, resp));
}

fn handle_device_upsert(
    session_id: &str,
    req_id: Option<&str>,
    payload: &JsonValue,
    state: &Arc<Mutex<SharedState>>,
    writer: &Arc<Mutex<TcpStream>>,
) {
    let world_id = match payload
        .get("worldId")
        .and_then(JsonValue::as_str)
        .and_then(normalize_uuid)
    {
        Some(id) => id,
        None => {
            send_json(
                writer,
                &make_error(req_id, "INVALID_MESSAGE", "valid UUID 'worldId' required", None),
            );
            return;
        }
    };
    let dimension = match payload
        .get("dimension")
        .and_then(JsonValue::as_str)
        .filter(|s| !s.is_empty())
    {
        Some(d) => d.to_string(),
        None => {
            send_json(
                writer,
                &make_error(req_id, "INVALID_MESSAGE", "non-empty 'dimension' required", None),
            );
            return;
        }
    };
    let kind = match payload
        .get("kind")
        .and_then(JsonValue::as_str)
        .filter(|s| !s.is_empty())
    {
        Some(k) => k.to_string(),
        None => {
            send_json(
                writer,
                &make_error(req_id, "INVALID_MESSAGE", "non-empty 'kind' required", None),
            );
            return;
        }
    };
    let pos = match payload.get("pos").and_then(DevicePos::from_json) {
        Some(p) => p,
        None => {
            send_json(
                writer,
                &make_error(req_id, "INVALID_MESSAGE", "valid 'pos' {x,y,z} required", None),
            );
            return;
        }
    };
    let device_id = match payload.get("deviceId").and_then(JsonValue::as_str) {
        Some(raw) if !raw.is_empty() => match normalize_uuid(raw) {
            Some(valid) => valid,
            None => {
                send_json(
                    writer,
                    &make_error(req_id, "INVALID_MESSAGE", "invalid UUID 'deviceId'", None),
                );
                return;
            }
        },
        _ => new_uuid_v4(),
    };
    let dev_state = payload
        .get("state")
        .and_then(JsonValue::as_object)
        .cloned()
        .unwrap_or_default();

    let key = WorldKey {
        world_id: world_id.clone(),
        dimension: dimension.clone(),
    };

    let (record_json, peers) = {
        let mut guard = state.lock().unwrap();
        if !guard.has_world(&key) {
            send_json(
                writer,
                &make_error(
                    req_id,
                    "WORLD_NOT_REGISTERED",
                    "world must be registered before device upsert",
                    None,
                ),
            );
            return;
        }
        let next_rev = guard
            .devices
            .get(&device_id)
            .map(|d| d.revision + 1)
            .unwrap_or(1);
        let record = DeviceRecord {
            device_id: device_id.clone(),
            world_id,
            dimension,
            kind,
            pos,
            revision: next_rev,
            state: dev_state,
        };
        let json = record.to_json();
        guard.devices.insert(device_id, record);
        let peers = guard.peer_writers_for_world(&key, session_id);
        (json, peers)
    };

    send_json(writer, &make_envelope("device_state", req_id, record_json.clone()));
    let broadcast = make_envelope("device_state", None, record_json);
    for peer in peers {
        send_json(&peer, &broadcast);
    }
}

fn handle_device_patch(
    session_id: &str,
    req_id: Option<&str>,
    payload: &JsonValue,
    state: &Arc<Mutex<SharedState>>,
    writer: &Arc<Mutex<TcpStream>>,
) {
    let device_id = match payload
        .get("deviceId")
        .and_then(JsonValue::as_str)
        .and_then(normalize_uuid)
    {
        Some(id) => id,
        None => {
            send_json(
                writer,
                &make_error(req_id, "INVALID_MESSAGE", "valid UUID 'deviceId' required", None),
            );
            return;
        }
    };
    let pos_patch = payload.get("pos").and_then(DevicePos::from_json);
    let state_patch = payload.get("state").and_then(JsonValue::as_object);

    let (record_json, peers) = {
        let mut guard = state.lock().unwrap();
        let (json, key) = match guard.devices.get_mut(&device_id) {
            Some(existing) => {
                if let Some(p) = pos_patch {
                    existing.pos = p;
                }
                if let Some(patch_map) = state_patch {
                    for (k, v) in patch_map {
                        existing.state.insert(k.clone(), v.clone());
                    }
                }
                existing.revision += 1;
                let key = WorldKey {
                    world_id: existing.world_id.clone(),
                    dimension: existing.dimension.clone(),
                };
                (existing.to_json(), key)
            }
            None => {
                send_json(
                    writer,
                    &make_error(req_id, "NOT_FOUND", "device not found", None),
                );
                return;
            }
        };
        let peers = guard.peer_writers_for_world(&key, session_id);
        (json, peers)
    };

    send_json(writer, &make_envelope("device_state", req_id, record_json.clone()));
    let broadcast = make_envelope("device_state", None, record_json);
    for peer in peers {
        send_json(&peer, &broadcast);
    }
}

fn handle_device_remove(
    session_id: &str,
    req_id: Option<&str>,
    payload: &JsonValue,
    state: &Arc<Mutex<SharedState>>,
    writer: &Arc<Mutex<TcpStream>>,
) {
    let device_id = match payload
        .get("deviceId")
        .and_then(JsonValue::as_str)
        .and_then(normalize_uuid)
    {
        Some(id) => id,
        None => {
            send_json(
                writer,
                &make_error(req_id, "INVALID_MESSAGE", "valid UUID 'deviceId' required", None),
            );
            return;
        }
    };

    let (removed_payload, peers) = {
        let mut guard = state.lock().unwrap();
        let removed = match guard.devices.remove(&device_id) {
            Some(r) => r,
            None => {
                send_json(
                    writer,
                    &make_error(req_id, "NOT_FOUND", "device not found", None),
                );
                return;
            }
        };
        let key = WorldKey {
            world_id: removed.world_id.clone(),
            dimension: removed.dimension.clone(),
        };
        let mut obj = JsonValue::object();
        obj.insert("deviceId", removed.device_id);
        obj.insert("worldId", removed.world_id);
        obj.insert("dimension", removed.dimension);
        let peers = guard.peer_writers_for_world(&key, session_id);
        (obj, peers)
    };

    send_json(
        writer,
        &make_envelope("device_removed", req_id, removed_payload.clone()),
    );
    let broadcast = make_envelope("device_removed", None, removed_payload);
    for peer in peers {
        send_json(&peer, &broadcast);
    }
}

fn handle_device_sync_request(
    req_id: Option<&str>,
    payload: &JsonValue,
    state: &Arc<Mutex<SharedState>>,
    writer: &Arc<Mutex<TcpStream>>,
) {
    let world_id = match payload
        .get("worldId")
        .and_then(JsonValue::as_str)
        .and_then(normalize_uuid)
    {
        Some(id) => id,
        None => {
            send_json(
                writer,
                &make_error(req_id, "INVALID_MESSAGE", "valid UUID 'worldId' required", None),
            );
            return;
        }
    };
    let dimension = match payload
        .get("dimension")
        .and_then(JsonValue::as_str)
        .filter(|s| !s.is_empty())
    {
        Some(d) => d.to_string(),
        None => {
            send_json(
                writer,
                &make_error(req_id, "INVALID_MESSAGE", "non-empty 'dimension' required", None),
            );
            return;
        }
    };
    let key = WorldKey {
        world_id: world_id.clone(),
        dimension: dimension.clone(),
    };
    let devices = {
        let guard = state.lock().unwrap();
        if !guard.has_world(&key) {
            send_json(
                writer,
                &make_error(req_id, "WORLD_NOT_REGISTERED", "world not registered", None),
            );
            return;
        }
        guard.devices_in_world(&key)
    };

    let mut resp = JsonValue::object();
    resp.insert("worldId", world_id);
    resp.insert("dimension", dimension);
    resp.insert("devices", JsonValue::Array(devices));
    send_json(writer, &make_envelope("device_snapshot", req_id, resp));
}

fn handle_device_telemetry(
    session_id: &str,
    payload: &JsonValue,
    state: &Arc<Mutex<SharedState>>,
) {
    let peers: Vec<Arc<Mutex<TcpStream>>> = {
        let guard = state.lock().unwrap();
        guard
            .sessions
            .values()
            .filter(|s| s.handshaken && s.session_id != session_id)
            .map(|s| Arc::clone(&s.writer))
            .collect()
    };
    if peers.is_empty() {
        return;
    }
    let msg = make_envelope("device_telemetry", None, payload.clone());
    for peer in peers {
        send_json(&peer, &msg);
    }
}

fn handle_device_control(
    session_id: &str,
    req_id: Option<&str>,
    payload: &JsonValue,
    state: &Arc<Mutex<SharedState>>,
    writer: &Arc<Mutex<TcpStream>>,
) {
    let device_id = match payload
        .get("deviceId")
        .and_then(JsonValue::as_str)
        .and_then(normalize_uuid)
    {
        Some(id) => id,
        None => {
            send_json(
                writer,
                &make_error(req_id, "INVALID_MESSAGE", "valid UUID 'deviceId' required", None),
            );
            return;
        }
    };
    let dev_state = match payload.get("state") {
        Some(s) if s.as_object().is_some() => s.clone(),
        _ => {
            send_json(
                writer,
                &make_error(req_id, "INVALID_MESSAGE", "object 'state' required", None),
            );
            return;
        }
    };
    let (servers, session_pid, session_pname) = {
        let guard = state.lock().unwrap();
        let entry = guard.sessions.get(session_id);
        let pid = entry.and_then(|e| e.player_id.clone());
        let pname = entry.and_then(|e| e.player_name.clone());
        (guard.server_writers(session_id), pid, pname)
    };
    if servers.is_empty() {
        send_json(
            writer,
            &make_error(req_id, "NOT_FOUND", "no Minecraft server session connected", None),
        );
        return;
    }
    let player_id = payload
        .get("playerId")
        .and_then(JsonValue::as_str)
        .and_then(normalize_uuid)
        .or(session_pid);
    let player_name = payload
        .get("playerName")
        .and_then(JsonValue::as_str)
        .filter(|s| !s.is_empty())
        .map(|s| s.to_string())
        .or(session_pname);

    let mut fwd = JsonValue::object();
    fwd.insert("deviceId", device_id);
    if let Some(pid) = player_id {
        fwd.insert("playerId", pid);
    }
    if let Some(pname) = player_name {
        fwd.insert("playerName", pname);
    }
    fwd.insert("state", dev_state);
    let msg = make_envelope("device_control", req_id, fwd);
    for server in servers {
        send_json(&server, &msg);
    }
}

fn handle_binary_audio(
    session_id: &str,
    payload: &[u8],
    state: &Arc<Mutex<SharedState>>,
) {
    // Validate 40-byte ALMP header: magic "ALMP", version 1, frameType 1 (TX) or 2 (RX)
    if payload.len() < 40 || &payload[0..4] != b"ALMP" || payload[4] != 1 {
        return;
    }
    let frame_type = payload[5];
    if frame_type != 1 && frame_type != 2 {
        return;
    }
    let payload_len = u32::from_le_bytes([payload[36], payload[37], payload[38], payload[39]]) as usize;
    if payload_len > 65_536 || payload.len() != 40 + payload_len {
        return;
    }
    let peers: Vec<Arc<Mutex<TcpStream>>> = {
        let guard = state.lock().unwrap();
        let has_engine = guard.sessions.values().any(|s| s.handshaken && s.is_host_engine);
        guard
            .sessions
            .values()
            .filter(|s| {
                if !s.handshaken || s.session_id == session_id {
                    return false;
                }
                if frame_type == 1 {
                    // TX mic audio: send only to host engine(s) when present
                    !has_engine || s.is_host_engine
                } else {
                    // RX demod audio: send only to non-engine listeners (MC server / player clients)
                    !s.is_host_engine
                }
            })
            .map(|s| Arc::clone(&s.writer))
            .collect()
    };
    for peer in peers {
        // Non-blocking try_lock for live audio so one stalled peer never blocks other listeners
        if let Ok(mut w) = peer.try_lock() {
            let _ = write_ws_frame(&mut w, Opcode::Binary, payload, None);
        }
    }
}
