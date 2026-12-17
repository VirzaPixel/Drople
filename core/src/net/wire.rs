use serde::{Deserialize, Serialize};

use crate::sync::protocol::NoteDelta;

/// Pesan aplikasi yang dipertukarkan antar-peer melalui protokol `/drople/wire/1`.
#[derive(Debug, Clone, Serialize, Deserialize)]
pub enum WireMessage {
    PairingRequest,
    PairingResult {
        accepted: bool,
    },
    Sync {
        deltas: Vec<NoteDelta>,
    },
    FileOffer {
        transfer_id: String,
        file_name: String,
        file_size: i64,
        file_hash: String,
    },
    FileChunk {
        transfer_id: String,
        index: u32,
        total: u32,
        chunk_hash: String,
        data: String,
    },
    FileDone {
        transfer_id: String,
    },
    FileCancel {
        transfer_id: String,
    },
    DisconnectNotice,
    AdbProbe {
        port: u16,
    },
    AdbProbeResult {
        ready: bool,
        port: u16,
        message: String,
    },
    AdbTargetInfo {
        enabled: bool,
        port: u16,
    },
    TunnelOpen {
        tunnel_id: String,
        target_port: u16,
    },
    TunnelData {
        tunnel_id: String,
        seq: u64,
        data: String,
    },
    TunnelClose {
        tunnel_id: String,
        seq: u64,
    },
    Ack {
        ok: bool,
        message: String,
    },
}

impl WireMessage {
    pub fn ack(message: impl Into<String>) -> Self {
        WireMessage::Ack {
            ok: true,
            message: message.into(),
        }
    }

    pub fn nack(message: impl Into<String>) -> Self {
        WireMessage::Ack {
            ok: false,
            message: message.into(),
        }
    }
}
