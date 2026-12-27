mod beacon;
mod discovery;
pub mod identity;
pub mod node;
pub mod pairing;
pub mod wire;

use std::collections::BTreeMap;
use std::sync::{Mutex, MutexGuard, OnceLock};

use crate::db;
use crate::error::{DropleError, Result};
use crate::with_engine;
use node::NodeHandle;

static NETWORK: OnceLock<Mutex<Option<NodeHandle>>> = OnceLock::new();

pub const DEVICE_NAME_SETTING: &str = "device_name";

fn slot() -> &'static Mutex<Option<NodeHandle>> {
    NETWORK.get_or_init(|| Mutex::new(None))
}

fn lock() -> Result<MutexGuard<'static, Option<NodeHandle>>> {
    slot()
        .lock()
        .map_err(|_| DropleError::Internal("network lock poisoned".into()))
}

pub fn is_running() -> bool {
    matches!(slot().lock(), Ok(guard) if guard.is_some())
}

pub fn start() -> Result<()> {
    if is_running() {
        return Ok(());
    }

    // Transfer hanya hidup selama proses berjalan. Baris yang masih
    // pending/active dari sesi sebelumnya tidak mungkin dilanjutkan lagi.
    let _ = with_engine(|e| db::fail_stale_file_transfers(&e.conn));

    let keypair = identity::load_or_create()?;
    let db_path = with_engine(|e| Ok(e.path.clone()))?;
    let device_name = with_engine(|e| db::get_setting(&e.conn, DEVICE_NAME_SETTING))?
        .filter(|n| !n.trim().is_empty())
        .unwrap_or_else(|| "Perangkat Drople".to_string());
    let handle = node::spawn(keypair, Some(db_path), device_name)?;
    handle.wait_listen_addr(std::time::Duration::from_secs(3));

    let mut guard = lock()?;
    *guard = Some(handle);
    Ok(())
}

pub fn stop() {
    stop_internal(false);
}

/// Menghentikan jaringan sambil memberi tahu peer agar langsung offline.
/// Dipakai saat aplikasi desktop benar-benar ditutup.
pub fn stop_graceful() {
    stop_internal(true);
}

fn stop_internal(notify_peers: bool) {
    let was_running = is_running();
    if let Ok(mut guard) = slot().lock() {
        if let Some(handle) = guard.take() {
            if notify_peers {
                handle.stop();
            } else {
                handle.stop_quiet();
            }
        }
    }
    if was_running {
        let _ = with_engine(|e| db::fail_stale_file_transfers(&e.conn));
    }
}

fn handle_with<T>(f: impl FnOnce(&NodeHandle) -> Result<T>) -> Result<T> {
    let guard = lock()?;
    match guard.as_ref() {
        Some(handle) => f(handle),
        None => Err(DropleError::NotConnected),
    }
}

pub fn local_peer_id() -> Result<String> {
    handle_with(|h| Ok(h.local_peer_id().to_string()))
}

pub fn local_fingerprint() -> Result<String> {
    handle_with(|h| Ok(h.snapshot().local_fingerprint))
}

pub fn local_short_code() -> Result<String> {
    handle_with(|h| Ok(h.snapshot().local_code))
}

/// Menyimpan nama perangkat yang akan terlihat oleh peer lain.
pub fn set_device_name(name: &str) -> Result<()> {
    let name = name.trim();
    if name.is_empty() {
        return Err(DropleError::InvalidInput("nama perangkat kosong".into()));
    }
    let name: String = name.chars().take(48).collect();
    with_engine(|e| db::set_setting(&e.conn, DEVICE_NAME_SETTING, &name))
}

pub fn peers_json() -> Result<String> {
    guard_snapshot_peers()
}

/// Hanya tampilkan perangkat Drople terverifikasi yang masih terhubung atau
/// baru terlihat; entri lama dari DB / peer libp2p lain tidak ikut tampil.
const PEER_VISIBLE_WINDOW_MS: i64 = 10 * 60 * 1000;

fn guard_snapshot_peers() -> Result<String> {
    let guard = lock()?;
    let now = db::now_millis();
    let peers = match guard.as_ref() {
        Some(handle) => {
            let snapshot = handle.snapshot();
            let local_id = snapshot.local_peer_id;
            let mut peers: BTreeMap<String, node::PeerEntry> = snapshot
                .peers
                .into_iter()
                .filter(|(id, p)| {
                    id != &local_id
                        && p.verified
                        && (p.connected
                            || p.paired
                            || p.connecting
                            || now.saturating_sub(p.last_seen) <= PEER_VISIBLE_WINDOW_MS)
                })
                .collect();
            node::dedupe_peers(&mut peers);
            peers.into_values().collect::<Vec<_>>()
        }
        None => Vec::new(),
    };
    Ok(serde_json::to_string(&peers)?)
}

pub fn pending_approvals_json() -> Result<String> {
    let guard = lock()?;
    let requests = match guard.as_ref() {
        Some(handle) => {
            let state = handle.snapshot();
            state
                .pending_approvals
                .into_keys()
                .map(|id| {
                    let name = state
                        .peers
                        .get(&id)
                        .map(|peer| peer.name.clone())
                        .unwrap_or_default();
                    serde_json::json!({"id": id, "name": name})
                })
                .collect::<Vec<_>>()
        }
        None => Vec::new(),
    };
    Ok(serde_json::to_string(&requests)?)
}

pub fn pending_file_offers_json() -> Result<String> {
    let guard = lock()?;
    let offers = match guard.as_ref() {
        Some(handle) => handle
            .snapshot()
            .pending_file_offers
            .into_values()
            .collect::<Vec<_>>(),
        None => Vec::new(),
    };
    Ok(serde_json::to_string(&offers)?)
}

pub fn approve_file_offer(transfer_id: &str) -> Result<()> {
    handle_with(|handle| handle.approve_file_offer(transfer_id))
}

pub fn reject_file_offer(transfer_id: &str) -> Result<()> {
    handle_with(|handle| handle.reject_file_offer(transfer_id))
}

pub fn cancel_transfer(transfer_id: &str) -> Result<()> {
    if !is_running() {
        return Err(DropleError::NotConnected);
    }
    handle_with(|handle| {
        handle.cancel_transfer(transfer_id);
        Ok(())
    })
}

/// Menghubungkan langsung ke alamat multiaddr (mode diagnostik wireless).
pub fn dial_addr(addr: &str) -> Result<()> {
    let addr = addr.trim();
    if addr.is_empty() {
        return Err(DropleError::InvalidInput("alamat kosong".into()));
    }
    addr.parse::<libp2p::Multiaddr>()
        .map_err(|e| DropleError::InvalidInput(format!("alamat tidak valid: {e}")))?;
    handle_with(|handle| {
        handle.dial_addr(addr);
        Ok(())
    })
}

/// Ringkasan diagnostik koneksi untuk panel Wireless Debugging.
pub fn diagnostics_json() -> Result<String> {
    let guard = lock()?;
    let value = match guard.as_ref() {
        Some(handle) => {
            let state = handle.snapshot();
            let peers: Vec<_> = state.peers.values().cloned().collect();
            serde_json::json!({
                "running": true,
                "peer_id": state.local_peer_id,
                "code": state.local_code,
                "fingerprint": state.local_fingerprint,
                "listen_addrs": state.listen_addrs,
                "peers": peers,
            })
        }
        None => serde_json::json!({
            "running": false,
            "peer_id": "",
            "code": "",
            "fingerprint": "",
            "listen_addrs": [],
            "peers": [],
        }),
    };
    Ok(value.to_string())
}

pub fn pairing_notifications_json() -> Result<String> {
    handle_with(|handle| {
        let notifications = handle
            .take_pairing_notifications()
            .into_iter()
            .map(|(peer_id, accepted)| {
                serde_json::json!({
                    "peer_id": peer_id,
                    "accepted": accepted,
                })
            })
            .collect::<Vec<_>>();
        Ok(serde_json::to_string(&notifications)?)
    })
}

pub fn approve_peer(peer_id: &str) -> Result<()> {
    handle_with(|handle| {
        handle.approve_peer(peer_id);
        Ok(())
    })
}

pub fn reject_peer(peer_id: &str) -> Result<()> {
    handle_with(|handle| {
        handle.reject_peer(peer_id);
        Ok(())
    })
}

pub fn disconnect_peer(peer_id: &str) -> Result<()> {
    handle_with(|handle| {
        handle.disconnect_peer(peer_id);
        Ok(())
    })
}

/// Mengembalikan payload pairing lengkap `DRO1:<base64>` untuk perangkat ini.
pub fn pairing_start() -> Result<String> {
    handle_with(|handle| {
        let state = handle.snapshot();
        Ok(pairing::new_code(
            state.local_peer_id,
            state.listen_addrs,
            state.local_fingerprint,
        ))
    })
}

pub fn pairing_connect(code: &str) -> Result<()> {
    let trimmed = code.trim();
    let normalized = pairing::normalize_short(trimmed);

    // Kode pendek (QR 6 karakter) atau kode panjang DRO1:<base64>.
    if !normalized.is_empty() && normalized.len() <= 10 {
        return connect_short_code(&normalized);
    }

    let payload = pairing::decode(trimmed)?;
    with_engine(|e| {
        db::upsert_peer(
            &e.conn,
            &payload.peer_id,
            "",
            &payload.peer_id,
            &payload.fingerprint,
        )
    })?;
    handle_with(|handle| {
        handle.request_pairing(&payload.peer_id, &payload.addrs);
        Ok(())
    })
}

fn connect_short_code(code: &str) -> Result<()> {
    let targets: Vec<(String, Vec<String>, String)> = handle_with(|handle| {
        let state = handle.snapshot();
        Ok(state
            .peers
            .into_values()
            .filter(|peer| peer.code.eq_ignore_ascii_case(code))
            .map(|peer| (peer.id, peer.addresses, peer.fingerprint))
            .collect())
    })?;

    if targets.is_empty() {
        return Err(DropleError::PairingNotFound);
    }

    for (peer_id, addrs, fingerprint) in &targets {
        with_engine(|e| db::upsert_peer(&e.conn, peer_id, "", peer_id, fingerprint))?;
        handle_with(|handle| {
            handle.request_pairing(peer_id, addrs);
            Ok(())
        })?;
    }
    Ok(())
}

pub fn add_relay(addr: &str) -> Result<()> {
    handle_with(|handle| {
        handle.add_relay(addr);
        Ok(())
    })
}

/// Meminta sinkronisasi catatan dengan peer tertentu.
pub fn sync_with_peer(_peer_id: &str) -> Result<()> {
    Err(DropleError::InvalidInput(
        "sinkronisasi catatan antar perangkat dinonaktifkan".into(),
    ))
}

/// Menjadwalkan pengiriman file ke peer melalui node P2P.
pub fn send_file(peer_id: &str, transfer_id: &str, file_path: &str) -> Result<()> {
    if !is_running() {
        return Err(DropleError::NotConnected);
    }
    handle_with(|handle| handle.send_file(peer_id, transfer_id, file_path))
}

/// Menentukan folder tujuan penerimaan file.
pub fn set_receive_dir(path: &str) -> Result<()> {
    let path = path.trim();
    if path.is_empty() {
        return Err(DropleError::InvalidInput("folder tujuan kosong".into()));
    }
    std::fs::create_dir_all(path)
        .map_err(|e| DropleError::Internal(format!("gagal membuat folder tujuan: {e}")))?;
    with_engine(|e| db::set_setting(&e.conn, node::RECEIVE_DIR_SETTING, path))
}

/// Mengaktifkan/mematikan mode target ADB Wireless Debugging di perangkat ini.
pub fn set_adb_target(enabled: bool, port: u16) -> Result<()> {
    handle_with(|handle| handle.set_adb_target(enabled, port))
}

/// Membuka TCP listener lokal di desktop dan meneruskannya ke port ADB peer via P2P.
pub fn start_adb_tunnel(peer_id: &str, target_port: u16) -> Result<u16> {
    handle_with(|handle| handle.start_adb_tunnel(peer_id, target_port))
}

/// Menutup tunnel ADB P2P aktif.
pub fn stop_adb_tunnel() -> Result<()> {
    handle_with(|handle| {
        handle.stop_adb_tunnel();
        Ok(())
    })
}

/// Mengembalikan status tunnel ADB P2P dalam format JSON.
pub fn adb_tunnel_status_json() -> Result<String> {
    let status = handle_with(|handle| Ok(handle.adb_tunnel_status()))?;
    Ok(serde_json::to_string(&status)?)
}

/// Mendeteksi port Wireless Debugging Android (`_adb-tls-connect._tcp.local.`) di perangkat lokal.
pub fn detect_local_adb_port() -> Result<u16> {
    Ok(node::detect_local_adb_port()?.unwrap_or(0))
}
