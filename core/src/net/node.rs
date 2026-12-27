use std::collections::{BTreeMap, HashMap};
use std::fs::{File, OpenOptions};
use std::io::{Seek, SeekFrom, Write};
use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};

use base64::Engine;
use base64::engine::general_purpose::STANDARD as B64;
use futures::StreamExt;
use libp2p::identity::Keypair;
use libp2p::multiaddr::Protocol;
use libp2p::request_response::{self, Message as ReqResMessage, ProtocolSupport};
use libp2p::swarm::{NetworkBehaviour, SwarmEvent};
use libp2p::{
    Multiaddr, PeerId, StreamProtocol, Swarm, SwarmBuilder, dcutr, identify, mdns, noise, ping,
    relay, tcp, yamux,
};
use rusqlite::Connection;
use serde::Serialize;
use sha2::{Digest, Sha256};

use crate::db;
use crate::error::{DropleError, Result};
use crate::file::chunking;
use crate::net::identity;
use crate::net::pairing;
use crate::net::wire::WireMessage;
use crate::sync;

pub const WIRE_PROTOCOL: &str = "/drople/wire/1";
pub const RECEIVE_DIR_SETTING: &str = "file_receive_dir";

/// Batas waktu transfer yang kehilangan koneksi sebelum ditandai gagal.
const TRANSFER_DISCONNECT_GRACE: Duration = Duration::from_secs(15);
/// Batas waktu transfer yang terhubung tetapi tidak ada aktivitas, lalu dicoba
/// dilanjutkan otomatis.
const TRANSFER_IDLE_RESUME: Duration = Duration::from_secs(12);
/// Batas umur permintaan transfer masuk yang belum dijawab pengguna.
const PENDING_OFFER_TTL: Duration = Duration::from_secs(110);
/// Batas waktu tanpa aktivitas sebelum transfer yang masih terhubung ditandai gagal.
const TRANSFER_STALL_TIMEOUT: Duration = Duration::from_secs(120);
/// Batas waktu total sebuah transfer sebelum ditandai gagal.
const TRANSFER_MAX_DURATION: Duration = Duration::from_secs(30 * 60);
/// Batas waktu menunggu persetujuan pairing dari perangkat lain.
const PAIRING_TIMEOUT: Duration = Duration::from_secs(30);
/// Tenggang rekonsiliasi baris DB sebelum dianggap yatim dan digagalkan.
const TRANSFER_RECONCILE_GRACE: Duration = Duration::from_secs(30);
/// Jumlah maksimum percobaan ulang request yang gagal sebelum ditandai gagal.
const MAX_TRANSFER_ATTEMPTS: u32 = 5;
/// Tenggang sebelum peer yang sedang pairing/paired dihubungi ulang setelah
/// koneksinya putus, agar putus sesaat tidak langsung mengubah status.
const RECONNECT_GRACE: Duration = Duration::from_secs(2);
/// Jeda dasar backoff saat menghubungi ulang peer.
const REDIAL_BASE_DELAY: Duration = Duration::from_secs(2);
/// Jeda maksimum backoff redial.
const REDIAL_MAX_DELAY: Duration = Duration::from_secs(30);
/// Jumlah maksimum percobaan redial otomatis sebelum menunggu penemuan mDNS.
const MAX_REDIAL_ATTEMPTS: u32 = 8;
/// Umur maksimum penanda dial yang masih dianggap berjalan.
const DIAL_INFLIGHT_TTL: Duration = Duration::from_secs(15);
/// Batas waktu peer Android memeriksa port ADB lokalnya.
const ADB_PROBE_TIMEOUT: Duration = Duration::from_secs(8);
/// Batas waktu koneksi TCP ke port ADB lokal di perangkat Android.
const ADB_TARGET_CONNECT_TIMEOUT: Duration = Duration::from_secs(3);
/// Tenggang agar pemberitahuan putus manual terkirim sebelum transport ditutup.
const DISCONNECT_NOTICE_GRACE: Duration = Duration::from_millis(700);
/// Interval ping libp2p untuk mendeteksi koneksi half-open/dead lebih cepat.
const PEER_PING_INTERVAL: Duration = Duration::from_secs(8);
/// Batas tunggu balasan ping sebelum percobaan dianggap gagal.
const PEER_PING_TIMEOUT: Duration = Duration::from_secs(8);
/// Idle timeout transport sebagai jaring pengaman sekunder (ping adalah deteksi
/// utama). Nilai ini tidak boleh terlalu pendek agar koneksi sehat yang sedang
/// idle tidak terus-menerus diputus lalu disambung ulang.
const IDLE_CONNECTION_TIMEOUT: Duration = Duration::from_secs(120);

#[derive(Debug, Clone, Default, Serialize)]
pub struct PeerEntry {
    pub id: String,
    pub name: String,
    pub last_seen: i64,
    pub connected: bool,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub latency_ms: Option<u64>,
    pub addresses: Vec<String>,
    #[serde(default)]
    pub fingerprint: String,
    #[serde(default)]
    pub code: String,
    #[serde(default)]
    pub platform: String,
    /// `true` hanya untuk perangkat Drople yang terverifikasi (identify/beacon).
    #[serde(default)]
    pub verified: bool,
    /// `true` setelah perangkat lain menyetujui permintaan pairing.
    #[serde(default)]
    pub paired: bool,
    /// `true` selama permintaan pairing keluar menunggu persetujuan.
    #[serde(default)]
    pub connecting: bool,
    #[serde(default)]
    pub adb_target_enabled: bool,
    #[serde(default)]
    pub adb_target_port: u16,
}

/// Permintaan transfer file yang menunggu persetujuan pengguna.
#[derive(Debug, Clone, Default, Serialize)]
pub struct PendingFileOffer {
    pub transfer_id: String,
    pub peer_id: String,
    pub peer_name: String,
    pub file_name: String,
    pub file_size: i64,
    pub file_hash: String,
    pub created_at: i64,
}

#[derive(Debug, Clone, Default, Serialize)]
pub struct AdbTunnelStatus {
    pub target_enabled: bool,
    pub target_port: u16,
    pub tunnel_active: bool,
    pub incoming_active: bool,
    pub local_port: u16,
    pub peer_id: Option<String>,
    pub remote_port: u16,
}

#[derive(Debug, Clone, Default)]
pub struct SharedState {
    pub local_peer_id: String,
    pub local_fingerprint: String,
    pub local_code: String,
    pub listen_addrs: Vec<String>,
    pub peers: BTreeMap<String, PeerEntry>,
    pub pending_approvals: BTreeMap<String, String>,
    pub pending_file_offers: BTreeMap<String, PendingFileOffer>,
    pub rejected_peers: std::collections::HashSet<String>,
    pub pairing_notifications: Vec<(String, bool)>,
    pub adb_target_enabled: bool,
    pub adb_target_port: u16,
    pub adb_tunnel_active: bool,
    pub adb_tunnel_incoming_active: bool,
    pub adb_tunnel_local_port: u16,
    pub adb_tunnel_peer_id: Option<String>,
    pub adb_tunnel_remote_port: u16,
}

#[derive(Debug)]
enum NetworkCommand {
    DialPeer {
        peer_id: String,
        addrs: Vec<String>,
    },
    DialAddr(String),
    AddRelay(String),
    SyncPeer {
        peer_id: String,
    },
    SendFile {
        peer_id: String,
        transfer_id: String,
        file_path: String,
    },
    RequestPairing {
        peer_id: String,
        addrs: Vec<String>,
    },
    DisconnectPeer(String),
    ApprovePeer(String),
    RejectPeer(String),
    CancelTransfer(String),
    ApproveFile {
        transfer_id: String,
        reply: std::sync::mpsc::Sender<Result<()>>,
    },
    RejectFile {
        transfer_id: String,
        reply: std::sync::mpsc::Sender<Result<()>>,
    },
    DiscoveredName {
        peer_id: String,
        name: String,
    },
    DiscoveredPeer {
        peer_id: String,
        name: String,
        platform: String,
        addrs: Vec<String>,
    },
    SetAdbTarget {
        enabled: bool,
        port: u16,
    },
    StartAdbTunnel {
        peer_id: String,
        target_port: u16,
        reply: std::sync::mpsc::Sender<Result<u16>>,
    },
    AdbProbeOutcome {
        peer_id: PeerId,
        target_port: u16,
        ready: bool,
        message: String,
        reply: std::sync::mpsc::Sender<Result<u16>>,
    },
    AdbProbeReply {
        channel: request_response::ResponseChannel<WireMessage>,
        ready: bool,
        port: u16,
        message: String,
    },
    StopAdbTunnel,
    TunnelLocalAccepted {
        peer_id: PeerId,
        tunnel_id: String,
        target_port: u16,
        stream: tokio::net::TcpStream,
    },
    TunnelConnectResult {
        tunnel_id: String,
        peer_id: PeerId,
        write_tx: Option<tokio::sync::mpsc::UnboundedSender<Vec<u8>>>,
        channel: request_response::ResponseChannel<WireMessage>,
        error: Option<String>,
    },
    TunnelSendData {
        peer_id: PeerId,
        tunnel_id: String,
        seq: u64,
        data: String,
    },
    TunnelSendClose {
        peer_id: PeerId,
        tunnel_id: String,
        seq: u64,
    },
    Shutdown,
    ShutdownQuiet,
}

#[derive(NetworkBehaviour)]
#[behaviour(prelude = "libp2p::swarm::derive_prelude")]
struct DropleBehaviour {
    relay: relay::client::Behaviour,
    dcutr: dcutr::Behaviour,
    mdns: mdns::tokio::Behaviour,
    identify: identify::Behaviour,
    ping: ping::Behaviour,
    wire:
        request_response::Behaviour<request_response::json::codec::Codec<WireMessage, WireMessage>>,
}

struct OutboundTransfer {
    peer: PeerId,
    file_name: String,
    file_size: i64,
    file_hash: String,
    chunks: Vec<chunking::FileChunk>,
    next_index: usize,
    offer_acked: bool,
    started: Instant,
    last_activity: Instant,
    attempts: u32,
}

struct IncomingTransfer {
    peer: PeerId,
    file: File,
    path: PathBuf,
    hasher: Sha256,
    expected_hash: String,
    written: i64,
    received: std::collections::HashSet<u32>,
    last_activity: Instant,
}

struct PendingOffer {
    peer: PeerId,
    file_name: String,
    file_size: i64,
    file_hash: String,
    channel: request_response::ResponseChannel<WireMessage>,
    created: Instant,
}

#[derive(Clone, Copy, PartialEq)]
enum PendingKind {
    Offer,
    Chunk,
    Done,
}

struct PendingAction {
    transfer_id: String,
    kind: PendingKind,
}

struct TunnelSession {
    peer: PeerId,
    write_tx: tokio::sync::mpsc::UnboundedSender<Vec<u8>>,
    next_seq: u64,
    reorder: BTreeMap<u64, Vec<u8>>,
    close_at_seq: Option<u64>,
}

impl TunnelSession {
    fn new(peer: PeerId, write_tx: tokio::sync::mpsc::UnboundedSender<Vec<u8>>) -> Self {
        Self {
            peer,
            write_tx,
            next_seq: 0,
            reorder: BTreeMap::new(),
            close_at_seq: None,
        }
    }

    fn push_data(&mut self, seq: u64, bytes: Vec<u8>) -> bool {
        if seq < self.next_seq {
            return true;
        }
        if seq == self.next_seq {
            if self.write_tx.send(bytes).is_err() {
                return false;
            }
            self.next_seq += 1;
            while let Some(queued) = self.reorder.remove(&self.next_seq) {
                if self.write_tx.send(queued).is_err() {
                    return false;
                }
                self.next_seq += 1;
            }
        } else {
            self.reorder.insert(seq, bytes);
        }
        true
    }

    fn should_close(&self) -> bool {
        self.close_at_seq
            .map(|s| self.next_seq >= s)
            .unwrap_or(false)
    }
}

struct PendingTunnel {
    tunnel_id: String,
    peer: PeerId,
    stream: tokio::net::TcpStream,
}

struct PendingAdbProbe {
    peer: PeerId,
    target_port: u16,
    reply: std::sync::mpsc::Sender<Result<u16>>,
    started: Instant,
}

struct PendingDisconnect {
    peer: PeerId,
    started: Instant,
}

struct ReconnectState {
    attempts: u32,
    next_at: Instant,
}

#[derive(Default)]
struct WireState {
    outbound: HashMap<String, OutboundTransfer>,
    pending: HashMap<request_response::OutboundRequestId, PendingAction>,
    incoming: HashMap<String, IncomingTransfer>,
    pending_offers: HashMap<String, PendingOffer>,
    pairing_outbound: std::collections::HashSet<PeerId>,
    pairing_started: HashMap<PeerId, Instant>,
    pairing_requests: HashMap<request_response::OutboundRequestId, PeerId>,
    pairing_inbound: HashMap<String, request_response::ResponseChannel<WireMessage>>,
    manually_disconnected: std::collections::HashSet<PeerId>,
    dialing: HashMap<PeerId, Instant>,
    reconnects: HashMap<PeerId, ReconnectState>,
    tunnels: HashMap<String, TunnelSession>,
    pending_tunnels: HashMap<request_response::OutboundRequestId, PendingTunnel>,
    adb_probes: HashMap<request_response::OutboundRequestId, PendingAdbProbe>,
    pending_disconnects: HashMap<request_response::OutboundRequestId, PendingDisconnect>,
    tunnel_listener: Option<tokio::task::AbortHandle>,
}

pub struct NodeHandle {
    local_peer_id: String,
    cmd_tx: async_channel::Sender<NetworkCommand>,
    shared: Arc<Mutex<SharedState>>,
    done_rx: std::sync::mpsc::Receiver<()>,
}

impl NodeHandle {
    pub fn local_peer_id(&self) -> &str {
        &self.local_peer_id
    }

    pub fn snapshot(&self) -> SharedState {
        self.shared.lock().map(|s| s.clone()).unwrap_or_default()
    }

    pub fn take_pairing_notifications(&self) -> Vec<(String, bool)> {
        self.shared
            .lock()
            .map(|mut state| std::mem::take(&mut state.pairing_notifications))
            .unwrap_or_default()
    }

    pub fn wait_listen_addr(&self, timeout: Duration) {
        let started = std::time::Instant::now();
        while started.elapsed() < timeout {
            if !self.snapshot().listen_addrs.is_empty() {
                return;
            }
            std::thread::sleep(Duration::from_millis(20));
        }
    }

    pub fn dial_peer(&self, peer_id: &str, addrs: &[String]) {
        let _ = self.cmd_tx.send_blocking(NetworkCommand::DialPeer {
            peer_id: peer_id.to_string(),
            addrs: addrs.to_vec(),
        });
    }

    pub fn dial_addr(&self, addr: &str) {
        let _ = self
            .cmd_tx
            .send_blocking(NetworkCommand::DialAddr(addr.to_string()));
    }

    pub fn add_relay(&self, addr: &str) {
        let _ = self
            .cmd_tx
            .send_blocking(NetworkCommand::AddRelay(addr.to_string()));
    }

    pub fn request_sync(&self, peer_id: &str) {
        let _ = self.cmd_tx.send_blocking(NetworkCommand::SyncPeer {
            peer_id: peer_id.to_string(),
        });
    }

    pub fn send_file(&self, peer_id: &str, transfer_id: &str, file_path: &str) -> Result<()> {
        if !self.peer_connected(peer_id) {
            return Err(DropleError::NotConnected);
        }
        self.cmd_tx
            .send_blocking(NetworkCommand::SendFile {
                peer_id: peer_id.to_string(),
                transfer_id: transfer_id.to_string(),
                file_path: file_path.to_string(),
            })
            .map_err(|_| DropleError::NotConnected)
    }

    fn peer_connected(&self, peer_id: &str) -> bool {
        self.shared
            .lock()
            .map(|state| {
                state
                    .peers
                    .get(peer_id)
                    .map(|entry| entry.connected)
                    .unwrap_or(false)
            })
            .unwrap_or(false)
    }

    pub fn approve_peer(&self, peer_id: &str) {
        let _ = self
            .cmd_tx
            .send_blocking(NetworkCommand::ApprovePeer(peer_id.to_string()));
    }

    pub fn request_pairing(&self, peer_id: &str, addrs: &[String]) {
        let _ = self.cmd_tx.send_blocking(NetworkCommand::RequestPairing {
            peer_id: peer_id.to_string(),
            addrs: addrs.to_vec(),
        });
    }

    pub fn disconnect_peer(&self, peer_id: &str) {
        let _ = self
            .cmd_tx
            .send_blocking(NetworkCommand::DisconnectPeer(peer_id.to_string()));
    }

    pub fn reject_peer(&self, peer_id: &str) {
        let _ = self
            .cmd_tx
            .send_blocking(NetworkCommand::RejectPeer(peer_id.to_string()));
    }

    pub fn approve_file_offer(&self, transfer_id: &str) -> Result<()> {
        let (reply, rx) = std::sync::mpsc::channel();
        self.cmd_tx
            .send_blocking(NetworkCommand::ApproveFile {
                transfer_id: transfer_id.to_string(),
                reply,
            })
            .map_err(|_| DropleError::NotConnected)?;
        match rx.recv_timeout(Duration::from_secs(5)) {
            Ok(result) => result,
            Err(_) => Err(DropleError::NotConnected),
        }
    }

    pub fn reject_file_offer(&self, transfer_id: &str) -> Result<()> {
        let (reply, rx) = std::sync::mpsc::channel();
        self.cmd_tx
            .send_blocking(NetworkCommand::RejectFile {
                transfer_id: transfer_id.to_string(),
                reply,
            })
            .map_err(|_| DropleError::NotConnected)?;
        match rx.recv_timeout(Duration::from_secs(5)) {
            Ok(result) => result,
            Err(_) => Err(DropleError::NotConnected),
        }
    }

    pub fn cancel_transfer(&self, transfer_id: &str) {
        let _ = self
            .cmd_tx
            .send_blocking(NetworkCommand::CancelTransfer(transfer_id.to_string()));
    }

    pub fn set_adb_target(&self, enabled: bool, port: u16) -> Result<()> {
        let effective_port = if port == 0 { 5555 } else { port };
        if let Ok(mut state) = self.shared.lock() {
            state.adb_target_enabled = enabled;
            state.adb_target_port = effective_port;
        }
        self.cmd_tx
            .send_blocking(NetworkCommand::SetAdbTarget {
                enabled,
                port: effective_port,
            })
            .map_err(|_| DropleError::NotConnected)
    }

    pub fn start_adb_tunnel(&self, peer_id: &str, target_port: u16) -> Result<u16> {
        let (reply, rx) = std::sync::mpsc::channel();
        self.cmd_tx
            .send_blocking(NetworkCommand::StartAdbTunnel {
                peer_id: peer_id.to_string(),
                target_port,
                reply,
            })
            .map_err(|_| DropleError::NotConnected)?;
        match rx.recv_timeout(Duration::from_secs(12)) {
            Ok(result) => result,
            Err(_) => Err(DropleError::Network(
                "perangkat target tidak merespons pemeriksaan ADB. Pastikan Drople di HP aktif dan berada di jaringan yang sama.".into(),
            )),
        }
    }

    pub fn stop_adb_tunnel(&self) {
        let _ = self.cmd_tx.send_blocking(NetworkCommand::StopAdbTunnel);
    }

    pub fn adb_tunnel_status(&self) -> AdbTunnelStatus {
        let s = self.snapshot();
        AdbTunnelStatus {
            target_enabled: s.adb_target_enabled,
            target_port: if s.adb_target_port == 0 {
                5555
            } else {
                s.adb_target_port
            },
            tunnel_active: s.adb_tunnel_active,
            incoming_active: s.adb_tunnel_incoming_active,
            local_port: s.adb_tunnel_local_port,
            peer_id: s.adb_tunnel_peer_id,
            remote_port: if s.adb_tunnel_remote_port == 0 {
                5555
            } else {
                s.adb_tunnel_remote_port
            },
        }
    }

    pub fn stop(self) {
        let _ = self.cmd_tx.send_blocking(NetworkCommand::Shutdown);
        // Tunggu thread P2P selesai mengirim pemberitahuan putus ke peer
        // sebelum proses ditutup, agar perangkat lain langsung offline.
        let _ = self.done_rx.recv_timeout(Duration::from_secs(3));
    }

    pub fn stop_quiet(self) {
        let _ = self.cmd_tx.send_blocking(NetworkCommand::ShutdownQuiet);
        let _ = self.done_rx.recv_timeout(Duration::from_secs(3));
    }
}

pub fn spawn(keypair: Keypair, db_path: Option<String>, device_name: String) -> Result<NodeHandle> {
    let local_peer_id = keypair.public().to_peer_id().to_string();
    let local_fingerprint = identity::fingerprint_for(&keypair);
    let local_code = pairing::short_code(&local_peer_id);
    let (cmd_tx, cmd_rx) = async_channel::unbounded();
    let shared = Arc::new(Mutex::new(SharedState {
        local_peer_id: local_peer_id.clone(),
        local_fingerprint,
        local_code,
        adb_target_port: 5555,
        adb_tunnel_remote_port: 5555,
        ..Default::default()
    }));

    let (ready_tx, ready_rx) = std::sync::mpsc::channel::<Result<()>>();
    let (done_tx, done_rx) = std::sync::mpsc::channel::<()>();
    let shared_thread = Arc::clone(&shared);
    let cmd_tx_for_run = cmd_tx.clone();

    std::thread::Builder::new()
        .name("drople-p2p".into())
        .spawn(move || {
            let runtime = tokio::runtime::Builder::new_multi_thread()
                .enable_all()
                .build();
            match runtime {
                Ok(rt) => {
                    rt.block_on(run(
                        keypair,
                        device_name,
                        cmd_rx,
                        cmd_tx_for_run,
                        shared_thread,
                        db_path,
                        ready_tx,
                    ));
                }
                Err(e) => {
                    let _ = ready_tx.send(Err(DropleError::Network(e.to_string())));
                }
            }
            let _ = done_tx.send(());
        })
        .map_err(|e| DropleError::Network(format!("gagal spawn thread P2P: {e}")))?;

    match ready_rx.recv() {
        Ok(Ok(())) => Ok(NodeHandle {
            local_peer_id,
            cmd_tx,
            shared,
            done_rx,
        }),
        Ok(Err(e)) => Err(e),
        Err(_) => Err(DropleError::Network(
            "thread P2P berhenti saat start".into(),
        )),
    }
}

async fn run(
    keypair: Keypair,
    device_name: String,
    cmd_rx: async_channel::Receiver<NetworkCommand>,
    cmd_tx: async_channel::Sender<NetworkCommand>,
    shared: Arc<Mutex<SharedState>>,
    db_path: Option<String>,
    ready_tx: std::sync::mpsc::Sender<Result<()>>,
) {
    let mut swarm = match build_swarm(keypair, device_name.clone()) {
        Ok(swarm) => swarm,
        Err(e) => {
            let _ = ready_tx.send(Err(e));
            return;
        }
    };

    if let Err(e) = swarm.listen_on("/ip4/0.0.0.0/tcp/0".parse::<Multiaddr>().unwrap()) {
        let _ = ready_tx.send(Err(DropleError::Network(format!("listen tcp: {e}"))));
        return;
    }
    let _ = swarm.listen_on("/ip4/0.0.0.0/udp/0/quic-v1".parse::<Multiaddr>().unwrap());

    let mut relay_addr: Option<Multiaddr> = std::env::var("DROPLE_RELAY_ADDR")
        .ok()
        .and_then(|v| v.trim().parse::<Multiaddr>().ok());
    if let Some(addr) = relay_addr.clone() {
        let _ = swarm.dial(addr);
    }

    let db_conn: Option<Connection> = db_path
        .as_deref()
        .filter(|p| *p != ":memory:")
        .and_then(|p| Connection::open(p).ok());

    if let Some(conn) = &db_conn {
        if let Ok(peers) = db::list_known_peers(conn) {
            let removed = if let Ok(mut state) = shared.lock() {
                for peer in peers {
                    let fallback = format!("Perangkat {}", pairing::short_code(&peer.id));
                    let entry = state
                        .peers
                        .entry(peer.id.clone())
                        .or_insert_with(|| PeerEntry {
                            id: peer.id.clone(),
                            name: fallback,
                            last_seen: peer.last_seen.unwrap_or(0),
                            connected: false,
                            latency_ms: None,
                            addresses: Vec::new(),
                            fingerprint: peer.fingerprint.clone(),
                            code: pairing::short_code(&peer.id),
                            platform: String::new(),
                            // Baris dari sesi lama hanya menyimpan nama. Status
                            // verified baru diberikan setelah peer terlihat
                            // hidup lagi, agar identitas lama/berubah tidak
                            // tampil sebagai perangkat aktif.
                            verified: false,
                            paired: false,
                            connecting: false,
                            ..Default::default()
                        });
                    if entry.name.trim().is_empty() {
                        entry.name = format!("Perangkat {}", pairing::short_code(&peer.id));
                    }
                    if entry.fingerprint.is_empty() {
                        entry.fingerprint = peer.fingerprint;
                    }
                }
                dedupe_peers(&mut state.peers)
            } else {
                Vec::new()
            };
            for id in removed {
                let _ = db::delete_peer(conn, &id);
            }
        }
    }

    let beacon_tx = cmd_tx.clone();
    let _beacon = if cfg!(target_os = "windows") {
        // Di Windows, daemon mDNS tambahan sering bentrok dengan libp2p mDNS.
        // Nama perangkat tetap dibawa oleh discovery UDP di bawah.
        None
    } else {
        let local_peer_id = shared
            .lock()
            .map(|state| state.local_peer_id.clone())
            .unwrap_or_default();
        crate::net::beacon::start(&local_peer_id, &device_name, move |peer_id, name| {
            let _ = beacon_tx.send_blocking(NetworkCommand::DiscoveredName { peer_id, name });
        })
    };

    // Discovery cadangan lintas platform (terutama Windows): UDP broadcast
    // membawa peer_id, nama, platform, dan listen address.
    let _discovery = {
        let local_peer_id = shared
            .lock()
            .map(|state| state.local_peer_id.clone())
            .unwrap_or_default();
        let listen_shared = Arc::clone(&shared);
        let discovery_tx = cmd_tx.clone();
        crate::net::discovery::start(
            local_peer_id,
            device_name.clone(),
            move || {
                listen_shared
                    .lock()
                    .map(|state| {
                        state
                            .listen_addrs
                            .iter()
                            .filter(|addr| !addr.contains("/ip4/0.0.0.0/"))
                            .cloned()
                            .collect()
                    })
                    .unwrap_or_default()
            },
            move |announcement| {
                let _ = discovery_tx.send_blocking(NetworkCommand::DiscoveredPeer {
                    peer_id: announcement.peer_id,
                    name: announcement.name,
                    platform: announcement.platform,
                    addrs: announcement.addrs,
                });
            },
        )
    };

    let mut wire = WireState::default();
    let mut watchdog = tokio::time::interval(Duration::from_secs(1));
    watchdog.set_missed_tick_behavior(tokio::time::MissedTickBehavior::Skip);
    let _ = ready_tx.send(Ok(()));

    loop {
        tokio::select! {
            _ = watchdog.tick() => {
                let incoming_tunnel_active = !wire.tunnels.is_empty();
                if let Ok(mut state) = shared.lock() {
                    if state.adb_tunnel_incoming_active != incoming_tunnel_active {
                        state.adb_tunnel_incoming_active = incoming_tunnel_active;
                    }
                }
                file_watchdog(&mut swarm, &mut wire, &db_conn, &shared);
                pairing_watchdog(&mut swarm, &mut wire, &shared);
                reconnect_watchdog(&mut swarm, &mut wire, &shared, relay_addr.as_ref());
                adb_probe_watchdog(&mut wire);
                disconnect_watchdog(&mut swarm, &mut wire);
            }
            event = swarm.select_next_some() => {
                handle_swarm_event(
                    event,
                    &shared,
                    &db_conn,
                    &mut relay_addr,
                    &mut swarm,
                    &mut wire,
                    &cmd_tx,
                );
            }
            command = cmd_rx.recv() => {
                match command {
                    Ok(NetworkCommand::DialPeer { peer_id, addrs }) => {
                        if let Ok(peer) = peer_id.parse::<PeerId>() {
                            wire.manually_disconnected.remove(&peer);
                            dial_peer_tracked(
                                &mut swarm,
                                &mut wire,
                                peer,
                                &addrs,
                                relay_addr.as_ref(),
                                true,
                            );
                        }
                    }
                    Ok(NetworkCommand::DialAddr(addr)) => {
                        if let Ok(addr) = addr.parse::<Multiaddr>() {
                            if let Some(Protocol::P2p(peer_id)) = addr.iter().last() {
                                wire.manually_disconnected.remove(&peer_id);
                                wire.dialing.insert(peer_id, Instant::now());
                                if let Ok(mut state) = shared.lock() {
                                    state.rejected_peers.remove(&peer_id.to_string());
                                }
                                wire.pairing_outbound.insert(peer_id);
                            }
                            let _ = swarm.dial(addr);
                        }
                    }
                    Ok(NetworkCommand::AddRelay(addr)) => {
                        if let Ok(addr) = addr.parse::<Multiaddr>() {
                            let _ = swarm.dial(addr.clone());
                            relay_addr = Some(addr);
                        }
                    }
                    Ok(NetworkCommand::SyncPeer { peer_id }) => {
                        start_sync(&mut swarm, &peer_id);
                    }
                    Ok(NetworkCommand::SendFile { peer_id, transfer_id, file_path }) => {
                        start_outbound_file(
                            &mut swarm,
                            &mut wire,
                            &db_conn,
                            &shared,
                            &peer_id,
                            &transfer_id,
                            &file_path,
                        );
                    }
                    Ok(NetworkCommand::RequestPairing { peer_id, addrs }) => {
                        if let Ok(peer) = peer_id.parse::<PeerId>() {
                            let blocked = shared
                                .lock()
                                .map(|state| {
                                    state
                                        .peers
                                        .iter()
                                        .any(|(id, entry)| entry.paired && *id != peer_id)
                                })
                                .unwrap_or(false);
                            if blocked {
                                if let Ok(mut state) = shared.lock() {
                                    state.pairing_notifications.push((peer_id.clone(), false));
                                }
                            } else {
                                wire.manually_disconnected.remove(&peer);
                                // Pairing bisa dimulai dari kode/QR tanpa
                                // discovery lebih dulu; pastikan entry peer ada
                                // agar status connecting terlihat di UI.
                                let addr_list: Vec<Multiaddr> = addrs
                                    .iter()
                                    .filter_map(|a| a.parse::<Multiaddr>().ok())
                                    .collect();
                                upsert_peer(
                                    &shared, &db_conn, &peer, None, &addr_list, None, None, None,
                                    None,
                                );
                                if let Ok(mut state) = shared.lock() {
                                    state.rejected_peers.remove(&peer_id);
                                    if let Some(entry) = state.peers.get_mut(&peer_id) {
                                        entry.connecting = true;
                                        entry.paired = false;
                                    }
                                }
                                wire.pairing_started.insert(peer, Instant::now());
                                if swarm.is_connected(&peer) {
                                    send_pairing_request(&mut swarm, &mut wire, peer);
                                } else {
                                    wire.pairing_outbound.insert(peer);
                                    dial_peer_tracked(
                                        &mut swarm,
                                        &mut wire,
                                        peer,
                                        &addrs,
                                        relay_addr.as_ref(),
                                        false,
                                    );
                                }
                            }
                        }
                    }
                    Ok(NetworkCommand::DisconnectPeer(peer_id)) => {
                        if let Ok(peer) = peer_id.parse::<PeerId>() {
                            wire.manually_disconnected.insert(peer);
                            wire.pairing_outbound.remove(&peer);
                            wire.pairing_started.remove(&peer);
                            wire.dialing.remove(&peer);
                            wire.reconnects.remove(&peer);
                            set_connected(&shared, &db_conn, &peer, false);
                            if let Ok(mut state) = shared.lock() {
                                state.pending_approvals.remove(&peer_id);
                                if let Some(entry) = state.peers.get_mut(&peer_id) {
                                    entry.connecting = false;
                                    entry.paired = false;
                                }
                            }
                            if let Some(channel) = wire.pairing_inbound.remove(&peer_id) {
                                let _ = swarm.behaviour_mut().wire.send_response(
                                    channel,
                                    WireMessage::PairingResult { accepted: false },
                                );
                            }
                            fail_peer_transfers(&mut wire, &db_conn, &peer);
                            stop_tunnel_for_peer(&mut swarm, &shared, &mut wire, &peer);
                            request_peer_disconnect(&mut swarm, &mut wire, peer);
                        }
                    }
                    Ok(NetworkCommand::ApprovePeer(peer_id)) => {
                        let blocked = shared
                            .lock()
                            .map(|state| {
                                state
                                    .peers
                                    .iter()
                                    .any(|(id, entry)| entry.paired && *id != peer_id)
                            })
                            .unwrap_or(false);
                        if blocked {
                            if let Ok(mut state) = shared.lock() {
                                state.pending_approvals.remove(&peer_id);
                                state.rejected_peers.insert(peer_id.clone());
                                if let Some(entry) = state.peers.get_mut(&peer_id) {
                                    entry.connecting = false;
                                    entry.paired = false;
                                }
                            }
                            if let Some(channel) = wire.pairing_inbound.remove(&peer_id) {
                                let _ = swarm.behaviour_mut().wire.send_response(
                                    channel,
                                    WireMessage::PairingResult { accepted: false },
                                );
                            }
                        } else if let Some(channel) = wire.pairing_inbound.remove(&peer_id) {
                            if let Ok(mut state) = shared.lock() {
                                state.pending_approvals.remove(&peer_id);
                                state.rejected_peers.remove(&peer_id);
                                if let Some(entry) = state.peers.get_mut(&peer_id) {
                                    entry.connecting = false;
                                    entry.paired = true;
                                }
                            }
                            let _ = swarm.behaviour_mut().wire.send_response(
                                channel,
                                WireMessage::PairingResult { accepted: true },
                            );
                            if let Ok(peer) = peer_id.parse::<PeerId>() {
                                let (enabled, port) = shared
                                    .lock()
                                    .map(|s| (s.adb_target_enabled, s.adb_target_port))
                                    .unwrap_or((false, 5555));
                                if enabled {
                                    swarm.behaviour_mut().wire.send_request(
                                        &peer,
                                        WireMessage::AdbTargetInfo { enabled, port },
                                    );
                                }
                            }
                        } else if let Ok(mut state) = shared.lock() {
                            // Kanal permintaan sudah hilang (koneksi putus
                            // sebelum pengguna menekan terima). Jangan biarkan
                            // target mengaku paired.
                            state.pending_approvals.remove(&peer_id);
                            if let Some(entry) = state.peers.get_mut(&peer_id) {
                                entry.connecting = false;
                                entry.paired = false;
                            }
                        }
                    }
                    Ok(NetworkCommand::RejectPeer(peer_id)) => {
                        if let Ok(mut state) = shared.lock() {
                            state.pending_approvals.remove(&peer_id);
                            state.rejected_peers.insert(peer_id.clone());
                            if let Some(entry) = state.peers.get_mut(&peer_id) {
                                entry.connecting = false;
                                entry.paired = false;
                            }
                        }
                        if let Some(channel) = wire.pairing_inbound.remove(&peer_id) {
                            let _ = swarm.behaviour_mut().wire.send_response(
                                channel,
                                WireMessage::PairingResult { accepted: false },
                            );
                        }
                    }
                    Ok(NetworkCommand::CancelTransfer(transfer_id)) => {
                        cancel_transfer(
                            &mut swarm,
                            &mut wire,
                            &db_conn,
                            &shared,
                            &transfer_id,
                        );
                    }
                    Ok(NetworkCommand::ApproveFile { transfer_id, reply }) => {
                        let result = approve_file_offer(
                            &mut swarm,
                            &mut wire,
                            &db_conn,
                            &shared,
                            &transfer_id,
                        );
                        let _ = reply.send(result);
                    }
                    Ok(NetworkCommand::RejectFile { transfer_id, reply }) => {
                        let result =
                            reject_file_offer(&mut swarm, &mut wire, &shared, &transfer_id);
                        let _ = reply.send(result);
                    }
                    Ok(NetworkCommand::DiscoveredName { peer_id, name }) => {
                        if let Ok(peer) = peer_id.parse::<PeerId>() {
                            if peer != *swarm.local_peer_id()
                                && !wire.manually_disconnected.contains(&peer)
                            {
                                upsert_peer(
                                    &shared,
                                    &db_conn,
                                    &peer,
                                    Some(&name),
                                    &[],
                                    None,
                                    None,
                                    None,
                                    Some(true),
                                );
                            }
                        }
                    }
                    Ok(NetworkCommand::DiscoveredPeer {
                        peer_id,
                        name,
                        platform,
                        addrs,
                    }) => {
                        if let Ok(peer) = peer_id.parse::<PeerId>() {
                            if peer != *swarm.local_peer_id()
                                && !wire.manually_disconnected.contains(&peer)
                            {
                                let addr_list: Vec<Multiaddr> = addrs
                                    .iter()
                                    .filter_map(|addr| addr.parse::<Multiaddr>().ok())
                                    .collect();
                                let rejected = shared
                                    .lock()
                                    .map(|state| state.rejected_peers.contains(&peer_id))
                                    .unwrap_or(false);
                                upsert_peer(
                                    &shared,
                                    &db_conn,
                                    &peer,
                                    Some(&name),
                                    &addr_list,
                                    None,
                                    None,
                                    Some(&platform),
                                    Some(true),
                                );
                                if !rejected
                                    && !swarm.is_connected(&peer)
                                    && !wire.dialing.contains_key(&peer)
                                {
                                    let full_addrs: Vec<String> = addr_list
                                        .iter()
                                        .map(|addr| {
                                            let mut full = addr.clone();
                                            if !full
                                                .iter()
                                                .any(|p| matches!(p, Protocol::P2p(_)))
                                            {
                                                full.push(Protocol::P2p(peer));
                                            }
                                            full.to_string()
                                        })
                                        .collect();
                                    dial_peer_tracked(
                                        &mut swarm,
                                        &mut wire,
                                        peer,
                                        &full_addrs,
                                        relay_addr.as_ref(),
                                        false,
                                    );
                                }
                            }
                        }
                    }
                    Ok(NetworkCommand::SetAdbTarget { enabled, port }) => {
                        let effective_port = if port == 0 { 5555 } else { port };
                        let mut paired_peers = Vec::new();
                        if let Ok(mut state) = shared.lock() {
                            state.adb_target_enabled = enabled;
                            state.adb_target_port = effective_port;
                            for (pid, entry) in &state.peers {
                                if entry.paired && entry.connected {
                                    if let Ok(peer) = pid.parse::<PeerId>() {
                                        paired_peers.push(peer);
                                    }
                                }
                            }
                        }
                        for peer in paired_peers {
                            swarm.behaviour_mut().wire.send_request(
                                &peer,
                                WireMessage::AdbTargetInfo {
                                    enabled,
                                    port: effective_port,
                                },
                            );
                        }
                        if !enabled {
                            wire.tunnels.clear();
                        }
                    }
                    Ok(NetworkCommand::StartAdbTunnel {
                        peer_id,
                        target_port,
                        reply,
                    }) => {
                        let peer = match peer_id.parse::<PeerId>() {
                            Ok(peer) => peer,
                            Err(_) => {
                                let _ = reply.send(Err(DropleError::InvalidInput(
                                    "peer id tidak valid".into(),
                                )));
                                continue;
                            }
                        };
                        if !is_peer_paired(&shared, &peer) {
                            let _ = reply.send(Err(DropleError::Network(
                                "perangkat belum di-pairing dengan Drople".into(),
                            )));
                            continue;
                        }
                        if !peer_is_connected(&shared, &peer) {
                            let _ = reply.send(Err(DropleError::Network(
                                "perangkat target belum terhubung. Pastikan Drople di HP terbuka dan berada di jaringan yang sama.".into(),
                            )));
                            continue;
                        }
                        // 0 = minta target memakai port configured/auto-detect-nya.
                        let request_id = swarm.behaviour_mut().wire.send_request(
                            &peer,
                            WireMessage::AdbProbe {
                                port: target_port,
                            },
                        );
                        wire.adb_probes.insert(
                            request_id,
                            PendingAdbProbe {
                                peer,
                                target_port,
                                reply,
                                started: Instant::now(),
                            },
                        );
                    }
                    Ok(NetworkCommand::AdbProbeOutcome {
                        peer_id,
                        target_port,
                        ready,
                        message,
                        reply,
                    }) => {
                        if !ready {
                            let _ = reply.send(Err(DropleError::Network(message)));
                            continue;
                        }
                        let result = start_adb_tunnel_listener(
                            &peer_id.to_string(),
                            target_port,
                            &shared,
                            &mut wire,
                            &cmd_tx,
                        )
                        .await;
                        let _ = reply.send(result);
                    }
                    Ok(NetworkCommand::AdbProbeReply {
                        channel,
                        ready,
                        port,
                        message,
                    }) => {
                        let _ = swarm.behaviour_mut().wire.send_response(
                            channel,
                            WireMessage::AdbProbeResult {
                                ready,
                                port,
                                message,
                            },
                        );
                    }
                    Ok(NetworkCommand::StopAdbTunnel) => {
                        if let Some(handle) = wire.tunnel_listener.take() {
                            handle.abort();
                        }
                        for (tunnel_id, _session) in wire.tunnels.drain() {
                            swarm.behaviour_mut().wire.send_request(
                                &_session.peer,
                                WireMessage::TunnelClose { tunnel_id, seq: 0 },
                            );
                        }
                        if let Ok(mut state) = shared.lock() {
                            state.adb_tunnel_active = false;
                            state.adb_tunnel_local_port = 0;
                            state.adb_tunnel_peer_id = None;
                        }
                    }
                    Ok(NetworkCommand::TunnelLocalAccepted {
                        peer_id,
                        tunnel_id,
                        target_port,
                        stream,
                    }) => {
                        let req_id = swarm.behaviour_mut().wire.send_request(
                            &peer_id,
                            WireMessage::TunnelOpen {
                                tunnel_id: tunnel_id.clone(),
                                target_port,
                            },
                        );
                        wire.pending_tunnels.insert(
                            req_id,
                            PendingTunnel {
                                tunnel_id,
                                peer: peer_id,
                                stream,
                            },
                        );
                    }
                    Ok(NetworkCommand::TunnelConnectResult {
                        tunnel_id,
                        peer_id,
                        write_tx,
                        channel,
                        error,
                    }) => {
                        if let Some(write_tx) = write_tx {
                            wire.tunnels.insert(
                                tunnel_id,
                                TunnelSession::new(peer_id, write_tx),
                            );
                            let _ = swarm
                                .behaviour_mut()
                                .wire
                                .send_response(channel, WireMessage::ack("tunnel opened"));
                        } else {
                            let _ = swarm.behaviour_mut().wire.send_response(
                                channel,
                                WireMessage::nack(
                                    error.unwrap_or_else(|| "gagal membuka tunnel ADB".into()),
                                ),
                            );
                        }
                    }
                    Ok(NetworkCommand::TunnelSendData {
                        peer_id,
                        tunnel_id,
                        seq,
                        data,
                    }) => {
                        if wire.tunnels.contains_key(&tunnel_id) {
                            swarm.behaviour_mut().wire.send_request(
                                &peer_id,
                                WireMessage::TunnelData {
                                    tunnel_id,
                                    seq,
                                    data,
                                },
                            );
                        }
                    }
                    Ok(NetworkCommand::TunnelSendClose {
                        peer_id,
                        tunnel_id,
                        seq,
                    }) => {
                        if wire.tunnels.remove(&tunnel_id).is_some() {
                            swarm.behaviour_mut().wire.send_request(
                                &peer_id,
                                WireMessage::TunnelClose { tunnel_id, seq },
                            );
                        }
                    }
                    Ok(NetworkCommand::Shutdown) => {
                        graceful_shutdown(
                            &mut swarm,
                            &mut wire,
                            &shared,
                            &db_conn,
                            &mut relay_addr,
                            &cmd_tx,
                        )
                        .await;
                        break;
                    }
                    Ok(NetworkCommand::ShutdownQuiet) | Err(_) => break,
                }
            }
        }
    }
}

fn build_swarm(keypair: Keypair, device_name: String) -> Result<Swarm<DropleBehaviour>> {
    let local_peer_id = keypair.public().to_peer_id();
    let codec = request_response::json::codec::Codec::<WireMessage, WireMessage>::default()
        .set_request_size_maximum(4 * 1024 * 1024)
        .set_response_size_maximum(32 * 1024 * 1024);
    let rr_config =
        request_response::Config::default().with_request_timeout(Duration::from_secs(120));

    let swarm = SwarmBuilder::with_existing_identity(keypair)
        .with_tokio()
        .with_tcp(
            tcp::Config::default(),
            noise::Config::new,
            yamux::Config::default,
        )
        .map_err(net_err)?
        .with_quic()
        .with_relay_client(noise::Config::new, yamux::Config::default)
        .map_err(net_err)?
        .with_behaviour(|key, relay_client| {
            Ok::<_, Box<dyn std::error::Error + Send + Sync>>(DropleBehaviour {
                relay: relay_client,
                dcutr: dcutr::Behaviour::new(local_peer_id),
                mdns: mdns::tokio::Behaviour::new(
                    mdns::Config::default(),
                    key.public().to_peer_id(),
                )?,
                identify: identify::Behaviour::new(
                    identify::Config::new("/drople/1.0.0".into(), key.public()).with_agent_version(
                        format!("Drople|{}|{device_name}", std::env::consts::OS),
                    ),
                ),
                ping: ping::Behaviour::new(
                    ping::Config::new()
                        .with_interval(PEER_PING_INTERVAL)
                        .with_timeout(PEER_PING_TIMEOUT),
                ),
                wire: request_response::Behaviour::with_codec(
                    codec,
                    [(StreamProtocol::new(WIRE_PROTOCOL), ProtocolSupport::Full)],
                    rr_config,
                ),
            })
        })
        .map_err(net_err)?
        .with_swarm_config(|cfg| cfg.with_idle_connection_timeout(IDLE_CONNECTION_TIMEOUT))
        .build();
    Ok(swarm)
}

fn net_err(e: impl std::fmt::Display) -> DropleError {
    DropleError::Network(e.to_string())
}

fn now_millis() -> i64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_millis() as i64)
        .unwrap_or(0)
}

fn ns_to_ms(ns: u64) -> u64 {
    ns / 1_000_000
}

fn upsert_peer(
    shared: &Arc<Mutex<SharedState>>,
    db_conn: &Option<Connection>,
    peer_id: &PeerId,
    name: Option<&str>,
    addrs: &[Multiaddr],
    connected: Option<bool>,
    fingerprint: Option<&str>,
    platform: Option<&str>,
    verified: Option<bool>,
) {
    let id = peer_id.to_string();
    let name = name.map(str::trim).filter(|n| !n.is_empty());
    let addr_strings: Vec<String> = addrs.iter().map(|a| a.to_string()).collect();
    let mut persist: Option<(String, String)> = None;
    let mut removed = Vec::new();

    if let Ok(mut state) = shared.lock() {
        let entry = state.peers.entry(id.clone()).or_insert_with(|| PeerEntry {
            id: id.clone(),
            // Nama sementara agar perangkat yang baru terdeteksi lewat mDNS
            // tetap bisa dikenali sebelum identify menukar nama aslinya.
            name: format!("Perangkat {}", pairing::short_code(&id)),
            last_seen: 0,
            connected: false,
            latency_ms: None,
            addresses: Vec::new(),
            fingerprint: String::new(),
            code: pairing::short_code(&id),
            platform: String::new(),
            verified: false,
            paired: false,
            connecting: false,
            ..Default::default()
        });
        if let Some(n) = name {
            entry.name = n.to_string();
        }
        if !addr_strings.is_empty() {
            for addr in addr_strings {
                if !entry.addresses.contains(&addr) {
                    entry.addresses.push(addr);
                }
            }
            if entry.addresses.len() > 12 {
                let drain = entry.addresses.len() - 12;
                entry.addresses.drain(0..drain);
            }
        }
        if let Some(c) = connected {
            entry.connected = c;
        }
        if let Some(f) = fingerprint {
            entry.fingerprint = f.to_string();
        }
        if let Some(p) = platform {
            entry.platform = p.to_string();
        }
        if let Some(v) = verified {
            entry.verified = v;
        }
        entry.last_seen = now_millis();
        removed = dedupe_peers(&mut state.peers);
        if let Some(entry) = state.peers.get(&id) {
            if entry.verified {
                persist = Some((entry.name.clone(), entry.fingerprint.clone()));
            }
        }
    }

    let Some(conn) = db_conn else {
        return;
    };
    for removed_id in removed {
        let _ = db::delete_peer(conn, &removed_id);
    }
    if let Some((persist_name, persist_fp)) = persist {
        let _ = db::upsert_peer(conn, &id, &persist_name, &id, &persist_fp);
    }
}

fn normalize_peer_name(name: &str) -> String {
    name.split_whitespace()
        .collect::<Vec<_>>()
        .join(" ")
        .to_lowercase()
}

fn names_related(a: &str, b: &str) -> bool {
    if a.is_empty() || b.is_empty() {
        return false;
    }
    a == b || a.contains(b) || b.contains(a)
}

fn platforms_compatible(a: &str, b: &str) -> bool {
    a.trim().is_empty() || b.trim().is_empty() || a.eq_ignore_ascii_case(b)
}

fn peer_liveness_score(entry: &PeerEntry) -> i64 {
    let mut score = entry.last_seen / 1000;
    if entry.connected {
        score += 100_000_000;
    }
    if entry.paired {
        score += 10_000_000;
    }
    if entry.connecting {
        score += 1_000_000;
    }
    if entry.verified {
        score += 100_000;
    }
    if !entry.addresses.is_empty() {
        score += 10_000;
    }
    score
}

fn merge_peer_entry(keeper: &mut PeerEntry, other: PeerEntry) {
    let keeper_name = normalize_peer_name(&keeper.name);
    let other_name = normalize_peer_name(&other.name);
    let keeper_fallback = keeper.name.trim().starts_with("Perangkat ");
    let other_fallback = other.name.trim().starts_with("Perangkat ");
    if !other_name.is_empty()
        && !other_fallback
        && (keeper_name.is_empty()
            || keeper_fallback
            || (names_related(&other_name, &keeper_name)
                && other.name.trim().len() > keeper.name.trim().len()))
    {
        keeper.name = other.name.clone();
    }
    if keeper.platform.trim().is_empty() {
        keeper.platform = other.platform;
    }
    if keeper.fingerprint.trim().is_empty() {
        keeper.fingerprint = other.fingerprint;
    }
    if keeper.code.trim().is_empty() {
        keeper.code = other.code;
    }
    keeper.verified |= other.verified;
    keeper.paired |= other.paired;
    keeper.connecting |= other.connecting;
    keeper.connected |= other.connected;
    keeper.last_seen = keeper.last_seen.max(other.last_seen);
    if keeper.latency_ms.is_none() {
        keeper.latency_ms = other.latency_ms;
    }
    for addr in other.addresses {
        if !keeper.addresses.contains(&addr) {
            keeper.addresses.push(addr);
        }
    }
}

/// Menyatukan baris yang mewakili satu perangkat logis. Fingerprint identitas
/// dipakai sebagai kunci utama; baris lama tanpa koneksi yang namanya sama/
/// terkandung dengan identitas baru yang terverifikasi juga dilebur. Peer yang
/// sedang terhubung/paired/connecting tidak pernah dihapus.
pub(crate) fn dedupe_peers(peers: &mut BTreeMap<String, PeerEntry>) -> Vec<String> {
    let mut removed = Vec::new();

    let mut by_fingerprint: HashMap<String, Vec<String>> = HashMap::new();
    for (id, entry) in peers.iter() {
        let fingerprint = entry.fingerprint.trim();
        if !fingerprint.is_empty() {
            by_fingerprint
                .entry(fingerprint.to_string())
                .or_default()
                .push(id.clone());
        }
    }
    for ids in by_fingerprint.into_values() {
        if ids.len() < 2 {
            continue;
        }
        let keeper_id = ids
            .iter()
            .max_by_key(|id| peer_liveness_score(&peers[*id]))
            .cloned()
            .unwrap_or_default();
        for id in ids {
            if id == keeper_id {
                continue;
            }
            let Some(loser) = peers.get(&id) else {
                continue;
            };
            if loser.connected || loser.paired || loser.connecting {
                continue;
            }
            let Some(loser) = peers.remove(&id) else {
                continue;
            };
            if let Some(keeper) = peers.get_mut(&keeper_id) {
                merge_peer_entry(keeper, loser);
            }
            removed.push(id);
        }
    }

    let keepers: Vec<String> = peers
        .iter()
        .filter(|(_, entry)| {
            entry.verified
                && (entry.connected
                    || entry.paired
                    || entry.connecting
                    || !entry.addresses.is_empty())
        })
        .map(|(id, _)| id.clone())
        .collect();
    for keeper_id in keepers {
        let Some(keeper) = peers.get(&keeper_id).cloned() else {
            continue;
        };
        let keeper_name = normalize_peer_name(&keeper.name);
        let losers: Vec<String> = peers
            .iter()
            .filter(|(id, entry)| {
                *id != &keeper_id
                    && !entry.connected
                    && !entry.paired
                    && !entry.connecting
                    && platforms_compatible(&entry.platform, &keeper.platform)
                    && names_related(&normalize_peer_name(&entry.name), &keeper_name)
                    && (entry.addresses.is_empty() || entry.last_seen < keeper.last_seen)
            })
            .map(|(id, _)| id.clone())
            .collect();
        for loser_id in losers {
            let Some(loser) = peers.remove(&loser_id) else {
                continue;
            };
            if let Some(keeper) = peers.get_mut(&keeper_id) {
                merge_peer_entry(keeper, loser);
            }
            removed.push(loser_id);
        }
    }

    removed
}

fn set_connected(
    shared: &Arc<Mutex<SharedState>>,
    db_conn: &Option<Connection>,
    peer_id: &PeerId,
    connected: bool,
) {
    let mut verified = false;
    if let Ok(mut state) = shared.lock() {
        if let Some(entry) = state.peers.get_mut(&peer_id.to_string()) {
            entry.connected = connected;
            entry.last_seen = now_millis();
            verified = entry.verified;
        }
    }
    if verified {
        if let Some(conn) = db_conn {
            let id = peer_id.to_string();
            let _ = db::upsert_peer(conn, &id, "", &id, "");
        }
    }
}

fn handle_swarm_event(
    event: SwarmEvent<DropleBehaviourEvent>,
    shared: &Arc<Mutex<SharedState>>,
    db_conn: &Option<Connection>,
    relay_addr: &mut Option<Multiaddr>,
    swarm: &mut Swarm<DropleBehaviour>,
    wire: &mut WireState,
    cmd_tx: &async_channel::Sender<NetworkCommand>,
) {
    match event {
        SwarmEvent::NewListenAddr { address, .. } => {
            if let Ok(mut state) = shared.lock() {
                let addr = address.to_string();
                if !state.listen_addrs.contains(&addr) {
                    state.listen_addrs.push(addr);
                }
            }
        }
        SwarmEvent::ConnectionEstablished { peer_id, .. } => {
            wire.dialing.remove(&peer_id);
            wire.reconnects.remove(&peer_id);
            if wire.manually_disconnected.contains(&peer_id) {
                set_connected(shared, db_conn, &peer_id, false);
                if let Ok(mut state) = shared.lock() {
                    if let Some(entry) = state.peers.get_mut(&peer_id.to_string()) {
                        entry.connected = false;
                        entry.connecting = false;
                        entry.paired = false;
                    }
                }
                request_peer_disconnect(swarm, wire, peer_id);
                return;
            }
            set_connected(shared, db_conn, &peer_id, true);
            upsert_peer(
                shared,
                db_conn,
                &peer_id,
                None,
                &[],
                Some(true),
                None,
                None,
                None,
            );
            let mut needs_pairing = wire.pairing_outbound.remove(&peer_id);
            if !needs_pairing && wire.pairing_started.contains_key(&peer_id) {
                needs_pairing = shared
                    .lock()
                    .map(|state| {
                        state
                            .peers
                            .get(&peer_id.to_string())
                            .map(|entry| entry.connecting && !entry.paired)
                            .unwrap_or(false)
                    })
                    .unwrap_or(false);
            }
            if needs_pairing {
                send_pairing_request(swarm, wire, peer_id);
            }
            resume_peer_transfers(swarm, wire, db_conn, &peer_id);
        }
        SwarmEvent::ConnectionClosed {
            peer_id,
            num_established,
            ..
        } => {
            if num_established == 0 {
                set_connected(shared, db_conn, &peer_id, false);
                wire.dialing.remove(&peer_id);
                let id = peer_id.to_string();
                wire.pairing_inbound.remove(&id);
                if let Ok(mut state) = shared.lock() {
                    let was_pending = state.pending_approvals.remove(&id).is_some();
                    // Permintaan masuk yang batal karena koneksi putus tidak
                    // boleh meninggalkan status connecting menggantung.
                    if was_pending {
                        if let Some(entry) = state.peers.get_mut(&id) {
                            if !entry.paired {
                                entry.connecting = false;
                                entry.paired = false;
                            }
                        }
                    }
                }
                let manually_disconnected = wire.manually_disconnected.contains(&peer_id);
                let wants_reconnect = !manually_disconnected
                    && shared
                        .lock()
                        .map(|state| {
                            state
                                .peers
                                .get(&id)
                                .map(|entry| entry.paired || entry.connecting)
                                .unwrap_or(false)
                        })
                        .unwrap_or(false);
                if wants_reconnect {
                    // Jangan langsung mengubah status pairing/paired; beri
                    // tenggang singkat lalu hubungi ulang dengan backoff.
                    wire.reconnects.entry(peer_id).or_insert(ReconnectState {
                        attempts: 0,
                        next_at: Instant::now() + RECONNECT_GRACE,
                    });
                } else {
                    wire.pairing_started.remove(&peer_id);
                    wire.reconnects.remove(&peer_id);
                    if let Ok(mut state) = shared.lock() {
                        if let Some(entry) = state.peers.get_mut(&id) {
                            entry.connecting = false;
                            entry.paired = false;
                        }
                    }
                }
            }
        }
        SwarmEvent::OutgoingConnectionError { peer_id, error, .. } => {
            if let Some(peer_id) = peer_id {
                wire.dialing.remove(&peer_id);
                if !swarm.is_connected(&peer_id) {
                    set_connected(shared, db_conn, &peer_id, false);
                    let manually_disconnected = wire.manually_disconnected.contains(&peer_id);
                    let wanted = !manually_disconnected
                        && shared
                            .lock()
                            .map(|state| {
                                state
                                    .peers
                                    .get(&peer_id.to_string())
                                    .map(|entry| entry.paired || entry.connecting)
                                    .unwrap_or(false)
                            })
                            .unwrap_or(false);
                    if wanted {
                        let attempts = wire
                            .reconnects
                            .get(&peer_id)
                            .map(|state| state.attempts)
                            .unwrap_or(0);
                        let delay = reconnect_delay(attempts);
                        let entry = wire.reconnects.entry(peer_id).or_insert(ReconnectState {
                            attempts,
                            next_at: Instant::now() + delay,
                        });
                        entry.next_at = Instant::now() + delay;
                    }
                }
            }
            let _ = error;
        }
        SwarmEvent::Behaviour(DropleBehaviourEvent::Mdns(event)) => match event {
            mdns::Event::Discovered(list) => {
                for (peer_id, addr) in list {
                    if peer_id == *swarm.local_peer_id() {
                        continue;
                    }
                    if wire.manually_disconnected.contains(&peer_id) {
                        continue;
                    }
                    upsert_peer(
                        shared,
                        db_conn,
                        &peer_id,
                        None,
                        &[addr.clone()],
                        None,
                        None,
                        None,
                        None,
                    );
                    // Hubungkan di level transport agar protokol identify bisa
                    // menukar nama perangkat. Ini tidak memberi akses data:
                    // pairing dan persetujuan transfer tetap diperlukan.
                    let rejected = shared
                        .lock()
                        .map(|state| state.rejected_peers.contains(&peer_id.to_string()))
                        .unwrap_or(false);
                    if !swarm.is_connected(&peer_id)
                        && !wire.manually_disconnected.contains(&peer_id)
                        && !rejected
                        && !wire.dialing.contains_key(&peer_id)
                    {
                        let mut full = addr;
                        if !full.iter().any(|p| matches!(p, Protocol::P2p(_))) {
                            full.push(Protocol::P2p(peer_id));
                        }
                        dial_peer_tracked(swarm, wire, peer_id, &[full.to_string()], None, false);
                    }
                }
            }
            mdns::Event::Expired(list) => {
                for (peer_id, _) in list {
                    // Iklan peer sudah kedaluwarsa; izinkan penemuan ulang
                    // saat aplikasi peer tersebut dibuka kembali.
                    wire.manually_disconnected.remove(&peer_id);
                    if !swarm.is_connected(&peer_id) {
                        set_connected(shared, db_conn, &peer_id, false);
                        let id = peer_id.to_string();
                        if let Ok(mut state) = shared.lock() {
                            if state.peers.get(&id).map(|e| !e.verified).unwrap_or(false) {
                                state.peers.remove(&id);
                            }
                        }
                    }
                }
            }
        },
        SwarmEvent::Behaviour(DropleBehaviourEvent::Identify(event)) => {
            if let identify::Event::Received { peer_id, info, .. } = event {
                if wire.manually_disconnected.contains(&peer_id) {
                    return;
                }
                let raw = info.agent_version;
                if !raw.starts_with("Drople|") {
                    // Peer libp2p lain (bukan Drople): jangan tampilkan/simpan.
                    let id = peer_id.to_string();
                    if let Ok(mut state) = shared.lock() {
                        if state.peers.get(&id).map(|e| !e.verified).unwrap_or(false) {
                            state.peers.remove(&id);
                        }
                    }
                } else {
                    let (platform, name) = match raw.strip_prefix("Drople|") {
                        Some(rest) => match rest.split_once('|') {
                            Some((platform, name)) => {
                                (Some(platform.to_string()), name.to_string())
                            }
                            None => (None, rest.to_string()),
                        },
                        None => (None, raw.clone()),
                    };
                    upsert_peer(
                        shared,
                        db_conn,
                        &peer_id,
                        Some(&name),
                        &info.listen_addrs,
                        None,
                        None,
                        platform.as_deref(),
                        Some(true),
                    );
                }
            }
        }
        SwarmEvent::Behaviour(DropleBehaviourEvent::Ping(event)) => match event.result {
            Ok(rtt) => {
                if let Ok(mut state) = shared.lock() {
                    if let Some(entry) = state.peers.get_mut(&event.peer.to_string()) {
                        entry.latency_ms = Some(ns_to_ms(rtt.as_nanos() as u64));
                    }
                }
            }
            Err(_) => {
                // Ping handler libp2p baru melaporkan kegagalan setelah dua
                // percobaan beruntun gagal (±2 × (interval + timeout)), jadi
                // menutup koneksi ini langsung sudah cukup cepat tanpa
                // memutus koneksi lain milik peer yang sama.
                let _ = swarm.close_connection(event.connection);
            }
        },
        SwarmEvent::Behaviour(DropleBehaviourEvent::Relay(event)) => {
            if let relay::client::Event::ReservationReqAccepted { relay_peer_id, .. } = event {
                let circuit: Multiaddr = format!("/p2p/{relay_peer_id}/p2p-circuit")
                    .parse()
                    .expect("valid circuit multiaddr");
                let _ = swarm.listen_on(circuit);
            }
        }
        SwarmEvent::Behaviour(DropleBehaviourEvent::Wire(event)) => {
            handle_wire_event(event, shared, db_conn, swarm, wire, cmd_tx);
        }
        SwarmEvent::Behaviour(DropleBehaviourEvent::Dcutr(_)) => {}
        _ => {}
    }
    let _ = relay_addr;
}

fn start_sync(swarm: &mut Swarm<DropleBehaviour>, peer_id: &str) {
    let Ok(peer) = peer_id.parse::<PeerId>() else {
        return;
    };
    let deltas = sync::local_deltas().unwrap_or_default();
    let _ = swarm
        .behaviour_mut()
        .wire
        .send_request(&peer, WireMessage::Sync { deltas });
}

fn start_outbound_file(
    swarm: &mut Swarm<DropleBehaviour>,
    wire: &mut WireState,
    db_conn: &Option<Connection>,
    shared: &Arc<Mutex<SharedState>>,
    peer_id: &str,
    transfer_id: &str,
    file_path: &str,
) {
    let Ok(peer) = peer_id.parse::<PeerId>() else {
        mark_transfer_failed(db_conn, transfer_id);
        return;
    };
    // Jangan biarkan transfer menggantung menunggu peer yang transportnya sudah
    // putus. Transfer baru harus gagal cepat; resume transfer lama ditangani
    // file_watchdog/resume_peer_transfers saat koneksi kembali.
    if !peer_is_connected(shared, &peer) {
        mark_transfer_failed(db_conn, transfer_id);
        return;
    }
    let path = Path::new(file_path);
    let chunks = match chunking::read_file_chunks(path, transfer_id) {
        Ok(chunks) => chunks,
        Err(e) => {
            let _ = e;
            mark_transfer_failed(db_conn, transfer_id);
            return;
        }
    };
    let file_name = path
        .file_name()
        .and_then(|n| n.to_str())
        .unwrap_or("file")
        .to_string();

    let total = chunks.iter().map(|c| c.size() as i64).sum::<i64>();
    let file_hash = match chunking::file_hash(path) {
        Ok(hash) if !hash.is_empty() => hash,
        _ => {
            mark_transfer_failed(db_conn, transfer_id);
            return;
        }
    };
    let transfer = OutboundTransfer {
        peer,
        file_name,
        file_size: total,
        file_hash,
        chunks,
        next_index: 0,
        offer_acked: false,
        started: Instant::now(),
        last_activity: Instant::now(),
        attempts: 0,
    };
    wire.outbound.insert(transfer_id.to_string(), transfer);
    update_transfer_status(db_conn, transfer_id, "active");
    send_file_offer(swarm, wire, transfer_id);
}

fn send_file_offer(swarm: &mut Swarm<DropleBehaviour>, wire: &mut WireState, transfer_id: &str) {
    let Some(transfer) = wire.outbound.get_mut(transfer_id) else {
        return;
    };
    transfer.last_activity = Instant::now();
    let peer = transfer.peer;
    let request = WireMessage::FileOffer {
        transfer_id: transfer_id.to_string(),
        file_name: transfer.file_name.clone(),
        file_size: transfer.file_size,
        file_hash: transfer.file_hash.clone(),
    };
    let request_id = swarm.behaviour_mut().wire.send_request(&peer, request);
    wire.pending.insert(
        request_id,
        PendingAction {
            transfer_id: transfer_id.to_string(),
            kind: PendingKind::Offer,
        },
    );
}

fn resume_transfer(
    swarm: &mut Swarm<DropleBehaviour>,
    wire: &mut WireState,
    db_conn: &Option<Connection>,
    transfer_id: &str,
) {
    if transfer_is_terminal(db_conn, transfer_id) {
        wire.outbound.remove(transfer_id);
        wire.pending
            .retain(|_, action| action.transfer_id != transfer_id);
        return;
    }
    let Some(transfer) = wire.outbound.get(transfer_id) else {
        return;
    };
    if wire.pending.values().any(|a| a.transfer_id == transfer_id) {
        return;
    }
    if transfer.offer_acked {
        update_transfer_status(db_conn, transfer_id, "active");
        send_next_chunk(swarm, wire, db_conn, transfer_id);
    } else {
        update_transfer_status(db_conn, transfer_id, "active");
        send_file_offer(swarm, wire, transfer_id);
    }
}

fn resume_peer_transfers(
    swarm: &mut Swarm<DropleBehaviour>,
    wire: &mut WireState,
    db_conn: &Option<Connection>,
    peer: &PeerId,
) {
    let pending: Vec<String> = wire
        .pending
        .values()
        .map(|a| a.transfer_id.clone())
        .collect();
    let ids: Vec<String> = wire
        .outbound
        .iter()
        .filter(|(id, t)| t.peer == *peer && !pending.contains(id))
        .map(|(id, _)| id.clone())
        .collect();
    for id in ids {
        resume_transfer(swarm, wire, db_conn, &id);
    }
}

fn send_next_chunk(
    swarm: &mut Swarm<DropleBehaviour>,
    wire: &mut WireState,
    db_conn: &Option<Connection>,
    transfer_id: &str,
) {
    if transfer_is_terminal(db_conn, transfer_id) {
        wire.outbound.remove(transfer_id);
        wire.pending
            .retain(|_, action| action.transfer_id != transfer_id);
        return;
    }
    let Some(transfer) = wire.outbound.get_mut(transfer_id) else {
        return;
    };

    if transfer.next_index >= transfer.chunks.len() {
        transfer.last_activity = Instant::now();
        let request_id = swarm.behaviour_mut().wire.send_request(
            &transfer.peer,
            WireMessage::FileDone {
                transfer_id: transfer_id.to_string(),
            },
        );
        wire.pending.insert(
            request_id,
            PendingAction {
                transfer_id: transfer_id.to_string(),
                kind: PendingKind::Done,
            },
        );
        return;
    }

    let chunk = transfer.chunks[transfer.next_index].clone();
    transfer.next_index += 1;
    transfer.last_activity = Instant::now();
    let peer = transfer.peer;
    let total = transfer.chunks.len() as u32;
    let progress: i64 = transfer.chunks[..transfer.next_index]
        .iter()
        .map(|c| c.size() as i64)
        .sum();

    let request_id = swarm.behaviour_mut().wire.send_request(
        &peer,
        WireMessage::FileChunk {
            transfer_id: transfer_id.to_string(),
            index: chunk.chunk_index,
            total,
            chunk_hash: chunk.hash.clone(),
            data: B64.encode(&chunk.data),
        },
    );
    wire.pending.insert(
        request_id,
        PendingAction {
            transfer_id: transfer_id.to_string(),
            kind: PendingKind::Chunk,
        },
    );
    set_transfer_progress(db_conn, transfer_id, progress);
}

fn send_pairing_request(swarm: &mut Swarm<DropleBehaviour>, wire: &mut WireState, peer: PeerId) {
    let request_id = swarm
        .behaviour_mut()
        .wire
        .send_request(&peer, WireMessage::PairingRequest);
    wire.pairing_requests.insert(request_id, peer);
}

fn peer_is_connected(shared: &Arc<Mutex<SharedState>>, peer: &PeerId) -> bool {
    shared
        .lock()
        .map(|state| {
            state
                .peers
                .get(&peer.to_string())
                .map(|entry| entry.connected)
                .unwrap_or(false)
        })
        .unwrap_or(false)
}

fn register_file_offer(
    peer: &PeerId,
    transfer_id: String,
    file_name: String,
    file_size: i64,
    file_hash: String,
    channel: request_response::ResponseChannel<WireMessage>,
    swarm: &mut Swarm<DropleBehaviour>,
    shared: &Arc<Mutex<SharedState>>,
    db_conn: &Option<Connection>,
    wire: &mut WireState,
) {
    let peer_id = peer.to_string();
    let blocked = shared
        .lock()
        .map(|state| {
            state.pending_approvals.contains_key(&peer_id)
                || state.rejected_peers.contains(&peer_id)
        })
        .unwrap_or(false);
    if blocked {
        let _ = swarm
            .behaviour_mut()
            .wire
            .send_response(channel, WireMessage::nack("koneksi belum diizinkan"));
        return;
    }
    if file_hash.trim().is_empty() {
        let _ = swarm
            .behaviour_mut()
            .wire
            .send_response(channel, WireMessage::nack("hash file wajib diisi"));
        return;
    }
    if let Some(conn) = db_conn {
        if let Ok(status) = db::get_file_transfer_status(conn, &transfer_id) {
            if db::is_terminal_transfer_status(&status) {
                let response = if status == "completed" {
                    WireMessage::ack("transfer sudah selesai")
                } else {
                    WireMessage::nack("transfer sudah berakhir")
                };
                let _ = swarm.behaviour_mut().wire.send_response(channel, response);
                return;
            }
        }
    }
    if let Some(incoming) = wire.incoming.get(&transfer_id) {
        if incoming.peer != *peer {
            let _ = swarm.behaviour_mut().wire.send_response(
                channel,
                WireMessage::nack("transfer id sedang dipakai peer lain"),
            );
            return;
        }
        let _ = swarm
            .behaviour_mut()
            .wire
            .send_response(channel, WireMessage::ack("sudah diterima"));
        return;
    }
    // Pengirim mengulang penawaran (mis. karena timeout sesaat). Tetap
    // tunggu keputusan pengguna, tetapi gunakan channel terbaru.
    if let Some(existing) = wire.pending_offers.get_mut(&transfer_id) {
        if existing.peer != *peer {
            let _ = swarm.behaviour_mut().wire.send_response(
                channel,
                WireMessage::nack("transfer id sedang dipakai peer lain"),
            );
            return;
        }
        existing.channel = channel;
        existing.created = Instant::now();
        if let Ok(mut state) = shared.lock() {
            if let Some(offer) = state.pending_file_offers.get_mut(&transfer_id) {
                offer.created_at = now_millis();
            }
        }
        return;
    }

    let peer_name = shared
        .lock()
        .map(|state| {
            state
                .peers
                .get(&peer_id)
                .map(|entry| entry.name.clone())
                .unwrap_or_default()
        })
        .unwrap_or_default();

    wire.pending_offers.insert(
        transfer_id.clone(),
        PendingOffer {
            peer: *peer,
            file_name: file_name.clone(),
            file_size,
            file_hash: file_hash.clone(),
            channel,
            created: Instant::now(),
        },
    );
    if let Ok(mut state) = shared.lock() {
        state.pending_file_offers.insert(
            transfer_id.clone(),
            PendingFileOffer {
                transfer_id,
                peer_id,
                peer_name,
                file_name,
                file_size,
                file_hash,
                created_at: now_millis(),
            },
        );
    }
}

fn approve_file_offer(
    swarm: &mut Swarm<DropleBehaviour>,
    wire: &mut WireState,
    db_conn: &Option<Connection>,
    shared: &Arc<Mutex<SharedState>>,
    transfer_id: &str,
) -> Result<()> {
    if let Ok(mut state) = shared.lock() {
        state.pending_file_offers.remove(transfer_id);
    }
    let offer = wire
        .pending_offers
        .remove(transfer_id)
        .ok_or(DropleError::NotFound)?;
    let prepared = prepare_incoming(
        db_conn,
        &offer.peer,
        transfer_id,
        &offer.file_name,
        offer.file_size,
        &offer.file_hash,
    );
    let response = match &prepared {
        Ok(_) => WireMessage::ack("offer diterima"),
        Err(e) => WireMessage::nack(e.to_string()),
    };
    swarm
        .behaviour_mut()
        .wire
        .send_response(offer.channel, response)
        .map_err(|_| DropleError::Internal("gagal mengirim persetujuan transfer".into()))?;
    let incoming = prepared?;
    wire.incoming.insert(transfer_id.to_string(), incoming);
    Ok(())
}

fn reject_file_offer(
    swarm: &mut Swarm<DropleBehaviour>,
    wire: &mut WireState,
    shared: &Arc<Mutex<SharedState>>,
    transfer_id: &str,
) -> Result<()> {
    if let Ok(mut state) = shared.lock() {
        state.pending_file_offers.remove(transfer_id);
    }
    let offer = wire
        .pending_offers
        .remove(transfer_id)
        .ok_or(DropleError::NotFound)?;
    swarm
        .behaviour_mut()
        .wire
        .send_response(
            offer.channel,
            WireMessage::nack("transfer ditolak oleh penerima"),
        )
        .map_err(|_| DropleError::Internal("gagal mengirim penolakan transfer".into()))?;
    Ok(())
}

fn fail_outbound_transfer(
    swarm: &mut Swarm<DropleBehaviour>,
    wire: &mut WireState,
    db_conn: &Option<Connection>,
    transfer_id: &str,
    status: &str,
) {
    let Some(transfer) = wire.outbound.remove(transfer_id) else {
        return;
    };
    wire.pending
        .retain(|_, action| action.transfer_id != transfer_id);
    update_transfer_status(db_conn, transfer_id, status);
    // Beri tahu penerima agar file parsial tidak menggantung.
    let _ = swarm.behaviour_mut().wire.send_request(
        &transfer.peer,
        WireMessage::FileCancel {
            transfer_id: transfer_id.to_string(),
        },
    );
}

fn fail_peer_transfers(wire: &mut WireState, db_conn: &Option<Connection>, peer: &PeerId) {
    let outbound_ids: Vec<String> = wire
        .outbound
        .iter()
        .filter(|(_, transfer)| transfer.peer == *peer)
        .map(|(id, _)| id.clone())
        .collect();
    for id in outbound_ids {
        wire.outbound.remove(&id);
        wire.pending.retain(|_, action| action.transfer_id != id);
        update_transfer_status(db_conn, &id, "failed");
    }

    let incoming_ids: Vec<String> = wire
        .incoming
        .iter()
        .filter(|(_, transfer)| transfer.peer == *peer)
        .map(|(id, _)| id.clone())
        .collect();
    for id in incoming_ids {
        if let Some(incoming) = wire.incoming.remove(&id) {
            drop(incoming.file);
            let _ = std::fs::remove_file(&incoming.path);
            update_transfer_status(db_conn, &id, "failed");
        }
    }
}

fn fail_incoming_transfer(
    wire: &mut WireState,
    db_conn: &Option<Connection>,
    transfer_id: &str,
    status: &str,
) {
    if let Some(incoming) = wire.incoming.remove(transfer_id) {
        drop(incoming.file);
        let _ = std::fs::remove_file(&incoming.path);
    }
    update_transfer_status(db_conn, transfer_id, status);
}

/// Membatalkan transfer dari sisi pengguna (lokal).
fn cancel_transfer(
    swarm: &mut Swarm<DropleBehaviour>,
    wire: &mut WireState,
    db_conn: &Option<Connection>,
    shared: &Arc<Mutex<SharedState>>,
    transfer_id: &str,
) {
    if let Ok(mut state) = shared.lock() {
        state.pending_file_offers.remove(transfer_id);
    }
    if let Some(offer) = wire.pending_offers.remove(transfer_id) {
        let _ = swarm
            .behaviour_mut()
            .wire
            .send_response(offer.channel, WireMessage::nack("transfer dibatalkan"));
    }

    let mut peer: Option<PeerId> = None;
    if let Some(transfer) = wire.outbound.remove(transfer_id) {
        peer = Some(transfer.peer);
        wire.pending
            .retain(|_, action| action.transfer_id != transfer_id);
    }
    if let Some(incoming) = wire.incoming.remove(transfer_id) {
        peer = Some(incoming.peer);
        drop(incoming.file);
        let _ = std::fs::remove_file(&incoming.path);
    }

    update_transfer_status(db_conn, transfer_id, "cancelled");
    if let Some(peer) = peer {
        let _ = swarm.behaviour_mut().wire.send_request(
            &peer,
            WireMessage::FileCancel {
                transfer_id: transfer_id.to_string(),
            },
        );
    }
}

/// Pengawas transfer: menggagalkan transfer yang koneksinya hilang dan
/// melanjutkan transfer yang macet saat peer masih terhubung.
fn pairing_watchdog(
    swarm: &mut Swarm<DropleBehaviour>,
    wire: &mut WireState,
    shared: &Arc<Mutex<SharedState>>,
) {
    let now = Instant::now();
    let expired: Vec<PeerId> = wire
        .pairing_started
        .iter()
        .filter(|(_, started)| now.duration_since(**started) >= PAIRING_TIMEOUT)
        .map(|(peer, _)| *peer)
        .collect();
    for peer in expired {
        let id = peer.to_string();
        wire.pairing_started.remove(&peer);
        wire.pairing_outbound.remove(&peer);
        let already_paired = shared
            .lock()
            .map(|state| {
                state
                    .peers
                    .get(&id)
                    .map(|entry| entry.paired)
                    .unwrap_or(false)
            })
            .unwrap_or(false);
        if already_paired {
            continue;
        }
        wire.dialing.remove(&peer);
        wire.reconnects.remove(&peer);
        if let Ok(mut state) = shared.lock() {
            if let Some(entry) = state.peers.get_mut(&id) {
                entry.connecting = false;
                entry.paired = false;
            }
            state.pairing_notifications.push((id, false));
        }
        let _ = swarm.disconnect_peer_id(peer);
    }
}

fn reconnect_delay(attempts: u32) -> Duration {
    let shift = attempts.min(5);
    let millis = REDIAL_BASE_DELAY.as_millis() as u64 * (1u64 << shift);
    Duration::from_millis(millis.min(REDIAL_MAX_DELAY.as_millis() as u64))
}

/// Menghubungi ulang peer paired/connecting setelah koneksinya putus. Backoff
/// dibatasi agar tidak membanjiri jaringan, dan dihentikan bila pengguna
/// memutuskan sendiri atau batas percobaan tercapai (mDNS tetap bisa memicu
/// dial baru saat peer muncul kembali).
fn reconnect_watchdog(
    swarm: &mut Swarm<DropleBehaviour>,
    wire: &mut WireState,
    shared: &Arc<Mutex<SharedState>>,
    relay_addr: Option<&Multiaddr>,
) {
    let now = Instant::now();
    wire.dialing
        .retain(|_, started| now.duration_since(*started) < DIAL_INFLIGHT_TTL);

    let due: Vec<PeerId> = wire
        .reconnects
        .iter()
        .filter(|(peer, state)| {
            now >= state.next_at
                && !swarm.is_connected(peer)
                && !wire.manually_disconnected.contains(peer)
        })
        .map(|(peer, _)| *peer)
        .collect();

    for peer in due {
        let id = peer.to_string();
        let (wanted, addrs) = shared
            .lock()
            .map(|state| {
                let entry = state.peers.get(&id);
                (
                    entry
                        .map(|entry| entry.paired || entry.connecting)
                        .unwrap_or(false),
                    entry
                        .map(|entry| entry.addresses.clone())
                        .unwrap_or_default(),
                )
            })
            .unwrap_or((false, Vec::new()));
        if !wanted {
            wire.reconnects.remove(&peer);
            continue;
        }

        let attempts = wire
            .reconnects
            .get(&peer)
            .map(|state| state.attempts)
            .unwrap_or(0);
        if attempts >= MAX_REDIAL_ATTEMPTS {
            wire.reconnects.remove(&peer);
            if !swarm.is_connected(&peer) {
                if let Ok(mut state) = shared.lock() {
                    if let Some(entry) = state.peers.get_mut(&id) {
                        if !entry.connected {
                            entry.connecting = false;
                            entry.paired = false;
                        }
                    }
                }
            }
            continue;
        }

        let attempted = if swarm.is_connected(&peer) {
            false
        } else {
            dial_peer_tracked(swarm, wire, peer, &addrs, relay_addr, false)
        };
        let stalled = !attempted && !wire.dialing.contains_key(&peer) && !swarm.is_connected(&peer);
        let Some(state) = wire.reconnects.get_mut(&peer) else {
            continue;
        };
        if attempted || stalled {
            state.attempts += 1;
        }
        state.next_at = now + reconnect_delay(state.attempts);
    }
}

fn file_watchdog(
    swarm: &mut Swarm<DropleBehaviour>,
    wire: &mut WireState,
    db_conn: &Option<Connection>,
    shared: &Arc<Mutex<SharedState>>,
) {
    let now = Instant::now();

    let expired_offers: Vec<String> = wire
        .pending_offers
        .iter()
        .filter(|(_, offer)| now.duration_since(offer.created) >= PENDING_OFFER_TTL)
        .map(|(id, _)| id.clone())
        .collect();
    for id in expired_offers {
        if let Ok(mut state) = shared.lock() {
            state.pending_file_offers.remove(&id);
        }
        if let Some(offer) = wire.pending_offers.remove(&id) {
            let _ = swarm
                .behaviour_mut()
                .wire
                .send_response(offer.channel, WireMessage::nack("waktu persetujuan habis"));
        }
    }

    let mut fail_ids: Vec<String> = Vec::new();
    let mut resume_ids: Vec<String> = Vec::new();
    for (id, transfer) in &wire.outbound {
        let connected = peer_is_connected(shared, &transfer.peer);
        let has_pending = wire
            .pending
            .values()
            .any(|action| action.transfer_id == *id);
        let idle = now.duration_since(transfer.last_activity);
        let expired = now.duration_since(transfer.started) >= TRANSFER_MAX_DURATION;
        if expired || idle >= TRANSFER_STALL_TIMEOUT {
            fail_ids.push(id.clone());
        } else if !connected && idle >= TRANSFER_DISCONNECT_GRACE {
            fail_ids.push(id.clone());
        } else if connected && !has_pending && idle >= TRANSFER_IDLE_RESUME {
            resume_ids.push(id.clone());
        }
    }
    for id in fail_ids {
        fail_outbound_transfer(swarm, wire, db_conn, &id, "failed");
    }
    for id in resume_ids {
        resume_transfer(swarm, wire, db_conn, &id);
    }

    let mut incoming_fail: Vec<(String, PeerId)> = Vec::new();
    for (id, transfer) in &wire.incoming {
        let idle = now.duration_since(transfer.last_activity);
        if idle >= TRANSFER_STALL_TIMEOUT
            || (!peer_is_connected(shared, &transfer.peer) && idle >= TRANSFER_DISCONNECT_GRACE)
        {
            incoming_fail.push((id.clone(), transfer.peer));
        }
    }
    for (id, peer) in incoming_fail {
        if let Some(incoming) = wire.incoming.remove(&id) {
            drop(incoming.file);
            let _ = std::fs::remove_file(&incoming.path);
            update_transfer_status(db_conn, &id, "failed");
            let _ = swarm
                .behaviour_mut()
                .wire
                .send_request(&peer, WireMessage::FileCancel { transfer_id: id });
        }
    }

    // Rekonsiliasi baris DB yang tidak lagi punya state di memori (mis. proses
    // restart atau handoff perintah yang gagal). Beri tenggang agar baris yang
    // baru dibuat sempat diproses.
    if let Some(conn) = db_conn {
        if let Ok(rows) = db::list_unfinished_file_transfers(conn) {
            let grace = TRANSFER_RECONCILE_GRACE.as_millis() as i64;
            for (id, created_at) in rows {
                if wire.outbound.contains_key(&id)
                    || wire.incoming.contains_key(&id)
                    || wire.pending_offers.contains_key(&id)
                {
                    continue;
                }
                if now_millis().saturating_sub(created_at) < grace {
                    continue;
                }
                update_transfer_status(db_conn, &id, "failed");
            }
        }
    }
}

fn handle_wire_event(
    event: request_response::Event<WireMessage, WireMessage>,
    shared: &Arc<Mutex<SharedState>>,
    db_conn: &Option<Connection>,
    swarm: &mut Swarm<DropleBehaviour>,
    wire: &mut WireState,
    cmd_tx: &async_channel::Sender<NetworkCommand>,
) {
    match event {
        request_response::Event::Message { peer, message, .. } => match message {
            ReqResMessage::Request {
                request, channel, ..
            } => {
                if matches!(request, WireMessage::PairingRequest) {
                    let id = peer.to_string();
                    wire.manually_disconnected.remove(&peer);
                    wire.reconnects.remove(&peer);
                    let blocked = shared
                        .lock()
                        .map(|state| {
                            state
                                .peers
                                .iter()
                                .any(|(pid, entry)| entry.paired && *pid != id)
                        })
                        .unwrap_or(false);
                    if blocked {
                        let _ = swarm
                            .behaviour_mut()
                            .wire
                            .send_response(channel, WireMessage::PairingResult { accepted: false });
                        return;
                    }
                    let already_paired = shared
                        .lock()
                        .map(|state| {
                            state
                                .peers
                                .get(&id)
                                .map(|entry| entry.paired && entry.connected)
                                .unwrap_or(false)
                        })
                        .unwrap_or(false);
                    if already_paired {
                        let _ = swarm.behaviour_mut().wire.send_response(
                            channel,
                            WireMessage::PairingResult { accepted: true },
                        );
                        return;
                    }
                    if let Ok(mut state) = shared.lock() {
                        state.pending_approvals.insert(id.clone(), id.clone());
                        state.rejected_peers.remove(&id);
                        if let Some(entry) = state.peers.get_mut(&id) {
                            // Sisi target hanya menunggu persetujuan pengguna.
                            // `connecting` adalah status sisi inisiatif; jika
                            // diset di sini, kartu peer target menampilkan
                            // "Batal menghubungkan" alih-alih dialog terima/tolak.
                            entry.connecting = false;
                        }
                    }
                    wire.pairing_inbound.insert(id, channel);
                    return;
                }
                if let WireMessage::FileOffer {
                    transfer_id,
                    file_name,
                    file_size,
                    file_hash,
                } = &request
                {
                    register_file_offer(
                        &peer,
                        transfer_id.clone(),
                        file_name.clone(),
                        *file_size,
                        file_hash.clone(),
                        channel,
                        swarm,
                        shared,
                        db_conn,
                        wire,
                    );
                    return;
                }
                if let WireMessage::AdbProbe { port } = request {
                    handle_adb_probe(&peer, port, channel, shared, cmd_tx);
                    return;
                }
                if let WireMessage::DisconnectNotice = &request {
                    handle_remote_disconnect(&peer, swarm, wire, shared, db_conn);
                    let _ = swarm
                        .behaviour_mut()
                        .wire
                        .send_response(channel, WireMessage::ack("disconnected"));
                    return;
                }
                if let WireMessage::TunnelOpen {
                    tunnel_id,
                    target_port,
                } = request
                {
                    handle_tunnel_open(
                        &peer,
                        tunnel_id,
                        target_port,
                        channel,
                        swarm,
                        shared,
                        cmd_tx,
                    );
                    return;
                }
                let response = handle_incoming_request(request, &peer, shared, db_conn, wire);
                let _ = swarm.behaviour_mut().wire.send_response(channel, response);
            }
            ReqResMessage::Response {
                request_id,
                response,
                ..
            } => handle_wire_response(request_id, response, shared, db_conn, swarm, wire, cmd_tx),
        },
        request_response::Event::OutboundFailure {
            peer,
            request_id,
            error,
            ..
        } => {
            let _ = error;
            // Sebagian kegagalan protokol terjadi tepat saat transport putus dan
            // belum tentu memicu ConnectionClosed lebih dulu.
            if !swarm.is_connected(&peer) {
                set_connected(shared, db_conn, &peer, false);
            }
            if let Some(paired_peer) = wire.pairing_requests.remove(&request_id) {
                let newer_request_in_flight = wire
                    .pairing_requests
                    .values()
                    .any(|active| *active == paired_peer);
                if !newer_request_in_flight {
                    let id = paired_peer.to_string();
                    let already_paired = shared
                        .lock()
                        .map(|state| {
                            state
                                .peers
                                .get(&id)
                                .map(|entry| entry.paired)
                                .unwrap_or(false)
                        })
                        .unwrap_or(false);
                    if already_paired {
                        wire.pairing_started.remove(&paired_peer);
                        wire.pairing_outbound.remove(&paired_peer);
                        wire.dialing.remove(&paired_peer);
                        wire.reconnects.remove(&paired_peer);
                    } else if swarm.is_connected(&paired_peer) {
                        // Koneksi masih ada (mis. salah satu koneksi ganda
                        // tertutup); kirim ulang permintaan pada koneksi lain
                        // tanpa mengulang batas waktu total.
                        send_pairing_request(swarm, wire, paired_peer);
                    } else {
                        wire.pairing_started.remove(&paired_peer);
                        wire.pairing_outbound.remove(&paired_peer);
                        wire.dialing.remove(&paired_peer);
                        wire.reconnects.remove(&paired_peer);
                        if let Ok(mut state) = shared.lock() {
                            if let Some(entry) = state.peers.get_mut(&id) {
                                entry.connecting = false;
                                entry.paired = false;
                            }
                            state.pairing_notifications.push((id, false));
                        }
                        // Tutup koneksi agar sisi target juga membersihkan
                        // permintaan yang belum dijawab dan dialognya hilang.
                        let _ = swarm.disconnect_peer_id(paired_peer);
                    }
                }
                return;
            }
            if let Some(pending) = wire.pending_disconnects.remove(&request_id) {
                let _ = swarm.disconnect_peer_id(pending.peer);
                return;
            }
            if let Some(probe) = wire.adb_probes.remove(&request_id) {
                let _ = probe.reply.send(Err(DropleError::Network(
                    "gagal menghubungi perangkat target untuk pemeriksaan ADB. Pastikan Drople di HP aktif dan terhubung.".into(),
                )));
                return;
            }
            let Some(action) = wire.pending.remove(&request_id) else {
                return;
            };
            if action.kind == PendingKind::Chunk {
                if let Some(transfer) = wire.outbound.get_mut(&action.transfer_id) {
                    transfer.next_index = transfer.next_index.saturating_sub(1);
                }
            }
            let Some(peer) = wire.outbound.get(&action.transfer_id).map(|t| t.peer) else {
                return;
            };
            if let Some(transfer) = wire.outbound.get_mut(&action.transfer_id) {
                transfer.attempts += 1;
            }
            let attempts = wire
                .outbound
                .get(&action.transfer_id)
                .map(|t| t.attempts)
                .unwrap_or(0);
            let connected = peer_is_connected(shared, &peer);
            if !connected || attempts >= MAX_TRANSFER_ATTEMPTS {
                fail_outbound_transfer(swarm, wire, db_conn, &action.transfer_id, "failed");
                return;
            }
            update_transfer_status(db_conn, &action.transfer_id, "pending");
            resume_transfer(swarm, wire, db_conn, &action.transfer_id);
        }
        _ => {}
    }
}

fn handle_wire_response(
    request_id: request_response::OutboundRequestId,
    response: WireMessage,
    shared: &Arc<Mutex<SharedState>>,
    db_conn: &Option<Connection>,
    swarm: &mut Swarm<DropleBehaviour>,
    wire: &mut WireState,
    cmd_tx: &async_channel::Sender<NetworkCommand>,
) {
    match response {
        WireMessage::PairingResult { accepted } => {
            if let Some(peer) = wire.pairing_requests.remove(&request_id) {
                wire.pairing_started.remove(&peer);
                if let Ok(mut state) = shared.lock() {
                    if let Some(entry) = state.peers.get_mut(&peer.to_string()) {
                        entry.connecting = false;
                        entry.paired = accepted;
                    }
                    state
                        .pairing_notifications
                        .push((peer.to_string(), accepted));
                }
                if !accepted {
                    let _ = swarm.disconnect_peer_id(peer);
                } else {
                    let (enabled, port) = shared
                        .lock()
                        .map(|s| (s.adb_target_enabled, s.adb_target_port))
                        .unwrap_or((false, 5555));
                    if enabled {
                        swarm.behaviour_mut().wire.send_request(
                            &peer,
                            WireMessage::AdbTargetInfo { enabled, port },
                        );
                    }
                }
            }
        }
        // Catatan bersifat lokal per perangkat; delta dari peer tidak diterapkan.
        WireMessage::Sync { .. } => {}
        WireMessage::AdbProbeResult {
            ready,
            port,
            message,
        } => {
            let Some(probe) = wire.adb_probes.remove(&request_id) else {
                return;
            };
            let _ = cmd_tx.send_blocking(NetworkCommand::AdbProbeOutcome {
                peer_id: probe.peer,
                target_port: if port > 0 { port } else { probe.target_port },
                ready,
                message,
                reply: probe.reply,
            });
        }
        WireMessage::Ack { ok, message } => {
            if let Some(pending) = wire.pending_disconnects.remove(&request_id) {
                let _ = swarm.disconnect_peer_id(pending.peer);
                return;
            }
            if let Some(pending) = wire.pending_tunnels.remove(&request_id) {
                if ok {
                    let write_tx = spawn_tcp_relay(
                        pending.stream,
                        pending.peer,
                        pending.tunnel_id.clone(),
                        cmd_tx.clone(),
                    );
                    wire.tunnels.insert(
                        pending.tunnel_id,
                        TunnelSession::new(pending.peer, write_tx),
                    );
                }
                return;
            }
            let Some(action) = wire.pending.remove(&request_id) else {
                return;
            };
            if !ok {
                if transfer_is_terminal(db_conn, &action.transfer_id) {
                    wire.outbound.remove(&action.transfer_id);
                    wire.pending
                        .retain(|_, pending| pending.transfer_id != action.transfer_id);
                    return;
                }
                if wire.outbound.contains_key(&action.transfer_id)
                    && message.contains("tidak dikenal")
                {
                    if let Some(transfer) = wire.outbound.get_mut(&action.transfer_id) {
                        transfer.next_index = 0;
                        transfer.offer_acked = false;
                        transfer.attempts = 0;
                        transfer.last_activity = Instant::now();
                    }
                    update_transfer_status(db_conn, &action.transfer_id, "pending");
                    send_file_offer(swarm, wire, &action.transfer_id);
                    return;
                }
                fail_outbound_transfer(swarm, wire, db_conn, &action.transfer_id, "failed");
                return;
            }
            if let Some(transfer) = wire.outbound.get_mut(&action.transfer_id) {
                transfer.last_activity = Instant::now();
                transfer.attempts = 0;
            }
            match action.kind {
                PendingKind::Offer => {
                    if let Some(transfer) = wire.outbound.get_mut(&action.transfer_id) {
                        transfer.offer_acked = true;
                    }
                    send_next_chunk(swarm, wire, db_conn, &action.transfer_id);
                }
                PendingKind::Chunk => {
                    send_next_chunk(swarm, wire, db_conn, &action.transfer_id);
                }
                PendingKind::Done => {
                    if let Some(done) = wire.outbound.remove(&action.transfer_id) {
                        update_transfer_status(db_conn, &action.transfer_id, "completed");
                        set_transfer_progress(db_conn, &action.transfer_id, done.file_size);
                    }
                }
            }
        }
        _ => {}
    }
}

fn handle_incoming_request(
    request: WireMessage,
    peer: &PeerId,
    shared: &Arc<Mutex<SharedState>>,
    db_conn: &Option<Connection>,
    wire: &mut WireState,
) -> WireMessage {
    match request {
        WireMessage::PairingRequest => {
            let id = peer.to_string();
            if let Ok(mut state) = shared.lock() {
                state.pending_approvals.insert(id.clone(), id.clone());
                state.rejected_peers.remove(&id);
            }
            WireMessage::nack("permintaan harus diproses oleh handler pairing")
        }
        WireMessage::PairingResult { .. } => {
            WireMessage::nack("respons pairing tidak valid sebagai permintaan")
        }
        WireMessage::Sync { .. } => {
            WireMessage::nack("sinkronisasi catatan antar perangkat dinonaktifkan".to_string())
        }
        WireMessage::FileOffer { .. } => {
            WireMessage::nack("penawaran file harus diproses oleh handler persetujuan")
        }
        WireMessage::FileChunk {
            transfer_id,
            index,
            total,
            chunk_hash,
            data,
        } => {
            let _ = total;
            let Some(incoming) = wire.incoming.get(&transfer_id) else {
                return WireMessage::nack("transfer tidak dikenal");
            };
            if incoming.peer != *peer {
                return WireMessage::nack("peer tidak berhak atas transfer ini");
            }
            let bytes = match B64.decode(data.as_bytes()) {
                Ok(bytes) => bytes,
                Err(_) => return WireMessage::nack("chunk bukan base64 valid"),
            };
            let actual = sha256_hex(&bytes);
            if actual != chunk_hash {
                fail_incoming_transfer(wire, db_conn, &transfer_id, "failed");
                return WireMessage::nack("hash chunk tidak cocok");
            }
            let failure: Option<String> = 'chunk: {
                let Some(incoming) = wire.incoming.get_mut(&transfer_id) else {
                    return WireMessage::nack("transfer tidak dikenal");
                };
                if incoming.received.contains(&index) {
                    return WireMessage::ack("chunk sudah diterima");
                }
                let offset = index as u64 * chunking::CHUNK_SIZE as u64;
                if let Err(e) = incoming.file.seek(SeekFrom::Start(offset)) {
                    break 'chunk Some(e.to_string());
                }
                if let Err(e) = incoming.file.write_all(&bytes) {
                    break 'chunk Some(e.to_string());
                }
                incoming.hasher.update(&bytes);
                incoming.received.insert(index);
                incoming.written += bytes.len() as i64;
                incoming.last_activity = Instant::now();
                set_transfer_progress(db_conn, &transfer_id, incoming.written);
                None
            };
            if let Some(message) = failure {
                fail_incoming_transfer(wire, db_conn, &transfer_id, "failed");
                return WireMessage::nack(message);
            }
            WireMessage::ack("chunk diterima")
        }
        WireMessage::FileDone { transfer_id } => {
            let Some(existing) = wire.incoming.get(&transfer_id) else {
                return WireMessage::nack("transfer tidak dikenal");
            };
            if existing.peer != *peer {
                return WireMessage::nack("peer tidak berhak atas transfer ini");
            }
            let Some(incoming) = wire.incoming.remove(&transfer_id) else {
                return WireMessage::nack("transfer tidak dikenal");
            };
            let actual = hex_digest(incoming.hasher.finalize());
            drop(incoming.file);
            if actual != incoming.expected_hash {
                let _ = std::fs::remove_file(&incoming.path);
                update_transfer_status(db_conn, &transfer_id, "failed");
                return WireMessage::nack("hash file tidak cocok");
            }
            update_transfer_status(db_conn, &transfer_id, "completed");
            set_transfer_progress(db_conn, &transfer_id, incoming.written.max(0));
            WireMessage::ack("transfer selesai")
        }
        WireMessage::FileCancel { transfer_id } => {
            // Penerima meminta pembatalan (atau sebaliknya). Hentikan state
            // lokal tanpa mengirim balasan cancel lagi.
            if let Some(transfer) = wire.outbound.get(&transfer_id) {
                if transfer.peer != *peer {
                    return WireMessage::nack("peer tidak berhak atas transfer ini");
                }
            }
            if let Some(offer) = wire.pending_offers.get(&transfer_id) {
                if offer.peer != *peer {
                    return WireMessage::nack("peer tidak berhak atas transfer ini");
                }
            }
            if let Some(incoming) = wire.incoming.get(&transfer_id) {
                if incoming.peer != *peer {
                    return WireMessage::nack("peer tidak berhak atas transfer ini");
                }
            }
            let had = wire.outbound.contains_key(&transfer_id)
                || wire.incoming.contains_key(&transfer_id)
                || wire.pending_offers.contains_key(&transfer_id);
            wire.pending_offers.remove(&transfer_id);
            if let Ok(mut state) = shared.lock() {
                state.pending_file_offers.remove(&transfer_id);
            }
            let outbound = wire.outbound.remove(&transfer_id);
            if outbound.is_some() {
                wire.pending
                    .retain(|_, action| action.transfer_id != transfer_id);
            }
            if let Some(incoming) = wire.incoming.remove(&transfer_id) {
                drop(incoming.file);
                let _ = std::fs::remove_file(&incoming.path);
            }
            if had || outbound.is_some() {
                update_transfer_status(db_conn, &transfer_id, "cancelled");
            }
            WireMessage::ack("transfer dibatalkan")
        }
        WireMessage::AdbProbe { .. } => {
            WireMessage::nack("pemeriksaan ADB harus diproses oleh handler probe")
        }
        WireMessage::AdbProbeResult { .. } => {
            WireMessage::nack("hasil pemeriksaan ADB tidak valid sebagai permintaan")
        }
        WireMessage::AdbTargetInfo { enabled, port } => {
            if !is_peer_paired(shared, peer) {
                return WireMessage::nack("koneksi belum diizinkan");
            }
            let id = peer.to_string();
            if let Ok(mut state) = shared.lock() {
                if let Some(entry) = state.peers.get_mut(&id) {
                    entry.adb_target_enabled = enabled;
                    entry.adb_target_port = port;
                }
            }
            WireMessage::ack("ok")
        }
        WireMessage::DisconnectNotice => {
            WireMessage::nack("pemberitahuan putus harus diproses oleh handler khusus")
        }
        WireMessage::TunnelOpen { .. } => {
            WireMessage::nack("tunnel open harus diproses oleh handler tunnel")
        }
        WireMessage::TunnelData {
            tunnel_id,
            seq,
            data,
        } => {
            let Some(session) = wire.tunnels.get_mut(&tunnel_id) else {
                return WireMessage::nack("tunnel tidak dikenal");
            };
            if session.peer != *peer {
                return WireMessage::nack("peer tidak berhak atas tunnel ini");
            }
            let Ok(bytes) = B64.decode(data.as_bytes()) else {
                return WireMessage::nack("data tunnel bukan base64 valid");
            };
            if !session.push_data(seq, bytes) {
                wire.tunnels.remove(&tunnel_id);
                return WireMessage::nack("koneksi tunnel lokal tertutup");
            }
            if session.should_close() {
                wire.tunnels.remove(&tunnel_id);
            }
            WireMessage::ack("ok")
        }
        WireMessage::TunnelClose { tunnel_id, seq } => {
            let should_remove = if let Some(session) = wire.tunnels.get_mut(&tunnel_id) {
                if session.peer != *peer {
                    false
                } else {
                    session.close_at_seq = Some(seq);
                    session.should_close()
                }
            } else {
                false
            };
            if should_remove {
                wire.tunnels.remove(&tunnel_id);
            }
            WireMessage::ack("tunnel closed")
        }
        WireMessage::Ack { .. } => WireMessage::ack("ok"),
    }
}

fn is_peer_paired(shared: &Arc<Mutex<SharedState>>, peer: &PeerId) -> bool {
    let id = peer.to_string();
    shared
        .lock()
        .map(|s| s.peers.get(&id).map(|e| e.paired).unwrap_or(false))
        .unwrap_or(false)
}

fn handle_adb_probe(
    peer: &PeerId,
    port: u16,
    channel: request_response::ResponseChannel<WireMessage>,
    shared: &Arc<Mutex<SharedState>>,
    cmd_tx: &async_channel::Sender<NetworkCommand>,
) {
    if !is_peer_paired(shared, peer) {
        let _ = cmd_tx.send_blocking(NetworkCommand::AdbProbeReply {
            channel,
            ready: false,
            port,
            message: "perangkat belum di-pairing dengan Drople".into(),
        });
        return;
    }

    let (enabled, configured_port) = shared
        .lock()
        .map(|s| (s.adb_target_enabled, s.adb_target_port))
        .unwrap_or((false, 5555));
    let cmd_tx = cmd_tx.clone();
    tokio::spawn(async move {
        if !enabled {
            let _ = cmd_tx
                .send(NetworkCommand::AdbProbeReply {
                    channel,
                    ready: false,
                    port,
                    message: "mode target ADB belum diaktifkan di perangkat Android".to_string(),
                })
                .await;
            return;
        }
        let effective = if port > 0 {
            port
        } else if configured_port > 0 {
            configured_port
        } else {
            5555
        };
        let checked = tokio::time::timeout(
            ADB_TARGET_CONNECT_TIMEOUT,
            tokio::net::TcpStream::connect(("127.0.0.1", effective)),
        )
        .await;
        let (ready, message) = match checked {
            Ok(Ok(_stream)) => (true, String::new()),
            Ok(Err(_)) | Err(_) => (
                false,
                format!(
                    "port {effective} tidak menerima koneksi ADB di perangkat Android — aktifkan Wireless debugging dan pakai port yang tampil di layar HP"
                ),
            ),
        };
        let _ = cmd_tx
            .send(NetworkCommand::AdbProbeReply {
                channel,
                ready,
                port: effective,
                message,
            })
            .await;
    });
}

fn adb_probe_watchdog(wire: &mut WireState) {
    let now = Instant::now();
    let expired: Vec<request_response::OutboundRequestId> = wire
        .adb_probes
        .iter()
        .filter(|(_, probe)| now.duration_since(probe.started) >= ADB_PROBE_TIMEOUT)
        .map(|(id, _)| *id)
        .collect();
    for id in expired {
        if let Some(probe) = wire.adb_probes.remove(&id) {
            let _ = probe.reply.send(Err(DropleError::Network(
                "perangkat target tidak merespons pemeriksaan ADB. Pastikan Drople di HP aktif dan berada di jaringan yang sama.".into(),
            )));
        }
    }
}

fn request_peer_disconnect(
    swarm: &mut Swarm<DropleBehaviour>,
    wire: &mut WireState,
    peer: PeerId,
) {
    if !swarm.is_connected(&peer) {
        let _ = swarm.disconnect_peer_id(peer);
        return;
    }
    if wire
        .pending_disconnects
        .values()
        .any(|pending| pending.peer == peer)
    {
        return;
    }
    let request_id = swarm
        .behaviour_mut()
        .wire
        .send_request(&peer, WireMessage::DisconnectNotice);
    wire.pending_disconnects.insert(
        request_id,
        PendingDisconnect {
            peer,
            started: Instant::now(),
        },
    );
}

/// Saat aplikasi ditutup, beri tahu semua peer yang sedang terhubung agar
/// mereka langsung memutus sesi dan menghapus perangkat ini dari daftar.
/// Tunggu singkat sampai balasan ACK/transport selesai sebelum swarm dibuang.
async fn graceful_shutdown(
    swarm: &mut Swarm<DropleBehaviour>,
    wire: &mut WireState,
    shared: &Arc<Mutex<SharedState>>,
    db_conn: &Option<Connection>,
    relay_addr: &mut Option<Multiaddr>,
    cmd_tx: &async_channel::Sender<NetworkCommand>,
) {
    let peers: Vec<PeerId> = shared
        .lock()
        .map(|state| {
            state
                .peers
                .iter()
                .filter(|(_, entry)| entry.connected)
                .filter_map(|(id, _)| id.parse::<PeerId>().ok())
                .collect()
        })
        .unwrap_or_default();
    for peer in peers {
        request_peer_disconnect(swarm, wire, peer);
    }
    let deadline = Instant::now() + Duration::from_millis(700);
    while !wire.pending_disconnects.is_empty() {
        let now = Instant::now();
        if now >= deadline {
            break;
        }
        let step = (deadline - now).min(Duration::from_millis(50));
        if let Ok(event) = tokio::time::timeout(step, swarm.select_next_some()).await {
            handle_swarm_event(event, shared, db_conn, relay_addr, swarm, wire, cmd_tx);
        }
    }
}

fn disconnect_watchdog(swarm: &mut Swarm<DropleBehaviour>, wire: &mut WireState) {
    let now = Instant::now();
    let expired: Vec<request_response::OutboundRequestId> = wire
        .pending_disconnects
        .iter()
        .filter(|(_, pending)| now.duration_since(pending.started) >= DISCONNECT_NOTICE_GRACE)
        .map(|(id, _)| *id)
        .collect();
    for id in expired {
        if let Some(pending) = wire.pending_disconnects.remove(&id) {
            let _ = swarm.disconnect_peer_id(pending.peer);
        }
    }
}

fn handle_remote_disconnect(
    peer: &PeerId,
    swarm: &mut Swarm<DropleBehaviour>,
    wire: &mut WireState,
    shared: &Arc<Mutex<SharedState>>,
    db_conn: &Option<Connection>,
) {
    let id = peer.to_string();
    wire.manually_disconnected.insert(*peer);
    wire.pairing_outbound.remove(peer);
    wire.pairing_started.remove(peer);
    wire.pairing_inbound.remove(&id);
    wire.dialing.remove(peer);
    wire.reconnects.remove(peer);
    set_connected(shared, db_conn, peer, false);
    if let Ok(mut state) = shared.lock() {
        state.pending_approvals.remove(&id);
        // Peer mengirim pemberitahuan putus (mis. aplikasi ditutup), jadi
        // hapus dari daftar agar tidak lagi terdeteksi sampai muncul kembali.
        state.peers.remove(&id);
    }
    fail_peer_transfers(wire, db_conn, peer);
    stop_tunnel_for_peer(swarm, shared, wire, peer);
}

fn stop_tunnel_for_peer(
    swarm: &mut Swarm<DropleBehaviour>,
    shared: &Arc<Mutex<SharedState>>,
    wire: &mut WireState,
    peer: &PeerId,
) {
    let peer_id = peer.to_string();
    let active_for_peer = shared
        .lock()
        .map(|s| s.adb_tunnel_peer_id.as_deref() == Some(peer_id.as_str()))
        .unwrap_or(false);
    if active_for_peer {
        if let Some(handle) = wire.tunnel_listener.take() {
            handle.abort();
        }
        if let Ok(mut state) = shared.lock() {
            state.adb_tunnel_active = false;
            state.adb_tunnel_local_port = 0;
            state.adb_tunnel_peer_id = None;
        }
    }
    let tunnel_ids: Vec<String> = wire
        .tunnels
        .iter()
        .filter(|(_, session)| session.peer == *peer)
        .map(|(id, _)| id.clone())
        .collect();
    for tunnel_id in tunnel_ids {
        if wire.tunnels.remove(&tunnel_id).is_some() {
            let _ = swarm.behaviour_mut().wire.send_request(
                peer,
                WireMessage::TunnelClose {
                    tunnel_id,
                    seq: 0,
                },
            );
        }
    }
}

async fn start_adb_tunnel_listener(
    peer_id_str: &str,
    target_port: u16,
    shared: &Arc<Mutex<SharedState>>,
    wire: &mut WireState,
    cmd_tx: &async_channel::Sender<NetworkCommand>,
) -> Result<u16> {
    let peer: PeerId = peer_id_str
        .parse()
        .map_err(|_| DropleError::InvalidInput("peer id tidak valid".into()))?;
    if !is_peer_paired(shared, &peer) {
        return Err(DropleError::Network(
            "perangkat belum di-pairing dengan Drople".into(),
        ));
    }

    if let Some(old) = wire.tunnel_listener.take() {
        old.abort();
    }
    wire.tunnels.clear();

    let listener = tokio::net::TcpListener::bind("127.0.0.1:0")
        .await
        .map_err(|e| DropleError::Network(format!("gagal bind listener ADB: {e}")))?;
    let local_port = listener
        .local_addr()
        .map_err(|e| DropleError::Network(format!("gagal baca port lokal: {e}")))?
        .port();
    let effective_target = if target_port == 0 { 5555 } else { target_port };

    if let Ok(mut state) = shared.lock() {
        state.adb_tunnel_active = true;
        state.adb_tunnel_local_port = local_port;
        state.adb_tunnel_peer_id = Some(peer_id_str.to_string());
        state.adb_tunnel_remote_port = effective_target;
    }

    let cmd_tx = cmd_tx.clone();
    let join = tokio::spawn(async move {
        loop {
            let Ok((stream, _)) = listener.accept().await else {
                break;
            };
            let tunnel_id = uuid::Uuid::new_v4().to_string();
            if cmd_tx
                .send(NetworkCommand::TunnelLocalAccepted {
                    peer_id: peer,
                    tunnel_id,
                    target_port: effective_target,
                    stream,
                })
                .await
                .is_err()
            {
                break;
            }
        }
    });
    wire.tunnel_listener = Some(join.abort_handle());
    Ok(local_port)
}

fn handle_tunnel_open(
    peer: &PeerId,
    tunnel_id: String,
    target_port: u16,
    channel: request_response::ResponseChannel<WireMessage>,
    swarm: &mut Swarm<DropleBehaviour>,
    shared: &Arc<Mutex<SharedState>>,
    cmd_tx: &async_channel::Sender<NetworkCommand>,
) {
    if !is_peer_paired(shared, peer) {
        let _ = swarm
            .behaviour_mut()
            .wire
            .send_response(channel, WireMessage::nack("koneksi belum diizinkan"));
        return;
    }

    let (enabled, configured_port) = shared
        .lock()
        .map(|s| (s.adb_target_enabled, s.adb_target_port))
        .unwrap_or((false, 5555));
    if !enabled {
        let _ = swarm.behaviour_mut().wire.send_response(
            channel,
            WireMessage::nack("mode target ADB belum diaktifkan di perangkat ini"),
        );
        return;
    }

    let port = if target_port > 0 {
        target_port
    } else if configured_port > 0 {
        configured_port
    } else {
        5555
    };

    let peer_id = *peer;
    let cmd_tx = cmd_tx.clone();
    tokio::spawn(async move {
        match tokio::net::TcpStream::connect(("127.0.0.1", port)).await {
            Ok(stream) => {
                let write_tx = spawn_tcp_relay(stream, peer_id, tunnel_id.clone(), cmd_tx.clone());
                let _ = cmd_tx
                    .send(NetworkCommand::TunnelConnectResult {
                        tunnel_id,
                        peer_id,
                        write_tx: Some(write_tx),
                        channel,
                        error: None,
                    })
                    .await;
            }
            Err(e) => {
                let _ = cmd_tx
                    .send(NetworkCommand::TunnelConnectResult {
                        tunnel_id,
                        peer_id,
                        write_tx: None,
                        channel,
                        error: Some(format!("gagal terhubung ke port ADB lokal {port}: {e}")),
                    })
                    .await;
            }
        }
    });
}

fn spawn_tcp_relay(
    stream: tokio::net::TcpStream,
    peer_id: PeerId,
    tunnel_id: String,
    cmd_tx: async_channel::Sender<NetworkCommand>,
) -> tokio::sync::mpsc::UnboundedSender<Vec<u8>> {
    use tokio::io::{AsyncReadExt, AsyncWriteExt};
    let (mut reader, mut writer) = stream.into_split();
    let (write_tx, mut write_rx) = tokio::sync::mpsc::unbounded_channel::<Vec<u8>>();

    tokio::spawn(async move {
        while let Some(bytes) = write_rx.recv().await {
            if writer.write_all(&bytes).await.is_err() {
                break;
            }
        }
        let _ = writer.shutdown().await;
    });

    tokio::spawn(async move {
        let mut buf = vec![0u8; 32 * 1024];
        let mut seq: u64 = 0;
        loop {
            match reader.read(&mut buf).await {
                Ok(0) | Err(_) => {
                    let _ = cmd_tx
                        .send(NetworkCommand::TunnelSendClose {
                            peer_id,
                            tunnel_id: tunnel_id.clone(),
                            seq,
                        })
                        .await;
                    break;
                }
                Ok(n) => {
                    let encoded = B64.encode(&buf[..n]);
                    let current_seq = seq;
                    seq += 1;
                    if cmd_tx
                        .send(NetworkCommand::TunnelSendData {
                            peer_id,
                            tunnel_id: tunnel_id.clone(),
                            seq: current_seq,
                            data: encoded,
                        })
                        .await
                        .is_err()
                    {
                        break;
                    }
                }
            }
        }
    });

    write_tx
}

/// Mendeteksi port Wireless Debugging Android (`_adb-tls-connect._tcp.local.`)
/// melalui mDNS di jaringan lokal perangkat ini.
pub fn detect_local_adb_port() -> Result<Option<u16>> {
    use mdns_sd::{ServiceDaemon, ServiceEvent};
    use std::net::IpAddr;

    let daemon = ServiceDaemon::new()
        .map_err(|e| DropleError::Network(format!("gagal memulai mDNS ADB: {e}")))?;
    let receiver = daemon
        .browse("_adb-tls-connect._tcp.local.")
        .map_err(|e| DropleError::Network(format!("gagal browse mDNS ADB: {e}")))?;

    let mut local_ips: std::collections::HashSet<IpAddr> = std::collections::HashSet::new();
    if let Ok(sock) = std::net::UdpSocket::bind("0.0.0.0:0") {
        if sock.connect("8.8.8.8:80").is_ok() {
            if let Ok(addr) = sock.local_addr() {
                local_ips.insert(addr.ip());
            }
        }
    }
    local_ips.insert(IpAddr::V4(std::net::Ipv4Addr::LOCALHOST));

    let deadline = Instant::now() + Duration::from_millis(900);
    let mut fallback_port: Option<u16> = None;
    let mut matched_port: Option<u16> = None;

    while Instant::now() < deadline {
        let remaining = deadline.saturating_duration_since(Instant::now());
        match receiver.recv_timeout(remaining.min(Duration::from_millis(120))) {
            Ok(ServiceEvent::ServiceResolved(info)) => {
                let port = info.get_port();
                if port > 0 {
                    let addrs = info.get_addresses();
                    if addrs.iter().any(|ip| local_ips.contains(&ip.to_ip_addr())) {
                        matched_port = Some(port);
                        break;
                    }
                    if fallback_port.is_none() {
                        fallback_port = Some(port);
                    }
                }
            }
            Ok(_) => {}
            Err(flume_or_timeout) => {
                let msg = flume_or_timeout.to_string();
                if !msg.contains("timed out") {
                    break;
                }
            }
        }
    }

    if let Ok(status) = daemon.shutdown() {
        let _ = status.recv_timeout(Duration::from_millis(400));
    }
    Ok(matched_port.or(fallback_port))
}

fn prepare_incoming(
    db_conn: &Option<Connection>,
    peer: &PeerId,
    transfer_id: &str,
    file_name: &str,
    file_size: i64,
    file_hash: &str,
) -> Result<IncomingTransfer> {
    let safe_name = Path::new(file_name)
        .file_name()
        .and_then(|n| n.to_str())
        .filter(|n| !n.is_empty())
        .unwrap_or("drople-file");
    if let Some(conn) = db_conn {
        if let Ok(existing) = db::get_file_transfer(conn, transfer_id) {
            // Baris terminal tidak boleh dihidupkan kembali menjadi transfer
            // baru; penawaran ulang untuk transfer yang sudah berakhir ditolak.
            if db::is_terminal_transfer_status(&existing.status) {
                return Err(DropleError::InvalidInput("transfer sudah berakhir".into()));
            }
        }
    }
    let dir = receive_dir(db_conn)?;
    std::fs::create_dir_all(&dir)
        .map_err(|e| DropleError::Internal(format!("gagal membuat folder terima: {e}")))?;
    let mut path = dir.join(safe_name);
    if path.exists() {
        path = dir.join(format!("{transfer_id}-{safe_name}"));
    }

    let file = OpenOptions::new()
        .create(true)
        .write(true)
        .truncate(true)
        .open(&path)
        .map_err(|e| DropleError::Internal(format!("gagal membuat file tujuan: {e}")))?;

    if let Some(conn) = db_conn {
        let exists = db::get_file_transfer(conn, transfer_id).is_ok();
        if !exists {
            db::create_file_transfer(
                conn,
                transfer_id,
                &peer.to_string(),
                safe_name,
                file_size,
                file_hash,
                "receive",
            )?;
        }
        db::set_file_transfer_local_path(conn, transfer_id, &path.to_string_lossy())?;
        db::update_file_transfer_status(conn, transfer_id, "active")?;
    }

    Ok(IncomingTransfer {
        peer: *peer,
        file,
        path,
        hasher: Sha256::new(),
        expected_hash: file_hash.to_string(),
        written: 0,
        received: std::collections::HashSet::new(),
        last_activity: Instant::now(),
    })
}

fn receive_dir(db_conn: &Option<Connection>) -> Result<PathBuf> {
    if let Some(conn) = db_conn {
        if let Some(dir) = db::get_setting(conn, RECEIVE_DIR_SETTING)? {
            if !dir.trim().is_empty() {
                return Ok(PathBuf::from(dir));
            }
        }
    }
    Ok(std::env::temp_dir().join("drople-downloads"))
}

fn update_transfer_status(db_conn: &Option<Connection>, transfer_id: &str, status: &str) {
    if let Some(conn) = db_conn {
        let _ = db::update_file_transfer_status(conn, transfer_id, status);
    }
}

fn transfer_is_terminal(db_conn: &Option<Connection>, transfer_id: &str) -> bool {
    let Some(conn) = db_conn else {
        return false;
    };
    db::get_file_transfer_status(conn, transfer_id)
        .map(|status| db::is_terminal_transfer_status(&status))
        .unwrap_or(false)
}

fn set_transfer_progress(db_conn: &Option<Connection>, transfer_id: &str, progress: i64) {
    if let Some(conn) = db_conn {
        let _ = db::update_file_transfer_progress(conn, transfer_id, progress);
    }
}

fn mark_transfer_failed(db_conn: &Option<Connection>, transfer_id: &str) {
    if let Some(conn) = db_conn {
        let _ = db::update_file_transfer_status(conn, transfer_id, "failed");
    }
}

fn sha256_hex(data: &[u8]) -> String {
    hex_digest(Sha256::digest(data))
}

fn hex_digest(digest: impl AsRef<[u8]>) -> String {
    digest.as_ref().iter().map(|b| format!("{b:02x}")).collect()
}

fn dial_peer_tracked(
    swarm: &mut Swarm<DropleBehaviour>,
    wire: &mut WireState,
    peer: PeerId,
    addrs: &[String],
    relay_addr: Option<&Multiaddr>,
    force: bool,
) -> bool {
    if swarm.is_connected(&peer) {
        wire.dialing.remove(&peer);
        return false;
    }
    if !force && wire.dialing.contains_key(&peer) {
        return false;
    }
    let has_usable_addr = addrs.iter().any(|addr| addr.parse::<Multiaddr>().is_ok());
    if !has_usable_addr && relay_addr.is_none() {
        wire.dialing.remove(&peer);
        return false;
    }
    wire.dialing.insert(peer, Instant::now());
    dial_peer(swarm, &peer.to_string(), addrs, relay_addr);
    true
}

fn dial_peer(
    swarm: &mut Swarm<DropleBehaviour>,
    peer_id: &str,
    addrs: &[String],
    relay_addr: Option<&Multiaddr>,
) {
    let Ok(target) = peer_id.parse::<PeerId>() else {
        return;
    };

    for raw in addrs {
        let Ok(mut addr) = raw.parse::<Multiaddr>() else {
            continue;
        };
        if !addr.iter().any(|p| matches!(p, Protocol::P2p(_))) {
            addr.push(Protocol::P2p(target));
        }
        let _ = swarm.dial(addr);
    }

    if let Some(relay) = relay_addr {
        if let Ok(addr) = format!("{relay}/p2p-circuit/p2p/{target}").parse::<Multiaddr>() {
            let _ = swarm.dial(addr);
        }
    }
}

/// Membuat kode pairing untuk handle, dipakai test.
pub fn pairing_code_for(handle: &NodeHandle) -> String {
    let state = handle.snapshot();
    pairing::new_code(
        state.local_peer_id,
        state.listen_addrs,
        state.local_fingerprint,
    )
}

#[cfg(test)]
mod tests {
    use super::*;

    fn tcp_loopback_addr(handle: &NodeHandle) -> Option<String> {
        handle
            .snapshot()
            .listen_addrs
            .into_iter()
            .find(|a| a.starts_with("/ip4/127.0.0.1/tcp/"))
    }

    #[test]
    fn two_nodes_connect_over_loopback() {
        let node_a =
            spawn(Keypair::generate_ed25519(), None, "Test Device".into()).expect("spawn A");
        node_a.wait_listen_addr(Duration::from_secs(5));
        let addr = tcp_loopback_addr(&node_a).expect("A punya listen addr");

        let node_b =
            spawn(Keypair::generate_ed25519(), None, "Test Device".into()).expect("spawn B");
        node_b.wait_listen_addr(Duration::from_secs(5));
        node_b.dial_addr(&addr);

        let started = std::time::Instant::now();
        let mut connected = false;
        while started.elapsed() < Duration::from_secs(10) {
            if node_b.snapshot().peers.values().any(|p| p.connected) {
                connected = true;
                break;
            }
            std::thread::sleep(Duration::from_millis(50));
        }

        node_b.stop();
        node_a.stop();
        assert!(connected, "node B harus terhubung ke node A via loopback");
    }

    #[test]
    fn send_file_to_unconnected_peer_fails_fast() {
        let node =
            spawn(Keypair::generate_ed25519(), None, "Test Device".into()).expect("spawn");
        node.wait_listen_addr(Duration::from_secs(5));
        let unknown_peer = Keypair::generate_ed25519().public().to_peer_id();

        let started = std::time::Instant::now();
        let result = node.send_file(
            &unknown_peer.to_string(),
            "transfer-tidak-terhubung",
            "/tmp/tidak-ada",
        );
        let elapsed = started.elapsed();
        node.stop();

        assert!(
            matches!(result, Err(DropleError::NotConnected)),
            "pengiriman ke peer yang tidak terhubung harus langsung gagal"
        );
        assert!(
            elapsed < Duration::from_secs(1),
            "kegagalan harus cepat, bukan menunggu timeout"
        );
    }

    #[test]
    fn disconnect_marks_peer_not_connected() {
        let node_a =
            spawn(Keypair::generate_ed25519(), None, "Test Device".into()).expect("spawn A");
        node_a.wait_listen_addr(Duration::from_secs(5));
        let addr = tcp_loopback_addr(&node_a).expect("A punya listen addr");
        let node_b =
            spawn(Keypair::generate_ed25519(), None, "Test Device".into()).expect("spawn B");
        node_b.wait_listen_addr(Duration::from_secs(5));
        let peer_a = node_a.local_peer_id().to_string();
        node_b.dial_peer(&peer_a, &[addr]);

        let started = std::time::Instant::now();
        while started.elapsed() < Duration::from_secs(10) {
            if node_b
                .snapshot()
                .peers
                .get(&peer_a)
                .map(|p| p.connected)
                .unwrap_or(false)
            {
                break;
            }
            std::thread::sleep(Duration::from_millis(50));
        }

        node_b.disconnect_peer(&peer_a);
        let mut disconnected = false;
        let started = std::time::Instant::now();
        while started.elapsed() < Duration::from_secs(5) {
            if !node_b
                .snapshot()
                .peers
                .get(&peer_a)
                .map(|p| p.connected)
                .unwrap_or(false)
            {
                disconnected = true;
                break;
            }
            std::thread::sleep(Duration::from_millis(25));
        }

        node_b.stop();
        node_a.stop();
        assert!(disconnected, "peer harus berubah menjadi tidak terhubung");
    }

    #[test]
    fn approve_unknown_file_offer_errors() {
        let node = spawn(Keypair::generate_ed25519(), None, "Test Device".into()).expect("spawn");
        node.wait_listen_addr(Duration::from_secs(5));

        let approve = node.approve_file_offer("transfer-tidak-ada");
        let reject = node.reject_file_offer("transfer-tidak-ada");

        node.stop();
        assert!(matches!(approve, Err(DropleError::NotFound)));
        assert!(matches!(reject, Err(DropleError::NotFound)));
    }

    #[test]
    fn file_transfer_over_wire() {
        let dir = tempfile::tempdir().expect("tempdir");
        let recv_dir = dir.path().join("recv");
        std::fs::create_dir_all(&recv_dir).expect("recv dir");
        let db_path = dir.path().join("receiver.db");
        {
            let conn = Connection::open(&db_path).expect("db");
            db::init_schema(&conn).expect("schema");
            db::set_setting(&conn, RECEIVE_DIR_SETTING, &recv_dir.to_string_lossy())
                .expect("setting");
        }

        let source = dir.path().join("hello.txt");
        let content = b"Hello from Drople file transfer!";
        std::fs::write(&source, content).expect("source");

        let node_a =
            spawn(Keypair::generate_ed25519(), None, "Test Device".into()).expect("spawn A");
        node_a.wait_listen_addr(Duration::from_secs(5));
        let node_b = spawn(
            Keypair::generate_ed25519(),
            Some(db_path.to_string_lossy().to_string()),
            "Receiver".into(),
        )
        .expect("spawn B");
        node_b.wait_listen_addr(Duration::from_secs(5));

        let addr_b = tcp_loopback_addr(&node_b).expect("B addr");
        node_a.dial_peer(node_b.local_peer_id(), &[addr_b]);

        let started = std::time::Instant::now();
        while started.elapsed() < Duration::from_secs(10) {
            if node_a
                .snapshot()
                .peers
                .get(node_b.local_peer_id())
                .map(|p| p.connected)
                .unwrap_or(false)
            {
                break;
            }
            std::thread::sleep(Duration::from_millis(50));
        }

        let _ = node_a.send_file(
            node_b.local_peer_id(),
            "transfer-test",
            &source.to_string_lossy(),
        );

        // Transfer harus menunggu persetujuan penerima.
        let mut approved = false;
        let started = std::time::Instant::now();
        while started.elapsed() < Duration::from_secs(10) {
            let offers = node_b.snapshot().pending_file_offers;
            if let Some(offer) = offers.get("transfer-test") {
                assert_eq!(offer.file_name, "hello.txt");
                assert!(node_b.approve_file_offer("transfer-test").is_ok());
                approved = true;
                break;
            }
            std::thread::sleep(Duration::from_millis(50));
        }
        assert!(approved, "penerima harus menerima penawaran file");

        let target = recv_dir.join("hello.txt");
        let mut ok = false;
        let started = std::time::Instant::now();
        while started.elapsed() < Duration::from_secs(15) {
            if std::fs::read(&target)
                .map(|d| d == content)
                .unwrap_or(false)
            {
                ok = true;
                break;
            }
            std::thread::sleep(Duration::from_millis(100));
        }

        node_a.stop();
        node_b.stop();
        assert!(ok, "file harus diterima dan isinya sama");
    }

    #[test]
    #[ignore = "butuh multicast mDNS aktif di jaringan lokal"]
    fn two_nodes_discover_via_mdns() {
        let node_a =
            spawn(Keypair::generate_ed25519(), None, "Test Device".into()).expect("spawn A");
        let node_b =
            spawn(Keypair::generate_ed25519(), None, "Test Device".into()).expect("spawn B");

        let peer_a = node_a.local_peer_id().to_string();
        let started = std::time::Instant::now();
        let mut discovered = false;
        while started.elapsed() < Duration::from_secs(15) {
            if node_b.snapshot().peers.contains_key(&peer_a) {
                discovered = true;
                break;
            }
            std::thread::sleep(Duration::from_millis(100));
        }

        node_b.stop();
        node_a.stop();
        assert!(discovered, "node B harus menemukan node A via mDNS");
    }

    #[test]
    fn two_nodes_tunnel_tcp_echo() {
        use std::io::{Read, Write};
        use std::net::TcpListener;

        let echo_listener = TcpListener::bind("127.0.0.1:0").expect("bind echo");
        let echo_port = echo_listener.local_addr().unwrap().port();
        std::thread::spawn(move || {
            for stream in echo_listener.incoming() {
                let Ok(mut conn) = stream else { break };
                let mut buf = [0u8; 64];
                if let Ok(n) = conn.read(&mut buf) {
                    let _ = conn.write_all(&buf[..n]);
                }
            }
        });

        let node_a = spawn(Keypair::generate_ed25519(), None, "Desktop".into()).expect("spawn A");
        let node_b = spawn(Keypair::generate_ed25519(), None, "Android".into()).expect("spawn B");
        node_a.wait_listen_addr(Duration::from_secs(3));
        node_b.wait_listen_addr(Duration::from_secs(3));

        let peer_a = node_a.local_peer_id().to_string();
        let peer_b = node_b.local_peer_id().to_string();
        let addrs_b = node_b.snapshot().listen_addrs;

        node_a.request_pairing(&peer_b, &addrs_b);
        let started = std::time::Instant::now();
        let mut paired = false;
        while started.elapsed() < Duration::from_secs(8) {
            if node_b.snapshot().pending_approvals.contains_key(&peer_a) {
                node_b.approve_peer(&peer_a);
            }
            if node_a
                .snapshot()
                .peers
                .get(&peer_b)
                .map(|p| p.paired)
                .unwrap_or(false)
                && node_b
                    .snapshot()
                    .peers
                    .get(&peer_a)
                    .map(|p| p.paired)
                    .unwrap_or(false)
            {
                paired = true;
                break;
            }
            std::thread::sleep(Duration::from_millis(50));
        }
        assert!(paired, "kedua node harus berhasil pairing");

        let err = node_a
            .start_adb_tunnel(&peer_b, echo_port)
            .expect_err("tunnel harus gagal saat mode target mati");
        assert!(
            err.to_string().contains("mode target ADB belum diaktifkan"),
            "pesan error harus menjelaskan mode target: {err}"
        );

        let dead_listener = TcpListener::bind("127.0.0.1:0").expect("bind dead");
        let dead_port = dead_listener.local_addr().unwrap().port();
        drop(dead_listener);
        node_b
            .set_adb_target(true, dead_port)
            .expect("set target dead");
        let err = node_a
            .start_adb_tunnel(&peer_b, dead_port)
            .expect_err("tunnel harus gagal saat port tidak listen");
        assert!(
            err.to_string().contains("tidak menerima koneksi ADB"),
            "pesan error harus menjelaskan port: {err}"
        );

        node_b.set_adb_target(true, echo_port).expect("set target");
        // target_port 0 = auto: host harus memakai port configured di target.
        let local_port = node_a
            .start_adb_tunnel(&peer_b, 0)
            .expect("start tunnel auto port");
        assert_eq!(
            node_a.adb_tunnel_status().remote_port,
            echo_port,
            "port hasil negosiasi harus port configured target"
        );

        let mut client =
            std::net::TcpStream::connect(("127.0.0.1", local_port)).expect("connect tunnel");
        client
            .set_read_timeout(Some(Duration::from_secs(5)))
            .unwrap();
        client.write_all(b"PING_ADB").expect("write");
        let mut resp = [0u8; 8];
        client.read_exact(&mut resp).expect("read");
        assert_eq!(&resp, b"PING_ADB");

        node_a.stop_adb_tunnel();
        node_b.stop();
        node_a.stop();
    }

    #[test]
    fn incoming_pairing_menunggu_persetujuan_tanpa_connecting() {
        let node_a = spawn(Keypair::generate_ed25519(), None, "Desktop".into()).expect("spawn A");
        let node_b = spawn(Keypair::generate_ed25519(), None, "Android".into()).expect("spawn B");
        node_a.wait_listen_addr(Duration::from_secs(3));
        node_b.wait_listen_addr(Duration::from_secs(3));

        let peer_a = node_a.local_peer_id().to_string();
        let peer_b = node_b.local_peer_id().to_string();
        let addrs_b = node_b.snapshot().listen_addrs;
        node_a.request_pairing(&peer_b, &addrs_b);

        let started = std::time::Instant::now();
        let mut received = false;
        while started.elapsed() < Duration::from_secs(8) {
            if node_b.snapshot().pending_approvals.contains_key(&peer_a) {
                received = true;
                break;
            }
            std::thread::sleep(Duration::from_millis(50));
        }
        assert!(received, "target harus menerima permintaan persetujuan");

        let snapshot_b = node_b.snapshot();
        let target_entry = snapshot_b
            .peers
            .get(&peer_a)
            .expect("entry peer A di target");
        assert!(
            !target_entry.connecting,
            "target tidak boleh berstatus connecting saat menunggu persetujuan"
        );
        let initiator_entry = node_a
            .snapshot()
            .peers
            .get(&peer_b)
            .cloned()
            .expect("entry peer B di inisiator");
        assert!(
            initiator_entry.connecting,
            "inisiator tetap berstatus connecting sampai dijawab"
        );

        node_a.disconnect_peer(&peer_b);
        let started = std::time::Instant::now();
        let mut cleared = false;
        while started.elapsed() < Duration::from_secs(8) {
            let snapshot_b = node_b.snapshot();
            let pending_gone = !snapshot_b.pending_approvals.contains_key(&peer_a);
            let state_clean = snapshot_b
                .peers
                .get(&peer_a)
                .map(|entry| !entry.connecting && !entry.paired)
                .unwrap_or(true);
            if pending_gone && state_clean {
                cleared = true;
                break;
            }
            std::thread::sleep(Duration::from_millis(50));
        }
        assert!(
            cleared,
            "pembatalan harus membersihkan pending approval dan status connecting target"
        );

        node_b.stop();
        node_a.stop();
    }

    #[test]
    fn graceful_stop_menghapus_peer_di_perangkat_lain() {
        let node_a = spawn(Keypair::generate_ed25519(), None, "Desktop".into()).expect("spawn A");
        let node_b = spawn(Keypair::generate_ed25519(), None, "Android".into()).expect("spawn B");
        node_a.wait_listen_addr(Duration::from_secs(3));
        node_b.wait_listen_addr(Duration::from_secs(3));

        let peer_a = node_a.local_peer_id().to_string();
        let peer_b = node_b.local_peer_id().to_string();
        let addrs_b = node_b.snapshot().listen_addrs;
        node_a.request_pairing(&peer_b, &addrs_b);

        let started = std::time::Instant::now();
        let mut paired = false;
        while started.elapsed() < Duration::from_secs(8) {
            if node_b.snapshot().pending_approvals.contains_key(&peer_a) {
                node_b.approve_peer(&peer_a);
            }
            let both_paired = node_a
                .snapshot()
                .peers
                .get(&peer_b)
                .map(|p| p.paired && p.connected)
                .unwrap_or(false)
                && node_b
                    .snapshot()
                    .peers
                    .get(&peer_a)
                    .map(|p| p.paired && p.connected)
                    .unwrap_or(false);
            if both_paired {
                paired = true;
                break;
            }
            std::thread::sleep(Duration::from_millis(50));
        }
        assert!(paired, "kedua node harus terhubung sebelum shutdown");

        let stop_started = std::time::Instant::now();
        node_b.stop();
        assert!(
            stop_started.elapsed() < Duration::from_secs(3),
            "stop harus selesai dalam batas waktu wajar"
        );

        let started = std::time::Instant::now();
        let mut removed = false;
        while started.elapsed() < Duration::from_secs(4) {
            if !node_a.snapshot().peers.contains_key(&peer_b) {
                removed = true;
                break;
            }
            std::thread::sleep(Duration::from_millis(50));
        }
        assert!(
            removed,
            "peer yang menutup aplikasi harus langsung hilang dari daftar perangkat lain"
        );
        node_a.stop();
    }

    fn test_peer(id: &str, name: &str) -> PeerEntry {
        PeerEntry {
            id: id.to_string(),
            name: name.to_string(),
            code: pairing::short_code(id),
            ..Default::default()
        }
    }

    #[test]
    fn dedupe_merges_entries_with_same_fingerprint() {
        let mut peers = BTreeMap::new();
        let mut old = test_peer("peer-a", "Lama");
        old.fingerprint = "ABCD-EF01".into();
        old.addresses = vec!["/ip4/10.0.0.2/tcp/1".into()];
        old.last_seen = 10;
        let mut new = test_peer("peer-b", "Budi · Samsung Galaxy A52");
        new.fingerprint = "ABCD-EF01".into();
        new.addresses = vec!["/ip4/10.0.0.2/tcp/2".into()];
        new.connected = true;
        new.verified = true;
        new.last_seen = 20;
        peers.insert(old.id.clone(), old);
        peers.insert(new.id.clone(), new);

        let removed = dedupe_peers(&mut peers);

        assert_eq!(peers.len(), 1);
        assert_eq!(removed, vec!["peer-a".to_string()]);
        let kept = peers.get("peer-b").expect("keeper");
        assert!(kept.connected);
        assert!(kept.verified);
        assert_eq!(kept.addresses.len(), 2);
    }

    #[test]
    fn dedupe_merges_stale_identity_with_related_name() {
        let now = now_millis();
        let mut peers = BTreeMap::new();
        let mut stale = test_peer("old-identity", "Budi · Samsung Galaxy A52");
        stale.fingerprint = "OLD1-OLD2".into();
        stale.platform = "android".into();
        stale.verified = false;
        stale.last_seen = now - 60_000;

        let mut live = test_peer("new-identity", "Samsung Galaxy A52");
        live.fingerprint = "NEW1-NEW2".into();
        live.platform = "android".into();
        live.verified = true;
        live.addresses = vec!["/ip4/10.0.0.2/tcp/3".into()];
        live.last_seen = now;

        peers.insert(stale.id.clone(), stale);
        peers.insert(live.id.clone(), live);

        let removed = dedupe_peers(&mut peers);

        assert_eq!(peers.len(), 1);
        assert_eq!(removed, vec!["old-identity".to_string()]);
        let kept = peers.get("new-identity").expect("keeper");
        assert_eq!(kept.name, "Budi · Samsung Galaxy A52");
        assert!(kept.verified);
        assert!(kept.addresses.contains(&"/ip4/10.0.0.2/tcp/3".to_string()));
    }

    #[test]
    fn dedupe_merges_stale_identity_when_fingerprints_are_empty() {
        let now = now_millis();
        let mut peers = BTreeMap::new();
        let mut stale = test_peer("old-identity", "Budi · Samsung Galaxy A52");
        stale.platform = "android".into();
        stale.verified = false;
        stale.last_seen = now - 60_000;

        let mut live = test_peer("new-identity", "Samsung Galaxy A52");
        live.platform = "android".into();
        live.verified = true;
        live.addresses = vec!["/ip4/10.0.0.2/tcp/3".into()];
        live.last_seen = now;

        peers.insert(stale.id.clone(), stale);
        peers.insert(live.id.clone(), live);

        let removed = dedupe_peers(&mut peers);

        assert_eq!(peers.len(), 1);
        assert_eq!(removed, vec!["old-identity".to_string()]);
        let kept = peers.get("new-identity").expect("keeper");
        assert_eq!(kept.name, "Budi · Samsung Galaxy A52");
        assert!(kept.verified);
    }

    #[test]
    fn dedupe_does_not_remove_connected_or_unrelated_peers() {
        let mut peers = BTreeMap::new();
        let mut a = test_peer("peer-a", "Samsung Galaxy A52");
        a.fingerprint = "SAME".into();
        a.connected = true;
        a.verified = true;
        let mut b = test_peer("peer-b", "Samsung Galaxy A52");
        b.fingerprint = "SAME".into();
        b.connected = true;
        b.verified = true;
        let mut other = test_peer("peer-c", "Pixel 7");
        other.fingerprint = "OTHER".into();
        other.verified = true;
        other.addresses = vec!["/ip4/10.0.0.3/tcp/1".into()];
        peers.insert(a.id.clone(), a);
        peers.insert(b.id.clone(), b);
        peers.insert(other.id.clone(), other);

        let removed = dedupe_peers(&mut peers);

        assert!(removed.is_empty());
        assert_eq!(peers.len(), 3);
    }

    #[test]
    fn reconnect_delay_is_bounded() {
        assert_eq!(reconnect_delay(0), REDIAL_BASE_DELAY);
        assert_eq!(reconnect_delay(1), Duration::from_secs(4));
        assert_eq!(reconnect_delay(99), REDIAL_MAX_DELAY);
    }
}
