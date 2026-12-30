use async_trait::async_trait;
use serde_json::Value;
use urlencoding::encode;

use super::{require_same_origin, AdapterError, AdapterSearch, BackendAdapter, StreamTarget};
use crate::models::{BackendRecord, ExternalMediaItem};

pub struct SubsonicAdapter;

const CLIENT_NAME: &str = "Doudou";
const API_VERSION: &str = "1.16.0";

fn base_url(backend: &BackendRecord) -> String {
    backend.backend.base_url.trim_end_matches('/').to_string()
}

fn salt() -> String {
    let bytes: [u8; 8] = rand::random();
    hex::encode(bytes)
}

fn auth_query_with_salt(username: &str, password: &str, salt_value: &str) -> String {
    let token = md5::compute(format!("{password}{salt_value}").as_bytes());
    format!(
        "u={}&t={:x}&s={}&v={}&c={}&f=json",
        encode(username),
        token,
        salt_value,
        API_VERSION,
        CLIENT_NAME
    )
}

fn auth_query(backend: &BackendRecord) -> Result<String, AdapterError> {
    let username = backend
        .backend
        .username
        .as_deref()
        .ok_or(AdapterError::Authentication)?;
    let password = backend
        .secret
        .as_deref()
        .ok_or(AdapterError::Authentication)?;
    Ok(auth_query_with_salt(username, password, &salt()))
}

fn rest_url(backend: &BackendRecord, method: &str) -> Result<String, AdapterError> {
    Ok(format!(
        "{}/rest/{}.view?{}",
        base_url(backend),
        method,
        auth_query(backend)?
    ))
}

async fn subsonic_get(
    http: &reqwest::Client,
    backend: &BackendRecord,
    method: &str,
    params: &[(&str, String)],
) -> Result<Value, AdapterError> {
    let mut url = rest_url(backend, method)?;
    for (key, value) in params {
        url.push('&');
        url.push_str(key);
        url.push('=');
        url.push_str(&encode(value));
    }
    let body: Value = http.get(url).send().await?.json().await?;
    let response = body
        .get("subsonic-response")
        .ok_or(AdapterError::InvalidResponse)?;
    if response.get("status").and_then(Value::as_str) != Some("ok") {
        return Err(AdapterError::Message(
            response
                .get("error")
                .and_then(|e| e.get("message"))
                .and_then(Value::as_str)
                .unwrap_or("subsonic error")
                .to_string(),
        ));
    }
    Ok(response.clone())
}

fn value_array(value: Option<&Value>) -> Vec<Value> {
    match value {
        Some(Value::Array(items)) => items.clone(),
        Some(item) if !item.is_null() => vec![item.clone()],
        _ => Vec::new(),
    }
}

fn cover_url(cover_id: Option<&str>) -> Option<String> {
    cover_id
        .filter(|v| !v.is_empty())
        .map(|id| format!("subsonic-cover:{id}"))
}

fn song(item: &Value) -> Option<ExternalMediaItem> {
    let id = item.get("id")?.as_str()?.to_string();
    let artist = item
        .get("artist")
        .and_then(Value::as_str)
        .unwrap_or("Unknown")
        .to_string();
    Some(ExternalMediaItem {
        backend_item_id: id,
        kind: "song".into(),
        title: item
            .get("title")
            .and_then(Value::as_str)
            .unwrap_or("Unknown")
            .to_string(),
        artists: vec![artist],
        album: item
            .get("album")
            .and_then(Value::as_str)
            .map(str::to_string),
        album_id: item
            .get("albumId")
            .and_then(Value::as_str)
            .map(str::to_string),
        duration_seconds: item
            .get("duration")
            .and_then(Value::as_i64)
            .map(|v| v as i32),
        artwork_url: cover_url(item.get("coverArt").and_then(Value::as_str)),
        metadata: item.clone(),
    })
}

fn album(item: &Value, _backend: &BackendRecord) -> Option<ExternalMediaItem> {
    let id = item.get("id")?.as_str()?.to_string();
    Some(ExternalMediaItem {
        backend_item_id: id.clone(),
        kind: "album".into(),
        title: item
            .get("name")
            .or_else(|| item.get("title"))
            .and_then(Value::as_str)
            .unwrap_or("Album")
            .to_string(),
        artists: item
            .get("artist")
            .and_then(Value::as_str)
            .map(|v| vec![v.to_string()])
            .unwrap_or_default(),
        album: None,
        album_id: None,
        duration_seconds: None,
        artwork_url: cover_url(
            item.get("coverArt")
                .and_then(Value::as_str)
                .or(Some(id.as_str())),
        ),
        metadata: item.clone(),
    })
}

fn artist(item: &Value, _backend: &BackendRecord) -> Option<ExternalMediaItem> {
    let id = item.get("id")?.as_str()?.to_string();
    Some(ExternalMediaItem {
        backend_item_id: id.clone(),
        kind: "artist".into(),
        title: item
            .get("name")
            .and_then(Value::as_str)
            .unwrap_or("Artist")
            .to_string(),
        artists: Vec::new(),
        album: None,
        album_id: None,
        duration_seconds: None,
        artwork_url: cover_url(
            item.get("coverArt")
                .and_then(Value::as_str)
                .or(Some(id.as_str())),
        ),
        metadata: item.clone(),
    })
}

fn stream_url(backend: &BackendRecord, id: &str) -> Result<String, AdapterError> {
    Ok(format!(
        "{}/rest/stream.view?{}&id={}",
        base_url(backend),
        auth_query(backend)?,
        encode(id)
    ))
}

#[async_trait]
impl BackendAdapter for SubsonicAdapter {
    fn capabilities(&self) -> Vec<String> {
        vec![
            "catalog.search".into(),
            "catalog.browse".into(),
            "media.proxy".into(),
            "artwork.proxy".into(),
            "playlists.mutation".into(),
        ]
    }

    async fn search(
        &self,
        http: &reqwest::Client,
        backend: &BackendRecord,
        query: &str,
        limit: i64,
    ) -> Result<AdapterSearch, AdapterError> {
        let response = subsonic_get(
            http,
            backend,
            "search2",
            &[
                ("query", query.to_string()),
                ("songCount", limit.to_string()),
                ("albumCount", "20".into()),
                ("artistCount", "20".into()),
            ],
        )
        .await?;
        let result = response
            .get("searchResult2")
            .cloned()
            .unwrap_or_else(|| serde_json::json!({}));
        Ok(AdapterSearch {
            songs: value_array(result.get("song"))
                .iter()
                .filter_map(|v| song(v))
                .collect(),
            albums: value_array(result.get("album"))
                .iter()
                .filter_map(|v| album(v, backend))
                .collect(),
            artists: value_array(result.get("artist"))
                .iter()
                .filter_map(|v| artist(v, backend))
                .collect(),
        })
    }

    async fn library(
        &self,
        http: &reqwest::Client,
        backend: &BackendRecord,
        kind: &str,
        limit: i64,
        offset: i64,
    ) -> Result<Vec<ExternalMediaItem>, AdapterError> {
        match kind {
            "artists" => {
                let response = subsonic_get(http, backend, "getArtists", &[]).await?;
                let mut out = Vec::new();
                for index in value_array(response.get("artists").and_then(|v| v.get("index"))) {
                    for item in value_array(index.get("artist")) {
                        if let Some(item) = artist(&item, backend) {
                            out.push(item);
                        }
                    }
                }
                Ok(out
                    .into_iter()
                    .skip(offset as usize)
                    .take(limit as usize)
                    .collect())
            }
            "albums" => {
                let response = subsonic_get(
                    http,
                    backend,
                    "getAlbumList2",
                    &[
                        ("type", "alphabeticalByName".into()),
                        ("size", limit.to_string()),
                        ("offset", offset.to_string()),
                    ],
                )
                .await?;
                Ok(
                    value_array(response.get("albumList2").and_then(|v| v.get("album")))
                        .iter()
                        .filter_map(|v| album(v, backend))
                        .collect(),
                )
            }
            "songs" => {
                let response = subsonic_get(
                    http,
                    backend,
                    "getRandomSongs",
                    &[("size", limit.to_string())],
                )
                .await?;
                Ok(
                    value_array(response.get("randomSongs").and_then(|v| v.get("song")))
                        .iter()
                        .filter_map(|v| song(v))
                        .collect(),
                )
            }
            _ => Err(AdapterError::Unsupported),
        }
    }

    async fn album_tracks(
        &self,
        http: &reqwest::Client,
        backend: &BackendRecord,
        album_id: &str,
    ) -> Result<Vec<ExternalMediaItem>, AdapterError> {
        let response = subsonic_get(
            http,
            backend,
            "getMusicDirectory",
            &[("id", album_id.to_string())],
        )
        .await?;
        Ok(
            value_array(response.get("directory").and_then(|v| v.get("child")))
                .iter()
                .filter(|v| v.get("isDir").and_then(Value::as_bool) != Some(true))
                .filter_map(|v| song(v))
                .collect(),
        )
    }

    async fn stream_target(
        &self,
        _http: &reqwest::Client,
        backend: &BackendRecord,
        item_id: &str,
        _metadata: &Value,
    ) -> Result<StreamTarget, AdapterError> {
        Ok(StreamTarget {
            url: stream_url(backend, item_id)?,
            headers: Vec::new(),
        })
    }

    async fn create_playlist(
        &self,
        http: &reqwest::Client,
        backend: &BackendRecord,
        name: &str,
        song_ids: &[String],
    ) -> Result<String, AdapterError> {
        let mut params = vec![("name", name.to_string())];
        params.extend(song_ids.iter().map(|id| ("songId", id.clone())));
        let response = subsonic_get(http, backend, "createPlaylist", &params).await?;
        response
            .get("playlist")
            .and_then(|playlist| playlist.get("id"))
            .and_then(Value::as_str)
            .map(str::to_string)
            .ok_or(AdapterError::InvalidResponse)
    }

    async fn add_playlist_items(
        &self,
        http: &reqwest::Client,
        backend: &BackendRecord,
        playlist_id: &str,
        song_ids: &[String],
    ) -> Result<(), AdapterError> {
        let mut params = vec![("playlistId", playlist_id.to_string())];
        params.extend(song_ids.iter().map(|id| ("songIdToAdd", id.clone())));
        subsonic_get(http, backend, "updatePlaylist", &params).await?;
        Ok(())
    }

    async fn remove_playlist_items(
        &self,
        http: &reqwest::Client,
        backend: &BackendRecord,
        playlist_id: &str,
        song_ids: &[String],
    ) -> Result<(), AdapterError> {
        let response = subsonic_get(
            http,
            backend,
            "getPlaylist",
            &[("id", playlist_id.to_string())],
        )
        .await?;
        let entries = value_array(
            response
                .get("playlist")
                .and_then(|playlist| playlist.get("entry")),
        );
        let mut indexes = Vec::new();
        for song_id in song_ids {
            let index = entries.iter().position(|entry| {
                entry.get("id").and_then(Value::as_str) == Some(song_id.as_str())
            });
            let Some(index) = index else {
                return Err(AdapterError::Message(format!(
                    "song {song_id} is not in playlist {playlist_id}"
                )));
            };
            indexes.push(index);
        }
        indexes.sort_unstable_by(|a, b| b.cmp(a));
        indexes.dedup();
        let mut params = vec![("playlistId", playlist_id.to_string())];
        params.extend(
            indexes
                .iter()
                .map(|index| ("songIndexToRemove", index.to_string())),
        );
        subsonic_get(http, backend, "updatePlaylist", &params).await?;
        Ok(())
    }

    async fn artwork_target(
        &self,
        _http: &reqwest::Client,
        backend: &BackendRecord,
        artwork_url: &str,
    ) -> Result<StreamTarget, AdapterError> {
        if let Some(cover_id) = artwork_url.strip_prefix("subsonic-cover:") {
            return Ok(StreamTarget {
                url: format!(
                    "{}/rest/getCoverArt.view?{}&id={}",
                    base_url(backend),
                    auth_query(backend)?,
                    encode(cover_id)
                ),
                headers: Vec::new(),
            });
        }
        require_same_origin(backend, artwork_url)?;
        Ok(StreamTarget {
            url: artwork_url.to_string(),
            headers: Vec::new(),
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn auth_uses_token_and_never_raw_password() {
        let query = auth_query_with_salt("alice", "secret", "abc123");
        assert!(query.contains("u=alice"));
        assert!(query.contains("s=abc123"));
        assert!(!query.contains("secret"));
        let expected = format!("{:x}", md5::compute(b"secretabc123"));
        assert!(query.contains(&format!("t={expected}")));
    }

    #[test]
    fn maps_subsonic_song() {
        let mapped = song(&serde_json::json!({
            "id":"s1","title":"Track","artist":"Artist","album":"Album","albumId":"a1","duration":201,"coverArt":"c1"
        }))
        .unwrap();
        assert_eq!(mapped.backend_item_id, "s1");
        assert_eq!(mapped.duration_seconds, Some(201));
        assert_eq!(mapped.artwork_url.as_deref(), Some("subsonic-cover:c1"));
        assert!(!mapped.artwork_url.unwrap().contains("pw"));
    }
    #[tokio::test]
    async fn playlist_mutations_use_subsonic_api() {
        use axum::extract::RawQuery;
        use std::sync::{Arc, Mutex};

        let calls = Arc::new(Mutex::new(Vec::<String>::new()));
        let create_calls = calls.clone();
        let update_calls = calls.clone();
        let get_calls = calls.clone();
        let app = axum::Router::new()
            .route(
                "/rest/createPlaylist.view",
                axum::routing::get(move |RawQuery(query): RawQuery| {
                    let seen = create_calls.clone();
                    async move {
                        seen.lock().unwrap().push(query.unwrap_or_default());
                        axum::Json(serde_json::json!({
                            "subsonic-response": {
                                "status": "ok",
                                "playlist": {"id": "pl-1"}
                            }
                        }))
                    }
                }),
            )
            .route(
                "/rest/getPlaylist.view",
                axum::routing::get(move |RawQuery(query): RawQuery| {
                    let seen = get_calls.clone();
                    async move {
                        seen.lock().unwrap().push(query.unwrap_or_default());
                        axum::Json(serde_json::json!({
                            "subsonic-response": {
                                "status": "ok",
                                "playlist": {
                                    "id": "pl-1",
                                    "entry": [
                                        {"id": "s1"},
                                        {"id": "s2"},
                                        {"id": "s3"}
                                    ]
                                }
                            }
                        }))
                    }
                }),
            )
            .route(
                "/rest/updatePlaylist.view",
                axum::routing::get(move |RawQuery(query): RawQuery| {
                    let seen = update_calls.clone();
                    async move {
                        seen.lock().unwrap().push(query.unwrap_or_default());
                        axum::Json(serde_json::json!({
                            "subsonic-response": {"status": "ok"}
                        }))
                    }
                }),
            );
        let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
        let addr = listener.local_addr().unwrap();
        tokio::spawn(async move {
            axum::serve(listener, app).await.unwrap();
        });
        let backend = BackendRecord {
            backend: crate::models::Backend {
                id: uuid::Uuid::new_v4(),
                name: "test".into(),
                kind: crate::models::BackendKind::Subsonic,
                base_url: format!("http://{addr}"),
                username: Some("music".into()),
                enabled: true,
                capabilities: vec![],
                created_at: chrono::Utc::now(),
                updated_at: chrono::Utc::now(),
            },
            secret: Some("secret".into()),
        };
        let http = reqwest::Client::new();
        let playlist_id = SubsonicAdapter
            .create_playlist(
                &http,
                &backend,
                "Road trip",
                &["s1".to_string(), "s2".to_string()],
            )
            .await
            .unwrap();
        assert_eq!(playlist_id, "pl-1");
        SubsonicAdapter
            .add_playlist_items(&http, &backend, "pl-1", &["s3".to_string()])
            .await
            .unwrap();
        SubsonicAdapter
            .remove_playlist_items(&http, &backend, "pl-1", &["s2".to_string()])
            .await
            .unwrap();
        let calls = calls.lock().unwrap();
        assert!(calls[0].contains("name=Road%20trip"));
        assert!(calls[0].contains("songId=s1"));
        assert!(calls[0].contains("songId=s2"));
        assert!(calls[1].contains("playlistId=pl-1"));
        assert!(calls[1].contains("songIdToAdd=s3"));
        assert!(calls[2].contains("id=pl-1"));
        assert!(calls[3].contains("songIndexToRemove=1"));
        assert!(!calls[0].contains("secret"));
    }

    #[tokio::test]
    async fn artwork_target_builds_valid_upstream_url() {
        let backend = BackendRecord {
            backend: crate::models::Backend {
                id: uuid::Uuid::new_v4(),
                name: "test".into(),
                kind: crate::models::BackendKind::Subsonic,
                base_url: "http://127.0.0.1:41319".into(),
                username: Some("music".into()),
                enabled: true,
                capabilities: vec![],
                created_at: chrono::Utc::now(),
                updated_at: chrono::Utc::now(),
            },
            secret: Some("secret".into()),
        };
        let target = SubsonicAdapter
            .artwork_target(
                &reqwest::Client::new(),
                &backend,
                "subsonic-cover:cover-song-1",
            )
            .await
            .unwrap();
        target.url.parse::<reqwest::Url>().unwrap();
        assert!(target.url.contains("getCoverArt.view"));
        assert!(!target.url.contains("secret"));
        assert!(SubsonicAdapter
            .artwork_target(
                &reqwest::Client::new(),
                &backend,
                "http://169.254.169.254/latest/meta-data",
            )
            .await
            .is_err());
    }
}
