//! Local Minecraft control bridge. One live writer owns each world.
use std::{
    collections::{HashMap, HashSet},
    io::{self, BufRead, BufReader, Read, Write},
    net::{TcpListener, TcpStream},
    sync::{
        atomic::{AtomicBool, Ordering},
        Arc, Mutex,
    },
    thread::{self, JoinHandle},
    time::{Duration, Instant},
};

type Worlds = Arc<Mutex<HashMap<String, Vec<String>>>>;
const TIMEOUT: Duration = Duration::from_secs(8);
const MAX_DEVICES: usize = 4096;

fn invalid() -> io::Error {
    io::Error::new(io::ErrorKind::InvalidData, "invalid bridge frame")
}
fn line(input: &mut BufReader<TcpStream>) -> io::Result<String> {
    let mut s = String::new();
    input.take(513).read_line(&mut s)?;
    if s.len() > 512 || !s.ends_with('\n') || !s.is_ascii() {
        return Err(invalid());
    }
    s.pop();
    Ok(s)
}
fn uuid(s: &str) -> bool {
    s.len() == 36
        && s.bytes().enumerate().all(|(i, b)| {
            if matches!(i, 8 | 13 | 18 | 23) {
                b == b'-'
            } else {
                b.is_ascii_hexdigit() && !b.is_ascii_uppercase()
            }
        })
}
fn device(s: &str) -> bool {
    let fields: Vec<_> = s.split(' ').collect();
    let [id, dim, x, y, z, power] = fields.as_slice() else {
        return false;
    };
    uuid(id)
        && dim.len() <= 128
        && dim.contains(':')
        && dim
            .bytes()
            .all(|b| b.is_ascii_lowercase() || b.is_ascii_digit() || b":_./-".contains(&b))
        && [x, y, z].iter().all(|n| n.parse::<i32>().is_ok())
        && matches!(*power, "0" | "1")
}

struct Registration {
    world: String,
    worlds: Worlds,
}
impl Drop for Registration {
    fn drop(&mut self) {
        self.worlds.lock().unwrap().remove(&self.world);
    }
}

fn serve(mut socket: TcpStream, worlds: Worlds) -> io::Result<()> {
    // Accepted sockets can inherit nonblocking mode on macOS and Windows.
    socket.set_nonblocking(false)?;
    socket.set_read_timeout(Some(TIMEOUT))?;
    socket.set_write_timeout(Some(TIMEOUT))?;
    socket.set_nodelay(true)?;
    let mut input = BufReader::new(socket.try_clone()?);
    let hello = line(&mut input)?;
    let fields: Vec<_> = hello.split(' ').collect();
    let ["HELLO", "analine-mc", min, max] = fields.as_slice() else {
        return Err(invalid());
    };
    if min.parse::<u16>().map_err(|_| invalid())? > 1
        || max.parse::<u16>().map_err(|_| invalid())? < 1
    {
        return writeln!(socket, "ERROR VERSION 1 1");
    }
    writeln!(socket, "WELCOME 1")?;
    let cmd = line(&mut input)?;
    let (kind, id) = cmd.split_once(' ').ok_or_else(invalid)?;
    if !uuid(id) {
        return Err(invalid());
    }
    if kind == "GET" {
        let snapshot = worlds.lock().unwrap().get(id).cloned();
        let Some(rows) = snapshot else {
            return writeln!(socket, "OFFLINE");
        };
        return write!(
            socket,
            "STATE {}\n{}",
            rows.len(),
            rows.iter().map(|r| format!("{r}\n")).collect::<String>()
        );
    }
    if kind != "WORLD" {
        return Err(invalid());
    }
    let busy = {
        use std::collections::hash_map::Entry;
        match worlds.lock().unwrap().entry(id.to_owned()) {
            Entry::Occupied(_) => true,
            Entry::Vacant(slot) => {
                slot.insert(Vec::new());
                false
            }
        }
    };
    if busy {
        return writeln!(socket, "ERROR BUSY");
    }
    let _registration = Registration {
        world: id.into(),
        worlds: worlds.clone(),
    };
    writeln!(socket, "REGISTERED {id}")?;
    loop {
        let msg = line(&mut input)?;
        if msg == "PING" {
            writeln!(socket, "PONG")?;
            continue;
        }
        let count: usize = msg
            .strip_prefix("SYNC ")
            .ok_or_else(invalid)?
            .parse()
            .map_err(|_| invalid())?;
        if count > MAX_DEVICES {
            return Err(invalid());
        }
        let mut rows = Vec::with_capacity(count);
        let mut ids = HashSet::new();
        let start = Instant::now();
        for _ in 0..count {
            let row = line(&mut input)?;
            if start.elapsed() > TIMEOUT || !device(&row) || !ids.insert(row[..36].to_owned()) {
                return Err(invalid());
            }
            rows.push(row);
        }
        worlds.lock().unwrap().insert(id.into(), rows);
        writeln!(socket, "ACK {count}")?;
    }
}
pub struct Server {
    pub port: u16,
    worlds: Worlds,
    stop: Arc<AtomicBool>,
    worker: Option<JoinHandle<()>>,
}
impl Server {
    pub fn start(port: u16) -> io::Result<Self> {
        let listener = TcpListener::bind(("127.0.0.1", port))?;
        listener.set_nonblocking(true)?;
        let port = listener.local_addr()?.port();
        let worlds = Worlds::default();
        let stop = Arc::new(AtomicBool::new(false));
        let (flag, registry) = (stop.clone(), worlds.clone());
        let worker = thread::Builder::new().spawn(move || {
            let mut sessions: Vec<(TcpStream, JoinHandle<()>)> = Vec::new();
            while !flag.load(Ordering::Acquire) {
                sessions.retain(|(_, j)| !j.is_finished());
                match listener.accept() {
                    Ok((s, _)) if sessions.len() < 64 => {
                        let Ok(control) = s.try_clone() else { continue };
                        let w = registry.clone();
                        if let Ok(j) = thread::Builder::new().spawn(move || {
                            let _ = serve(s, w);
                        }) {
                            sessions.push((control, j));
                        }
                    }
                    _ => thread::sleep(Duration::from_millis(20)),
                }
            }
            for (s, _) in &sessions {
                let _ = s.shutdown(std::net::Shutdown::Both);
            }
            for (_, j) in sessions {
                let _ = j.join();
            }
        })?;
        Ok(Self {
            port,
            worlds,
            stop,
            worker: Some(worker),
        })
    }
}
impl Drop for Server {
    fn drop(&mut self) {
        self.stop.store(true, Ordering::Release);
        if let Some(worker) = self.worker.take() {
            let _ = worker.join();
        }
    }
}

// The app owns one in-process instance. No raw pointers cross the ABI.
static APP: Mutex<Option<Server>> = Mutex::new(None);
#[no_mangle]
pub extern "C" fn analine_bridge_start(port: u16) -> u16 {
    let mut slot = APP.lock().unwrap();
    if let Some(s) = slot.as_ref() {
        return s.port;
    }
    *slot = Server::start(port).ok();
    slot.as_ref().map_or(0, |s| s.port)
}
#[no_mangle]
pub extern "C" fn analine_bridge_worlds() -> usize {
    APP.lock()
        .unwrap()
        .as_ref()
        .map_or(0, |s| s.worlds.lock().unwrap().len())
}
#[no_mangle]
pub extern "C" fn analine_bridge_stop() {
    *APP.lock().unwrap() = None;
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn embedded_lifecycle() {
        let port = analine_bridge_start(0);
        assert_ne!(port, 0);
        assert!(Server::start(port).is_err());
        let mut socket = TcpStream::connect(("127.0.0.1", port)).unwrap();
        writeln!(
            socket,
            "HELLO analine-mc 1 2\nWORLD 00000000-0000-0000-0000-000000000001"
        )
        .unwrap();
        let mut input = BufReader::new(socket);
        assert_eq!(line(&mut input).unwrap(), "WELCOME 1");
        assert!(line(&mut input).unwrap().starts_with("REGISTERED "));
        writeln!(input.get_mut(), "PING").unwrap();
        assert_eq!(line(&mut input).unwrap(), "PONG");
        assert_eq!(analine_bridge_worlds(), 1);
        analine_bridge_stop();
        assert_eq!(analine_bridge_worlds(), 0);
        assert!(line(&mut input).is_err());
    }
}
