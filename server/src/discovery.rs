use serde::{Deserialize, Serialize};
use sqlx::Row;
use tokio::net::UdpSocket;

use crate::state::AppState;

pub const DISCOVERY_REQUEST: &[u8] = b"DOUDOU_DISCOVER_V1";

#[derive(Clone, Debug, Serialize, Deserialize, PartialEq, Eq)]
pub struct DiscoveryResponse {
    pub name: String,
    pub server_version: String,
    pub api_version: String,
    pub port: u16,
}

pub fn response_bytes(server_version: &str, api_version: &str, port: u16) -> Vec<u8> {
    serde_json::to_vec(&DiscoveryResponse {
        name: "Doudou server".into(),
        server_version: server_version.into(),
        api_version: api_version.into(),
        port,
    })
    .unwrap_or_default()
}

pub fn parse_response(bytes: &[u8]) -> Option<DiscoveryResponse> {
    serde_json::from_slice(bytes).ok()
}

async fn authentication_configured(state: &AppState) -> bool {
    crate::dbx!(&state.pool, "select count(*) as count from users", (sql, db) => async move {
        sqlx::query(sql)
            .fetch_one(db)
            .await
            .map(|row| row.get::<i64, _>("count") > 0)
    })
    .unwrap_or(false)
}

pub async fn serve(state: AppState) -> anyhow::Result<()> {
    let socket = UdpSocket::bind(("0.0.0.0", state.config.discovery_port)).await?;
    let mut buf = [0_u8; 512];
    loop {
        let (len, peer) = socket.recv_from(&mut buf).await?;
        if &buf[..len] != DISCOVERY_REQUEST || !authentication_configured(&state).await {
            continue;
        }
        let payload = response_bytes(
            &state.config.server_version,
            &state.config.api_version,
            state.config.listen_addr.port(),
        );
        if let Err(err) = socket.send_to(&payload, peer).await {
            tracing::warn!(error = %err, %peer, "failed to answer LAN discovery request");
        }
    }
}

#[cfg(test)]
mod tests {
    use super::{parse_response, response_bytes, DISCOVERY_REQUEST};

    #[test]
    fn discovery_payload_round_trips() {
        let bytes = response_bytes("24.1.0", "1.0.0", 8461);
        let parsed = parse_response(&bytes).unwrap();
        assert_eq!(parsed.server_version, "24.1.0");
        assert_eq!(parsed.api_version, "1.0.0");
        assert_eq!(parsed.port, 8461);
        assert_eq!(DISCOVERY_REQUEST, b"DOUDOU_DISCOVER_V1");
    }

    #[test]
    fn discovery_parser_rejects_other_udp_noise() {
        assert!(parse_response(b"not json").is_none());
        assert!(parse_response(br#"{"name":"other"}"#).is_none());
    }
}
