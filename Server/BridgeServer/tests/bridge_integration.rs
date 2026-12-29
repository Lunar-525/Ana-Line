use analine_bridge_server::json::{parse_json, JsonValue};
use analine_bridge_server::protocol::{is_valid_uuid, make_envelope, new_uuid_v4, SUBPROTOCOL};
use analine_bridge_server::ws::{compute_ws_accept, read_ws_frame, write_ws_frame, Opcode};
use analine_bridge_server::{BridgeServer, ServerConfig};
use std::io::{Read, Write};
use std::net::{SocketAddr, TcpStream};
use std::thread;
use std::time::Duration;

fn ws_connect(addr: SocketAddr) -> TcpStream {
    let mut stream = TcpStream::connect(addr).expect("connect");
    stream
        .set_read_timeout(Some(Duration::from_secs(3)))
        .expect("timeout");
    let key = "dGhlIHNhbXBsZSBub25jZQ==";
    let req = format!(
        "GET /ws HTTP/1.1\r\nHost: {addr}\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Key: {key}\r\nSec-WebSocket-Version: 13\r\nSec-WebSocket-Protocol: {SUBPROTOCOL}\r\n\r\n"
    );
    stream.write_all(req.as_bytes()).expect("write upgrade");
    stream.flush().expect("flush");

    let mut resp = Vec::new();
    let mut b = [0u8; 1];
    while !resp.ends_with(b"\r\n\r\n") {
        stream.read_exact(&mut b).expect("read upgrade resp");
        resp.push(b[0]);
    }
    let header = String::from_utf8(resp).expect("utf8");
    assert!(header.starts_with("HTTP/1.1 101"), "unexpected header: {header}");
    assert!(header.contains(&compute_ws_accept(key)));
    assert!(header.contains(SUBPROTOCOL));
    stream
}

fn send_msg(stream: &mut TcpStream, msg: &JsonValue) {
    let raw = msg.to_json_string();
    write_ws_frame(stream, Opcode::Text, raw.as_bytes(), Some([1, 2, 3, 4])).expect("send");
}

fn recv_msg(stream: &mut TcpStream) -> JsonValue {
    let frame = read_ws_frame(stream).expect("recv");
    assert_eq!(frame.opcode, Opcode::Text);
    let text = String::from_utf8(frame.payload).expect("utf8");
    parse_json(&text).expect("json")
}

#[test]
fn handshake_version_negotiation_world_and_device_sync() {
    let mut cfg = ServerConfig::default();
    cfg.port = 0;
    cfg.auth_token = Some("secret-token".to_string());
    let mut server = BridgeServer::start(cfg).expect("start server");
    let addr = server.local_addr();

    // 1. HTTP health & info
    {
        let mut s = TcpStream::connect(addr).expect("http");
        s.write_all(b"GET /api/v1/health HTTP/1.1\r\nHost: localhost\r\n\r\n")
            .unwrap();
        let mut buf = String::new();
        s.read_to_string(&mut buf).unwrap();
        assert!(buf.contains("200 OK"));
        assert!(buf.contains(r#"{"status":"ok"}"#));
    }

    // 2. Unsupported protocol version rejected
    {
        let mut bad = ws_connect(addr);
        let mut payload = JsonValue::object();
        payload.insert("minProtocolVersion", 9);
        payload.insert("maxProtocolVersion", 10);
        payload.insert("authToken", "secret-token");
        send_msg(&mut bad, &make_envelope("hello", Some("bad-1"), payload));
        let err = recv_msg(&mut bad);
        assert_eq!(err.get("type").and_then(JsonValue::as_str), Some("error"));
        assert_eq!(
            err.get("payload").and_then(|p| p.get("code")).and_then(JsonValue::as_str),
            Some("UNSUPPORTED_PROTOCOL")
        );
    }

    // 3. Two clients handshake, register same world, sync devices
    let mut c1 = ws_connect(addr);
    let mut c2 = ws_connect(addr);

    for (idx, client) in [&mut c1, &mut c2].into_iter().enumerate() {
        let mut p = JsonValue::object();
        p.insert("minProtocolVersion", 1);
        p.insert("maxProtocolVersion", 2);
        p.insert("clientName", format!("mc-client-{idx}"));
        p.insert("authToken", "secret-token");
        send_msg(client, &make_envelope("hello", Some("h1"), p));
        let welcome = recv_msg(client);
        assert_eq!(welcome.get("type").and_then(JsonValue::as_str), Some("welcome"));
        assert_eq!(
            welcome
                .get("payload")
                .and_then(|p| p.get("protocolVersion"))
                .and_then(JsonValue::as_i64),
            Some(1)
        );
    }

    // Heartbeat ping/pong
    let mut ping_p = JsonValue::object();
    ping_p.insert("t0", 123456789i64);
    send_msg(&mut c1, &make_envelope("ping", Some("p1"), ping_p));
    let pong = recv_msg(&mut c1);
    assert_eq!(pong.get("type").and_then(JsonValue::as_str), Some("pong"));
    assert_eq!(
        pong.get("payload").and_then(|p| p.get("t0")).and_then(JsonValue::as_i64),
        Some(123456789)
    );

    // Register world on both clients (with server seed)
    let world_id = new_uuid_v4();
    for client in [&mut c1, &mut c2] {
        let mut w = JsonValue::object();
        w.insert("worldId", world_id.as_str());
        w.insert("dimension", "minecraft:overworld");
        w.insert("worldName", "TestWorld");
        w.insert("seed", -4172144997902289642i64);
        send_msg(client, &make_envelope("world_register", Some("w1"), w));
        let reg = recv_msg(client);
        assert_eq!(
            reg.get("type").and_then(JsonValue::as_str),
            Some("world_registered")
        );
        assert_eq!(
            reg.get("payload").and_then(|p| p.get("seed")).and_then(JsonValue::as_i64),
            Some(-4172144997902289642i64)
        );
    }

    // Upsert device from c1 without deviceId -> server assigns UUIDv4 & broadcasts to c2
    let mut dev = JsonValue::object();
    dev.insert("worldId", world_id.as_str());
    dev.insert("dimension", "minecraft:overworld");
    dev.insert("kind", "signal_test");
    let mut pos = JsonValue::object();
    pos.insert("x", 10);
    pos.insert("y", 90);
    pos.insert("z", -5);
    dev.insert("pos", pos);
    let mut st = JsonValue::object();
    st.insert("lightLevel", 7);
    dev.insert("state", st);

    send_msg(&mut c1, &make_envelope("device_upsert", Some("d1"), dev));
    let ack1 = recv_msg(&mut c1);
    let bcast2 = recv_msg(&mut c2);
    assert_eq!(ack1.get("type").and_then(JsonValue::as_str), Some("device_state"));
    assert_eq!(bcast2.get("type").and_then(JsonValue::as_str), Some("device_state"));

    let assigned_id = ack1
        .get("payload")
        .and_then(|p| p.get("deviceId"))
        .and_then(JsonValue::as_str)
        .expect("assigned deviceId")
        .to_string();
    assert!(is_valid_uuid(&assigned_id));
    assert_eq!(
        bcast2
            .get("payload")
            .and_then(|p| p.get("deviceId"))
            .and_then(JsonValue::as_str),
        Some(assigned_id.as_str())
    );

    // Patch device from c1 -> revision increments to 2 & broadcasts to c2
    let mut patch = JsonValue::object();
    patch.insert("deviceId", assigned_id.as_str());
    let mut pst = JsonValue::object();
    pst.insert("powered", true);
    patch.insert("state", pst);
    send_msg(&mut c1, &make_envelope("device_patch", Some("d2"), patch));
    let pack1 = recv_msg(&mut c1);
    let pbcast2 = recv_msg(&mut c2);
    assert_eq!(
        pack1.get("payload").and_then(|p| p.get("revision")).and_then(JsonValue::as_i64),
        Some(2)
    );
    assert_eq!(
        pbcast2
            .get("payload")
            .and_then(|p| p.get("state"))
            .and_then(|s| s.get("powered"))
            .and_then(JsonValue::as_bool),
        Some(true)
    );

    // Remove device -> broadcasts device_removed
    let mut rem = JsonValue::object();
    rem.insert("deviceId", assigned_id.as_str());
    send_msg(&mut c1, &make_envelope("device_remove", Some("d3"), rem));
    let rack1 = recv_msg(&mut c1);
    let rbcast2 = recv_msg(&mut c2);
    assert_eq!(rack1.get("type").and_then(JsonValue::as_str), Some("device_removed"));
    assert_eq!(rbcast2.get("type").and_then(JsonValue::as_str), Some("device_removed"));

    server.shutdown();
}

#[test]
fn heartbeat_timeout_evicts_silent_session() {
    let mut cfg = ServerConfig::default();
    cfg.port = 0;
    cfg.heartbeat_interval_ms = 200;
    cfg.heartbeat_timeout_ms = 500;
    let mut server = BridgeServer::start(cfg).expect("start");
    let addr = server.local_addr();

    let mut c = ws_connect(addr);
    let mut p = JsonValue::object();
    p.insert("minProtocolVersion", 1);
    p.insert("maxProtocolVersion", 1);
    send_msg(&mut c, &make_envelope("hello", Some("h1"), p));
    let _welcome = recv_msg(&mut c);
    assert_eq!(server.stats().sessions, 1);

    // Stay silent past timeout
    thread::sleep(Duration::from_millis(900));
    assert_eq!(server.stats().sessions, 0);

    server.shutdown();
}
