//! Beacon nama perangkat lewat mDNS TXT.
//!
//! libp2p mDNS hanya membawa alamat/transport. Modul ini mendaftarkan
//! service `_drople._udp.local.` dengan properti TXT `peer_id` dan `name`
//! supaya nama perangkat asli sudah diketahui sebelum koneksi/identify.

use std::thread::JoinHandle;

use mdns_sd::{ServiceDaemon, ServiceEvent, ServiceInfo};

const SERVICE_TYPE: &str = "_drople._udp.local.";
const TXT_PEER_ID: &str = "peer_id";
const TXT_NAME: &str = "name";

pub struct NameBeacon {
    daemon: Option<ServiceDaemon>,
    listener: Option<JoinHandle<()>>,
}

impl NameBeacon {
    pub fn stop(&mut self) {
        if let Some(daemon) = self.daemon.take() {
            // Minta daemon berhenti; abaikan error agar shutdown jaringan
            // tidak pernah panik.
            let status = daemon.shutdown();
            if let Ok(status) = status {
                let _ = status.recv_timeout(std::time::Duration::from_secs(2));
            }
        }
        if let Some(listener) = self.listener.take() {
            let _ = listener.join();
        }
    }
}

impl Drop for NameBeacon {
    fn drop(&mut self) {
        self.stop();
    }
}

/// Mendaftarkan nama perangkat dan mendengarkan nama peer lain.
///
/// `on_name(peer_id, name)` dipanggil untuk setiap layanan lain yang
/// ter-resolve. Semua kegagalan mDNS hanya dicatat dan tidak menghentikan
/// node; fungsi ini mengembalikan `None` bila beacon tidak bisa dijalankan.
pub fn start<F>(local_peer_id: &str, device_name: &str, on_name: F) -> Option<NameBeacon>
where
    F: Fn(String, String) + Send + 'static,
{
    let daemon = match ServiceDaemon::new() {
        Ok(daemon) => daemon,
        Err(e) => {
            eprintln!("drople: mDNS nama tidak aktif: {e}");
            return None;
        }
    };

    let host_label = format!(
        "drople-{}",
        &local_peer_id[..local_peer_id.len().min(8)]
    );
    let host_name = format!("{host_label}.local.");
    let properties = [
        (TXT_PEER_ID, local_peer_id),
        (TXT_NAME, device_name),
    ];

    let service_info = match ServiceInfo::new(
        SERVICE_TYPE,
        local_peer_id,
        &host_name,
        "",
        0,
        &properties[..],
    ) {
        Ok(info) => info.enable_addr_auto(),
        Err(e) => {
            eprintln!("drople: gagal menyiapkan beacon mDNS: {e}");
            let _ = daemon.shutdown();
            return None;
        }
    };

    if let Err(e) = daemon.register(service_info) {
        eprintln!("drople: gagal mendaftarkan beacon mDNS: {e}");
        let _ = daemon.shutdown();
        return None;
    }

    let receiver = match daemon.browse(SERVICE_TYPE) {
        Ok(receiver) => receiver,
        Err(e) => {
            eprintln!("drople: gagal browse beacon mDNS: {e}");
            let _ = daemon.shutdown();
            return None;
        }
    };

    let local = local_peer_id.to_string();
    let listener = std::thread::Builder::new()
        .name("drople-mdns-names".into())
        .spawn(move || {
            while let Ok(event) = receiver.recv() {
                let ServiceEvent::ServiceResolved(info) = event else {
                    continue;
                };
                let Some(peer_id) = info.get_property_val_str(TXT_PEER_ID) else {
                    continue;
                };
                if peer_id == local {
                    continue;
                }
                let Some(name) = info.get_property_val_str(TXT_NAME) else {
                    continue;
                };
                let name = name.trim();
                if name.is_empty() {
                    continue;
                }
                on_name(peer_id.to_string(), name.chars().take(48).collect());
            }
        });

    match listener {
        Ok(listener) => Some(NameBeacon {
            daemon: Some(daemon),
            listener: Some(listener),
        }),
        Err(e) => {
            eprintln!("drople: gagal spawn listener mDNS: {e}");
            let _ = daemon.shutdown();
            None
        }
    }
}
