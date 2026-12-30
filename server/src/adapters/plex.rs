use async_trait::async_trait;
use serde_json::Value;
use urlencoding::encode;

use super::{require_same_origin, AdapterError, AdapterSearch, BackendAdapter, StreamTarget};
use crate::models::{BackendRecord, ExternalMediaItem};

pub struct PlexAdapter;

fn base_url(backend: &BackendRecord) -> String {
    backend.backend.base_url.trim_end_matches('/').to_string()
}

fn token(backend: &BackendRecord) -> Result<String, AdapterError> {
    backend.secret.clone().ok_or(AdapterError::Authentication)
}

fn plex_kind(value: &str) -> Option<&'static str> {
    match value {
        "track" => Some("song"),
        "album" => Some("album"),
        "artist" => Some("artist"),
        _ => None,
    }
}

fn artwork_url(backend: &BackendRecord, thumb: Option<&str>) -> Option<String> {
    let thumb = thumb.filter(|v| !v.is_empty())?;
    if thumb.starts_with("http://") || thumb.starts_with("https://") {
        Some(thumb.to_string())
    } else {
        Some(format!("{}{}", base_url(backend), thumb))
    }
}

fn map_item(item: &Value, backend: &BackendRecord) -> Option<ExternalMediaItem> {
    let id = item.get("ratingKey")?.as_str()?.to_string();
    let kind = plex_kind(item.get("type")?.as_str()?)?.to_string();
    let duration_ms = item.get("duration").and_then(Value::as_i64);
    Some(ExternalMediaItem {
        backend_item_id: id,
        kind,
        title: item
            .get("title")
            .and_then(Value::as_str)
            .unwrap_or("Unknown")
            .to_string(),
        artists: item
            .get("grandparentTitle")
            .or_else(|| item.get("parentTitle"))
            .and_then(Value::as_str)
            .map(|v| vec![v.to_string()])
            .unwrap_or_default(),
        album: item
            .get("parentTitle")
            .and_then(Value::as_str)
            .map(str::to_string),
        album_id: item
            .get("parentRatingKey")
            .and_then(Value::as_str)
            .map(str::to_string),
        duration_seconds: duration_ms.map(|v| (v / 1000) as i32),
        artwork_url: artwork_url(
            backend,
            item.get("thumb")
                .or_else(|| item.get("parentThumb"))
                .and_then(Value::as_str),
        ),
        metadata: item.clone(),
    })
}

fn split(items: Vec<ExternalMediaItem>) -> AdapterSearch {
    let mut out = AdapterSearch::default();
    for item in items {
        match item.kind.as_str() {
            "song" => out.songs.push(item),
            "album" => out.albums.push(item),
            "artist" => out.artists.push(item),
            _ => {}
        }
    }
    out
}

fn metadata_array(value: &Value) -> Vec<Value> {
    value
        .pointer("/MediaContainer/Metadata")
        .and_then(Value::as_array)
        .cloned()
        .unwrap_or_default()
}

async fn metadata(
    http: &reqwest::Client,
    backend: &BackendRecord,
    path: &str,
) -> Result<Value, AdapterError> {
    let response = http
        .get(format!("{}{}", base_url(backend), path))
        .header("X-Plex-Token", token(backend)?)
        .header("Accept", "application/json")
        .header("X-Plex-Product", "Doudou")
        .header("X-Plex-Client-Identifier", "doudou-server")
        .send()
        .await?;
    if !response.status().is_success() {
        return Err(AdapterError::Message(format!(
            "plex returned {}",
            response.status()
        )));
    }
    Ok(response.json().await?)
}

#[async_trait]
impl BackendAdapter for PlexAdapter {
    fn capabilities(&self) -> Vec<String> {
        vec![
            "catalog.search".into(),
            "catalog.browse".into(),
            "media.proxy".into(),
            "artwork.proxy".into(),
        ]
    }

    async fn search(
        &self,
        http: &reqwest::Client,
        backend: &BackendRecord,
        query: &str,
        limit: i64,
    ) -> Result<AdapterSearch, AdapterError> {
        let body = metadata(
            http,
            backend,
            &format!("/hubs/search?query={}&limit={}", encode(query), limit),
        )
        .await?;
        let mut items = Vec::new();
        if let Some(hubs) = body
            .pointer("/MediaContainer/Hub")
            .and_then(Value::as_array)
        {
            for hub in hubs {
                if let Some(entries) = hub.get("Metadata").and_then(Value::as_array) {
                    items.extend(entries.iter().filter_map(|v| map_item(v, backend)));
                }
            }
        }
        Ok(split(items))
    }

    async fn library(
        &self,
        http: &reqwest::Client,
        backend: &BackendRecord,
        kind: &str,
        limit: i64,
        offset: i64,
    ) -> Result<Vec<ExternalMediaItem>, AdapterError> {
        let type_id = match kind {
            "artists" => 8,
            "albums" => 9,
            "songs" => 10,
            _ => return Err(AdapterError::Unsupported),
        };
        let sections = metadata(http, backend, "/library/sections").await?;
        let mut out = Vec::new();
        if let Some(directories) = sections
            .pointer("/MediaContainer/Directory")
            .and_then(Value::as_array)
        {
            for section in directories {
                if section.get("type").and_then(Value::as_str) != Some("artist") {
                    continue;
                }
                let key = section
                    .get("key")
                    .and_then(Value::as_str)
                    .unwrap_or_default();
                let path = format!("/library/sections/{}/all?type={}&X-Plex-Container-Start={}&X-Plex-Container-Size={}", key, type_id, offset, limit);
                let body = metadata(http, backend, &path).await?;
                out.extend(
                    metadata_array(&body)
                        .iter()
                        .filter_map(|v| map_item(v, backend)),
                );
            }
        }
        Ok(out)
    }

    async fn album_tracks(
        &self,
        http: &reqwest::Client,
        backend: &BackendRecord,
        album_id: &str,
    ) -> Result<Vec<ExternalMediaItem>, AdapterError> {
        let body = metadata(
            http,
            backend,
            &format!("/library/metadata/{}/children", encode(album_id)),
        )
        .await?;
        Ok(metadata_array(&body)
            .iter()
            .filter_map(|v| map_item(v, backend))
            .collect())
    }

    async fn stream_target(
        &self,
        http: &reqwest::Client,
        backend: &BackendRecord,
        item_id: &str,
        existing: &Value,
    ) -> Result<StreamTarget, AdapterError> {
        let mut item = existing.clone();
        if item.pointer("/Media/0/Part/0/key").is_none() {
            let body = metadata(
                http,
                backend,
                &format!("/library/metadata/{}", encode(item_id)),
            )
            .await?;
            item = metadata_array(&body)
                .into_iter()
                .next()
                .ok_or(AdapterError::InvalidResponse)?;
        }
        let part = item
            .pointer("/Media/0/Part/0/key")
            .or_else(|| {
                item.get("Media")
                    .and_then(Value::as_array)
                    .and_then(|m| m.first())
                    .and_then(|m| m.get("Part"))
                    .and_then(Value::as_array)
                    .and_then(|p| p.first())
                    .and_then(|p| p.get("key"))
            })
            .and_then(Value::as_str)
            .ok_or(AdapterError::InvalidResponse)?;
        Ok(StreamTarget {
            url: format!("{}{}", base_url(backend), part),
            headers: vec![("X-Plex-Token".into(), token(backend)?)],
        })
    }

    async fn artwork_target(
        &self,
        _http: &reqwest::Client,
        backend: &BackendRecord,
        artwork_url: &str,
    ) -> Result<StreamTarget, AdapterError> {
        require_same_origin(backend, artwork_url)?;
        Ok(StreamTarget {
            url: artwork_url.to_string(),
            headers: vec![("X-Plex-Token".into(), token(backend)?)],
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn backend() -> BackendRecord {
        BackendRecord {
            backend: crate::models::Backend {
                id: uuid::Uuid::new_v4(),
                name: "test".into(),
                kind: crate::models::BackendKind::Plex,
                base_url: "https://plex.example".into(),
                username: None,
                enabled: true,
                capabilities: vec![],
                created_at: chrono::Utc::now(),
                updated_at: chrono::Utc::now(),
            },
            secret: Some("plex-secret".into()),
        }
    }

    #[test]
    fn maps_track_without_embedding_token() {
        let mapped = map_item(
            &serde_json::json!({
                "ratingKey":"30",
                "type":"track",
                "title":"Track",
                "grandparentTitle":"Artist",
                "parentTitle":"Album",
                "parentRatingKey":"20",
                "duration":201000,
                "thumb":"/library/metadata/30/thumb"
            }),
            &backend(),
        )
        .unwrap();

        assert_eq!(mapped.backend_item_id, "30");
        assert_eq!(mapped.kind, "song");
        assert_eq!(mapped.artists, vec!["Artist"]);
        assert_eq!(mapped.duration_seconds, Some(201));
        assert_eq!(
            mapped.artwork_url.as_deref(),
            Some("https://plex.example/library/metadata/30/thumb")
        );
        assert!(!mapped.artwork_url.unwrap().contains("plex-secret"));
    }

    #[tokio::test]
    async fn artwork_target_rejects_foreign_origin() {
        let result = PlexAdapter
            .artwork_target(
                &reqwest::Client::new(),
                &backend(),
                "http://169.254.169.254/latest/meta-data",
            )
            .await;
        assert!(result.is_err());
    }

    #[test]
    fn ignores_non_music_entries() {
        assert!(map_item(
            &serde_json::json!({
                "ratingKey":"1",
                "type":"movie",
                "title":"Video"
            }),
            &backend()
        )
        .is_none());
    }
}
