use analine_bridge_server::{BridgeServer, ServerConfig};
use std::env;
use std::thread;
use std::time::Duration;

fn main() {
    let mut cfg = ServerConfig::default();
    let mut args = env::args().skip(1);
    while let Some(arg) = args.next() {
        match arg.as_str() {
            "--bind" => {
                if let Some(v) = args.next() {
                    cfg.bind_addr = v;
                }
            }
            "--port" => {
                if let Some(v) = args.next() {
                    cfg.port = v.parse().expect("invalid --port");
                }
            }
            "--auth-token" => {
                cfg.auth_token = args.next();
            }
            "--heartbeat-interval-ms" => {
                if let Some(v) = args.next() {
                    cfg.heartbeat_interval_ms = v.parse().expect("invalid --heartbeat-interval-ms");
                }
            }
            "--heartbeat-timeout-ms" => {
                if let Some(v) = args.next() {
                    cfg.heartbeat_timeout_ms = v.parse().expect("invalid --heartbeat-timeout-ms");
                }
            }
            "--help" | "-h" => {
                println!(
                    "analine-bridge-server [--bind 127.0.0.1] [--port 19841] [--auth-token TOKEN] [--heartbeat-interval-ms 5000] [--heartbeat-timeout-ms 15000]"
                );
                return;
            }
            other => {
                eprintln!("Unknown argument: {other}");
                std::process::exit(2);
            }
        }
    }

    let server = BridgeServer::start(cfg).expect("failed to start ANA-LINE Bridge Server");
    println!("LISTENING {}", server.local_addr());
    println!("ANA-LINE Bridge Server listening on {}", server.ws_url());

    loop {
        thread::sleep(Duration::from_secs(60));
    }
}
