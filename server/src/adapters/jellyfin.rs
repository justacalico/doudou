use async_trait::async_trait;
use serde_json::Value;
use urlencoding::encode;

use super::{require_same_origin, AdapterError, AdapterSearch, BackendAdapter, StreamTarget};
use crate::models::{BackendRecord, ExternalMediaItem};

pub struct JellyfinAdapter;

fn base_url(backend: &BackendRecord) -> String {
    backend.backend.base_url.trim_end_matches('/').to_string()
}

fn auth_header() -> String {
    format!("MediaBrowser Client=\"Doudou\", Device=\"Doudou Server\", DeviceId=\"doudou-server\", Version=\"{}\"", env!("CARGO_PKG_VERSION"))
}

async fn authenticate(
    http: &reqwest::Client,
    backend: &BackendRecord,
) -> Result<(String, String), AdapterError> {
    let username = backend
        .backend
        .username
        .as_deref()
        .ok_or(AdapterError::Authentication)?;
    let password = backend.secret.as_deref().unwrap_or("");
    let response = http
        .post(format!("{}/Users/AuthenticateByName", base_url(backend)))
        .header("X-Emby-Authorization", auth_header())
        .json(&serde_json::json!({"Username": username, "Pw": password}))
        .send()
        .await?;
    if !response.status().is_success() {
        return Err(AdapterError::Authentication);
    }
    let body: Value = response.json().await?;
    let token = body
        .get("AccessToken")
        .and_then(Value::as_str)
        .ok_or(AdapterError::InvalidResponse)?
        .to_string();
    let user_id = body
        .get("User")
        .and_then(|v| v.get("Id"))
        .and_then(Value::as_str)
        .ok_or(AdapterError::InvalidResponse)?
        .to_string();
    Ok((token, user_id))
}

fn item_kind(value: &str) -> Option<&'static str> {
    match value {
        "Audio" => Some("song"),
        "MusicAlbum" => Some("album"),
        "MusicArtist" => Some("artist"),
        _ => None,
    }
}

fn map_item(item: &Value, backend: &BackendRecord) -> Option<ExternalMediaItem> {
    let id = item.get("Id")?.as_str()?.to_string();
    let kind = item_kind(item.get("Type")?.as_str()?)?.to_string();
    let artists = item
        .get("Artists")
        .and_then(Value::as_array)
        .map(|items| {
            items
                .iter()
                .filter_map(Value::as_str)
                .map(str::to_string)
                .collect()
        })
        .unwrap_or_default();
    let artwork = if item
        .get("ImageTags")
        .and_then(|v| v.get("Primary"))
        .is_some()
    {
        Some(format!(
            "{}/Items/{}/Images/Primary",
            base_url(backend),
            encode(&id)
        ))
    } else {
        None
    };
    let ticks = item.get("RunTimeTicks").and_then(Value::as_i64);
    Some(ExternalMediaItem {
        backend_item_id: id,
        kind,
        title: item
            .get("Name")
            .and_then(Value::as_str)
            .unwrap_or("Unknown")
            .to_string(),
        artists,
        album: item
            .get("Album")
            .and_then(Value::as_str)
            .map(str::to_string),
        album_id: item
            .get("AlbumId")
            .and_then(Value::as_str)
            .map(str::to_string),
        duration_seconds: ticks.map(|v| (v / 10_000_000) as i32),
        artwork_url: artwork,
        metadata: item.clone(),
    })
}

fn split_items(items: Vec<ExternalMediaItem>) -> AdapterSearch {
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

#[async_trait]
impl BackendAdapter for JellyfinAdapter {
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
        let (token, user_id) = authenticate(http, backend).await?;
        let body: Value = http
            .get(format!(
                "{}/Users/{}/Items",
                base_url(backend),
                encode(&user_id)
            ))
            .header("X-Emby-Token", token)
            .query(&[
                ("searchTerm", query),
                ("IncludeItemTypes", "Audio,MusicAlbum,MusicArtist"),
                ("Recursive", "true"),
                ("Limit", &limit.to_string()),
            ])
            .send()
            .await?
            .json()
            .await?;
        let items = body
            .get("Items")
            .and_then(Value::as_array)
            .cloned()
            .unwrap_or_default()
            .iter()
            .filter_map(|v| map_item(v, backend))
            .collect();
        Ok(split_items(items))
    }

    async fn library(
        &self,
        http: &reqwest::Client,
        backend: &BackendRecord,
        kind: &str,
        limit: i64,
        offset: i64,
    ) -> Result<Vec<ExternalMediaItem>, AdapterError> {
        let types = match kind {
            "songs" => "Audio",
            "albums" => "MusicAlbum",
            "artists" => "MusicArtist",
            _ => return Err(AdapterError::Unsupported),
        };
        let (token, user_id) = authenticate(http, backend).await?;
        let body: Value = http
            .get(format!(
                "{}/Users/{}/Items",
                base_url(backend),
                encode(&user_id)
            ))
            .header("X-Emby-Token", token)
            .query(&[
                ("IncludeItemTypes", types),
                ("Recursive", "true"),
                ("Limit", &limit.to_string()),
                ("StartIndex", &offset.to_string()),
                ("SortBy", "SortName"),
            ])
            .send()
            .await?
            .json()
            .await?;
        Ok(body
            .get("Items")
            .and_then(Value::as_array)
            .cloned()
            .unwrap_or_default()
            .iter()
            .filter_map(|v| map_item(v, backend))
            .collect())
    }

    async fn album_tracks(
        &self,
        http: &reqwest::Client,
        backend: &BackendRecord,
        album_id: &str,
    ) -> Result<Vec<ExternalMediaItem>, AdapterError> {
        let (token, user_id) = authenticate(http, backend).await?;
        let body: Value = http
            .get(format!(
                "{}/Users/{}/Items",
                base_url(backend),
                encode(&user_id)
            ))
            .header("X-Emby-Token", token)
            .query(&[
                ("ParentId", album_id),
                ("IncludeItemTypes", "Audio"),
                ("Recursive", "true"),
            ])
            .send()
            .await?
            .json()
            .await?;
        Ok(body
            .get("Items")
            .and_then(Value::as_array)
            .cloned()
            .unwrap_or_default()
            .iter()
            .filter_map(|v| map_item(v, backend))
            .collect())
    }

    async fn stream_target(
        &self,
        http: &reqwest::Client,
        backend: &BackendRecord,
        item_id: &str,
        _metadata: &Value,
    ) -> Result<StreamTarget, AdapterError> {
        let (token, _) = authenticate(http, backend).await?;
        Ok(StreamTarget {
            url: format!("{}/Audio/{}/universal", base_url(backend), encode(item_id)),
            headers: vec![("X-Emby-Token".into(), token)],
        })
    }

    async fn artwork_target(
        &self,
        http: &reqwest::Client,
        backend: &BackendRecord,
        artwork_url: &str,
    ) -> Result<StreamTarget, AdapterError> {
        require_same_origin(backend, artwork_url)?;
        let (token, _) = authenticate(http, backend).await?;
        Ok(StreamTarget {
            url: artwork_url.to_string(),
            headers: vec![("X-Emby-Token".into(), token)],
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
                kind: crate::models::BackendKind::Jellyfin,
                base_url: "https://jellyfin.example".into(),
                username: Some("alice".into()),
                enabled: true,
                capabilities: vec![],
                created_at: chrono::Utc::now(),
                updated_at: chrono::Utc::now(),
            },
            secret: Some("pw".into()),
        }
    }

    #[test]
    fn maps_audio_item_without_embedding_credentials() {
        let mapped = map_item(
            &serde_json::json!({
                "Id":"song-1",
                "Type":"Audio",
                "Name":"Track",
                "Artists":["Artist"],
                "Album":"Album",
                "AlbumId":"album-1",
                "RunTimeTicks":2010000000i64,
                "ImageTags":{"Primary":"tag"}
            }),
            &backend(),
        )
        .unwrap();

        assert_eq!(mapped.backend_item_id, "song-1");
        assert_eq!(mapped.kind, "song");
        assert_eq!(mapped.duration_seconds, Some(201));
        assert_eq!(
            mapped.artwork_url.as_deref(),
            Some("https://jellyfin.example/Items/song-1/Images/Primary")
        );
        assert!(!mapped.artwork_url.unwrap().contains("pw"));
    }

    #[tokio::test]
    async fn artwork_target_rejects_foreign_origin() {
        let result = JellyfinAdapter
            .artwork_target(
                &reqwest::Client::new(),
                &backend(),
                "http://169.254.169.254/latest/meta-data",
            )
            .await;
        assert!(result.is_err());
    }

    #[test]
    fn ignores_non_music_items() {
        assert!(map_item(
            &serde_json::json!({
                "Id":"movie-1",
                "Type":"Movie",
                "Name":"Video"
            }),
            &backend()
        )
        .is_none());
    }
}
