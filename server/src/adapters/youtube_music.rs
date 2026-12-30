use async_trait::async_trait;
use serde_json::Value;

use super::{AdapterError, AdapterSearch, BackendAdapter, StreamTarget};
use crate::models::{BackendRecord, ExternalMediaItem};

pub struct YouTubeMusicAdapter;

#[async_trait]
impl BackendAdapter for YouTubeMusicAdapter {
    fn capabilities(&self) -> Vec<String> {
        vec![
            "catalog.client_direct".into(),
            "media.client_side_extraction".into(),
        ]
    }

    async fn search(
        &self,
        _http: &reqwest::Client,
        _backend: &BackendRecord,
        _query: &str,
        _limit: i64,
    ) -> Result<AdapterSearch, AdapterError> {
        Ok(AdapterSearch::default())
    }

    async fn library(
        &self,
        _http: &reqwest::Client,
        _backend: &BackendRecord,
        _kind: &str,
        _limit: i64,
        _offset: i64,
    ) -> Result<Vec<ExternalMediaItem>, AdapterError> {
        Ok(Vec::new())
    }

    async fn album_tracks(
        &self,
        _http: &reqwest::Client,
        _backend: &BackendRecord,
        _album_id: &str,
    ) -> Result<Vec<ExternalMediaItem>, AdapterError> {
        Err(AdapterError::Unsupported)
    }

    async fn stream_target(
        &self,
        _http: &reqwest::Client,
        _backend: &BackendRecord,
        _item_id: &str,
        _metadata: &Value,
    ) -> Result<StreamTarget, AdapterError> {
        Err(AdapterError::Unsupported)
    }

    async fn artwork_target(
        &self,
        _http: &reqwest::Client,
        _backend: &BackendRecord,
        artwork_url: &str,
    ) -> Result<StreamTarget, AdapterError> {
        let url = reqwest::Url::parse(artwork_url).map_err(|_| AdapterError::InvalidResponse)?;
        let allowed = url.host_str().is_some_and(|host| {
            host == "i.ytimg.com"
                || host.ends_with(".ytimg.com")
                || host.ends_with(".ggpht.com")
                || host == "lh3.googleusercontent.com"
        });
        if !allowed {
            return Err(AdapterError::Message(
                "artwork URL is not a recognized YouTube image host".into(),
            ));
        }
        Ok(StreamTarget {
            url: artwork_url.to_string(),
            headers: Vec::new(),
        })
    }
}

#[cfg(test)]
mod tests {
    use super::YouTubeMusicAdapter;
    use crate::adapters::BackendAdapter;
    use crate::models::{Backend, BackendKind, BackendRecord};

    fn backend() -> BackendRecord {
        BackendRecord {
            backend: Backend {
                id: uuid::Uuid::new_v4(),
                name: "test".into(),
                kind: BackendKind::YoutubeMusic,
                base_url: String::new(),
                username: None,
                enabled: true,
                capabilities: vec![],
                created_at: chrono::Utc::now(),
                updated_at: chrono::Utc::now(),
            },
            secret: None,
        }
    }

    #[tokio::test]
    async fn artwork_target_allows_youtube_image_hosts() {
        let target = YouTubeMusicAdapter
            .artwork_target(
                &reqwest::Client::new(),
                &backend(),
                "https://i.ytimg.com/vi/abc/default.jpg",
            )
            .await
            .unwrap();
        assert_eq!(target.url, "https://i.ytimg.com/vi/abc/default.jpg");
    }

    #[tokio::test]
    async fn artwork_target_rejects_foreign_hosts() {
        let result = YouTubeMusicAdapter
            .artwork_target(
                &reqwest::Client::new(),
                &backend(),
                "http://169.254.169.254/latest/meta-data",
            )
            .await;
        assert!(result.is_err());
    }
}
