use analine_bridge::Server;
fn main() -> Result<(), Box<dyn std::error::Error>> {
    let mut args = std::env::args().skip(1);
    let port = match args.next().as_deref() {
        None => 19841,
        Some("--port") => args.next().ok_or("missing port")?.parse()?,
        _ => return Err("usage: analine-bridge [--port PORT]".into()),
    };
    if args.next().is_some() {
        return Err("unexpected argument".into());
    }
    let server = Server::start(port)?;
    println!("READY 127.0.0.1:{}", server.port);
    loop {
        std::thread::park();
    }
}
