pub mod jellyfin;
pub mod plex;
pub mod subsonic;
pub mod youtube_music;

use async_trait::async_trait;
use serde_json::Value;

use crate::models::{BackendKind, BackendRecord, ExternalMediaItem};

#[derive(Debug, thiserror::Error)]
pub enum AdapterError {
    #[error("backend request failed: {0}")]
    Http(#[from] reqwest::Error),
    #[error("backend returned an invalid response")]
    InvalidResponse,
    #[error("backend authentication failed")]
    Authentication,
    #[error("this backend does not support that operation")]
    Unsupported,
    #[error("{0}")]
    Message(String),
}

#[derive(Clone, Debug)]
pub struct StreamTarget {
    pub url: String,
    pub headers: Vec<(String, String)>,
}

#[derive(Clone, Debug, Default)]
pub struct AdapterSearch {
    pub songs: Vec<ExternalMediaItem>,
    pub albums: Vec<ExternalMediaItem>,
    pub artists: Vec<ExternalMediaItem>,
}

#[async_trait]
pub trait BackendAdapter: Send + Sync {
    fn capabilities(&self) -> Vec<String>;

    async fn search(
        &self,
        http: &reqwest::Client,
        backend: &BackendRecord,
        query: &str,
        limit: i64,
    ) -> Result<AdapterSearch, AdapterError>;

    async fn library(
        &self,
        http: &reqwest::Client,
        backend: &BackendRecord,
        kind: &str,
        limit: i64,
        offset: i64,
    ) -> Result<Vec<ExternalMediaItem>, AdapterError>;

    async fn album_tracks(
        &self,
        http: &reqwest::Client,
        backend: &BackendRecord,
        album_id: &str,
    ) -> Result<Vec<ExternalMediaItem>, AdapterError>;

    async fn stream_target(
        &self,
        http: &reqwest::Client,
        backend: &BackendRecord,
        item_id: &str,
        metadata: &Value,
    ) -> Result<StreamTarget, AdapterError>;

    async fn artwork_target(
        &self,
        http: &reqwest::Client,
        backend: &BackendRecord,
        artwork_url: &str,
    ) -> Result<StreamTarget, AdapterError>;

    async fn create_playlist(
        &self,
        _http: &reqwest::Client,
        _backend: &BackendRecord,
        _name: &str,
        _song_ids: &[String],
    ) -> Result<String, AdapterError> {
        Err(AdapterError::Unsupported)
    }

    async fn add_playlist_items(
        &self,
        _http: &reqwest::Client,
        _backend: &BackendRecord,
        _playlist_id: &str,
        _song_ids: &[String],
    ) -> Result<(), AdapterError> {
        Err(AdapterError::Unsupported)
    }

    async fn remove_playlist_items(
        &self,
        _http: &reqwest::Client,
        _backend: &BackendRecord,
        _playlist_id: &str,
        _song_ids: &[String],
    ) -> Result<(), AdapterError> {
        Err(AdapterError::Unsupported)
    }
}

pub fn require_same_origin(backend: &BackendRecord, url: &str) -> Result<(), AdapterError> {
    let backend_url = reqwest::Url::parse(&backend.backend.base_url)
        .map_err(|_| AdapterError::InvalidResponse)?;
    let target = reqwest::Url::parse(url).map_err(|_| AdapterError::InvalidResponse)?;
    if backend_url.scheme() == target.scheme()
        && backend_url.host_str() == target.host_str()
        && backend_url.port_or_known_default() == target.port_or_known_default()
    {
        Ok(())
    } else {
        Err(AdapterError::Message(
            "artwork URL does not belong to the configured backend".into(),
        ))
    }
}

pub fn adapter_for(kind: BackendKind) -> Box<dyn BackendAdapter> {
    match kind {
        BackendKind::Subsonic => Box::new(subsonic::SubsonicAdapter),
        BackendKind::Jellyfin => Box::new(jellyfin::JellyfinAdapter),
        BackendKind::Plex => Box::new(plex::PlexAdapter),
        BackendKind::YoutubeMusic => Box::new(youtube_music::YouTubeMusicAdapter),
    }
}

#[cfg(test)]
mod tests {
    use super::require_same_origin;
    use crate::models::{Backend, BackendKind, BackendRecord};

    #[test]
    fn same_origin_includes_scheme_host_and_port() {
        let backend = BackendRecord {
            backend: Backend {
                id: uuid::Uuid::new_v4(),
                name: "test".into(),
                kind: BackendKind::Subsonic,
                base_url: "https://media.example:8443".into(),
                username: None,
                enabled: true,
                capabilities: vec![],
                created_at: chrono::Utc::now(),
                updated_at: chrono::Utc::now(),
            },
            secret: None,
        };
        assert!(require_same_origin(&backend, "https://media.example:8443/art").is_ok());
        assert!(require_same_origin(&backend, "https://media.example/art").is_err());
        assert!(require_same_origin(&backend, "https://other.example:8443/art").is_err());
        assert!(require_same_origin(&backend, "http://media.example:8443/art").is_err());
    }
}
