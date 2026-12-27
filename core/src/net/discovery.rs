//! Discovery cadangan lewat UDP broadcast/multicast di port khusus.
//!
//! mDNS (libp2p + mdns-sd) kadang tidak saling melihat di Windows karena
//! firewall atau bentrok socket port 5353. Modul ini mengirim pengumuman
//! berkala berisi peer_id, nama, platform, dan listen address sehingga
//! perangkat tetap bisa saling menemukan tanpa bergantung pada mDNS.

use std::net::{IpAddr, Ipv4Addr, SocketAddr, SocketAddrV4, UdpSocket};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::Arc;
use std::thread::{self, JoinHandle};
use std::time::{Duration, Instant};

use serde::{Deserialize, Serialize};
use socket2::{Domain, Protocol, Socket, Type};

const DISCOVERY_PORT: u16 = 47123;
const MULTICAST_V4: Ipv4Addr = Ipv4Addr::new(239, 255, 42, 99);
const ANNOUNCE_INTERVAL: Duration = Duration::from_millis(1400);
const APP_ID: &str = "drople";

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct Announcement {
    pub app: String,
    pub peer_id: String,
    pub name: String,
    pub platform: String,
    pub addrs: Vec<String>,
}

pub struct BroadcastDiscovery {
    stop: Arc<AtomicBool>,
    thread: Option<JoinHandle<()>>,
}

impl BroadcastDiscovery {
    pub fn stop(&mut self) {
        self.stop.store(true, Ordering::Relaxed);
        if let Some(thread) = self.thread.take() {
            let _ = thread.join();
        }
    }
}

impl Drop for BroadcastDiscovery {
    fn drop(&mut self) {
        self.stop();
    }
}

fn bind_socket() -> std::io::Result<UdpSocket> {
    let socket = Socket::new(Domain::IPV4, Type::DGRAM, Some(Protocol::UDP))?;
    socket.set_reuse_address(true)?;
    #[cfg(unix)]
    let _ = socket.set_reuse_port(true);
    socket.bind(&SocketAddr::from(([0, 0, 0, 0], DISCOVERY_PORT)).into())?;
    socket.set_broadcast(true)?;
    let _ = socket.set_multicast_loop_v4(true);
    let _ = socket.set_multicast_ttl_v4(255);
    let _ = socket.join_multicast_v4(&MULTICAST_V4, &Ipv4Addr::UNSPECIFIED);
    let udp: UdpSocket = socket.into();
    udp.set_read_timeout(Some(Duration::from_millis(200)))?;
    Ok(udp)
}

fn send_targets() -> Vec<SocketAddr> {
    let mut targets = vec![
        SocketAddr::V4(SocketAddrV4::new(Ipv4Addr::BROADCAST, DISCOVERY_PORT)),
        SocketAddr::V4(SocketAddrV4::new(MULTICAST_V4, DISCOVERY_PORT)),
        SocketAddr::V4(SocketAddrV4::new(Ipv4Addr::LOCALHOST, DISCOVERY_PORT)),
    ];
    // Tebak broadcast subnet /24 dari alamat IP lokal agar broadcast tetap
    // sampai di LAN yang tidak memakai 255.255.255.255.
    if let Ok(probe) = UdpSocket::bind("0.0.0.0:0") {
        if probe.connect("8.8.8.8:80").is_ok() {
            if let Ok(local) = probe.local_addr() {
                if let IpAddr::V4(ip) = local.ip() {
                    let octets = ip.octets();
                    let directed = Ipv4Addr::new(octets[0], octets[1], octets[2], 255);
                    if directed != Ipv4Addr::BROADCAST {
                        targets.push(SocketAddr::V4(SocketAddrV4::new(
                            directed,
                            DISCOVERY_PORT,
                        )));
                    }
                }
            }
        }
    }
    targets
}

pub fn start<F, G>(
    local_peer_id: String,
    device_name: String,
    snapshot_addrs: F,
    on_peer: G,
) -> Option<BroadcastDiscovery>
where
    F: Fn() -> Vec<String> + Send + 'static,
    G: Fn(Announcement) + Send + 'static,
{
    let socket = match bind_socket() {
        Ok(socket) => socket,
        Err(e) => {
            eprintln!("drople: discovery UDP tidak aktif: {e}");
            return None;
        }
    };
    let targets = send_targets();
    let stop = Arc::new(AtomicBool::new(false));
    let stop_thread = Arc::clone(&stop);
    let platform = std::env::consts::OS.to_string();
    let thread = thread::Builder::new()
        .name("drople-udp-discovery".into())
        .spawn(move || {
            let mut buffer = vec![0u8; 8192];
            let mut last_announce: Option<Instant> = None;
            while !stop_thread.load(Ordering::Relaxed) {
                let now = Instant::now();
                let due = last_announce
                    .map(|at| now.duration_since(at) >= ANNOUNCE_INTERVAL)
                    .unwrap_or(true);
                if due {
                    last_announce = Some(now);
                    let announcement = Announcement {
                        app: APP_ID.to_string(),
                        peer_id: local_peer_id.clone(),
                        name: device_name.clone(),
                        platform: platform.clone(),
                        addrs: snapshot_addrs(),
                    };
                    if let Ok(payload) = serde_json::to_vec(&announcement) {
                        for target in &targets {
                            let _ = socket.send_to(&payload, target);
                        }
                    }
                }
                match socket.recv_from(&mut buffer) {
                    Ok((len, _from)) => {
                        let Ok(message) =
                            serde_json::from_slice::<Announcement>(&buffer[..len])
                        else {
                            continue;
                        };
                        if message.app != APP_ID
                            || message.peer_id == local_peer_id
                            || message.peer_id.trim().is_empty()
                        {
                            continue;
                        }
                        on_peer(message);
                    }
                    Err(e)
                        if e.kind() == std::io::ErrorKind::WouldBlock
                            || e.kind() == std::io::ErrorKind::TimedOut => {}
                    Err(_) => {}
                }
            }
        });
    match thread {
        Ok(thread) => Some(BroadcastDiscovery {
            stop,
            thread: Some(thread),
        }),
        Err(e) => {
            eprintln!("drople: gagal spawn discovery UDP: {e}");
            None
        }
    }
}
