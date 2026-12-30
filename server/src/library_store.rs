use chrono::{DateTime, Utc};
use serde_json::Value;
use sqlx::postgres::PgRow;
use sqlx::Row;
use uuid::Uuid;

use crate::error::{ApiError, ApiResult};
use crate::models::{
    DownloadRecord, ExternalMediaItem, ExternalMediaItemInput, HistoryEntry, MediaItem, Page,
    Playlist, ProgressEntry, QueueState,
};
use crate::state::AppState;

pub fn input_to_external(input: ExternalMediaItemInput) -> ExternalMediaItem {
    ExternalMediaItem {
        backend_item_id: input.backend_item_id,
        kind: input.kind,
        title: input.title,
        artists: input.artists.unwrap_or_default(),
        album: input.album,
        album_id: input.album_id,
        duration_seconds: input.duration_seconds,
        artwork_url: input.artwork_url,
        metadata: input.metadata.unwrap_or_else(|| serde_json::json!({})),
    }
}

pub fn media_from_row(row: &PgRow) -> ApiResult<MediaItem> {
    let id: Uuid = row.try_get("id").map_err(ApiError::from)?;
    let backend_id: Uuid = row.try_get("backend_id").map_err(ApiError::from)?;
    Ok(MediaItem {
        id,
        backend_id,
        backend_item_id: row.try_get("backend_item_id").map_err(ApiError::from)?,
        kind: row.try_get("kind").map_err(ApiError::from)?,
        title: row.try_get("title").map_err(ApiError::from)?,
        artists: serde_json::from_value(
            row.try_get::<Value, _>("artists").map_err(ApiError::from)?,
        )
        .unwrap_or_default(),
        album: row.try_get("album").map_err(ApiError::from)?,
        album_id: row.try_get("album_id").map_err(ApiError::from)?,
        duration_seconds: row.try_get("duration_seconds").map_err(ApiError::from)?,
        artwork_url: row
            .try_get::<Option<String>, _>("artwork_url")
            .map_err(ApiError::from)?
            .map(|_| format!("/api/v1/media/{id}/artwork")),
        source_artwork_url: row
            .try_get::<Option<String>, _>("artwork_url")
            .map_err(ApiError::from)?,
        stream_url: format!("/api/v1/media/{id}/stream"),
        metadata: row.try_get("metadata").map_err(ApiError::from)?,
    })
}

fn proxied_artwork_id(value: &str) -> Option<Uuid> {
    let path = if value.starts_with('/') {
        value.to_string()
    } else {
        reqwest::Url::parse(value).ok()?.path().to_string()
    };
    let id = path
        .strip_prefix("/api/v1/media/")?
        .strip_suffix("/artwork")?;
    Uuid::parse_str(id).ok()
}

fn validate_external_item(item: &ExternalMediaItem) -> ApiResult<()> {
    if item.backend_item_id.trim().is_empty() || item.backend_item_id.len() > 512 {
        return Err(ApiError::bad_request("Invalid media item id"));
    }
    if !matches!(item.kind.as_str(), "song" | "album" | "artist") {
        return Err(ApiError::bad_request("Invalid media item kind"));
    }
    if item.title.trim().is_empty() || item.title.len() > 500 {
        return Err(ApiError::bad_request("Invalid media item title"));
    }
    if item.artists.len() > 50
        || item
            .artists
            .iter()
            .any(|artist| artist.len() > 300 || artist.trim().is_empty())
    {
        return Err(ApiError::bad_request("Invalid media item artists"));
    }
    if item.duration_seconds.is_some_and(|duration| duration < 0) {
        return Err(ApiError::bad_request("Invalid media item duration"));
    }
    if item
        .artwork_url
        .as_deref()
        .is_some_and(|url| url.len() > 2048)
    {
        return Err(ApiError::bad_request("Invalid media artwork URL"));
    }
    let metadata_size = serde_json::to_vec(&item.metadata)
        .map(|bytes| bytes.len())
        .unwrap_or(usize::MAX);
    if metadata_size > 32 * 1024 {
        return Err(ApiError::bad_request("Media metadata is too large"));
    }
    Ok(())
}

pub async fn upsert_media(
    state: &AppState,
    backend_id: Uuid,
    item: &ExternalMediaItem,
) -> ApiResult<Uuid> {
    validate_external_item(item)?;
    let existing = sqlx::query(
        "select id, artwork_url from media_items where backend_id = $1 and backend_item_id = $2 and kind = $3",
    )
    .bind(backend_id)
    .bind(&item.backend_item_id)
    .bind(&item.kind)
    .fetch_optional(&state.pool)
    .await?;
    let artwork_url = match (existing.as_ref(), item.artwork_url.as_deref()) {
        (Some(existing), Some(value)) => {
            if proxied_artwork_id(value).is_some() {
                existing.get("artwork_url")
            } else {
                Some(value.to_string())
            }
        }
        (Some(existing), None) => existing.get("artwork_url"),
        (None, Some(value)) => {
            if proxied_artwork_id(value).is_some() {
                None
            } else {
                Some(value.to_string())
            }
        }
        (None, None) => None,
    };
    let row = sqlx::query(
        "insert into media_items (backend_id, backend_item_id, kind, title, artists, album, album_id, duration_seconds, artwork_url, metadata)
         values ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10)
         on conflict (backend_id, backend_item_id, kind) do update set
           title = excluded.title,
           artists = excluded.artists,
           album = excluded.album,
           album_id = excluded.album_id,
           duration_seconds = excluded.duration_seconds,
           artwork_url = excluded.artwork_url,
           metadata = excluded.metadata,
           updated_at = now()
         returning id",
    )
    .bind(backend_id)
    .bind(&item.backend_item_id)
    .bind(&item.kind)
    .bind(&item.title)
    .bind(serde_json::to_value(&item.artists).unwrap_or_else(|_| serde_json::json!([])))
    .bind(&item.album)
    .bind(&item.album_id)
    .bind(item.duration_seconds)
    .bind(&artwork_url)
    .bind(&item.metadata)
    .fetch_one(&state.pool)
    .await?;
    Ok(row.get("id"))
}

pub async fn upsert_external_input(
    state: &AppState,
    input: ExternalMediaItemInput,
) -> ApiResult<Uuid> {
    let backend_id = input.backend_id;
    let backend_exists = sqlx::query("select 1 from backends where id = $1")
        .bind(backend_id)
        .fetch_optional(&state.pool)
        .await?
        .is_some();
    if !backend_exists {
        return Err(ApiError::bad_request("Unknown media backend"));
    }
    let item = input_to_external(input);
    upsert_media(state, backend_id, &item).await
}

pub async fn get_media(state: &AppState, id: Uuid) -> ApiResult<MediaItem> {
    let row = sqlx::query("select * from media_items where id = $1")
        .bind(id)
        .fetch_optional(&state.pool)
        .await?
        .ok_or_else(|| ApiError::not_found("Media item"))?;
    media_from_row(&row)
}

pub async fn media_by_ids(state: &AppState, ids: &[Uuid]) -> ApiResult<Vec<MediaItem>> {
    let rows = sqlx::query("select * from media_items where id = any($1)")
        .bind(ids)
        .fetch_all(&state.pool)
        .await?;
    let mut items = Vec::new();
    for row in rows {
        items.push(media_from_row(&row)?);
    }
    items.sort_by_key(|item| {
        ids.iter()
            .position(|id| *id == item.id)
            .unwrap_or(usize::MAX)
    });
    Ok(items)
}

pub async fn add_favorite(
    state: &AppState,
    user_id: Uuid,
    input: ExternalMediaItemInput,
) -> ApiResult<MediaItem> {
    let media_id = upsert_external_input(state, input).await?;
    sqlx::query("insert into favorites (user_id, media_id) values ($1,$2) on conflict do nothing")
        .bind(user_id)
        .bind(media_id)
        .execute(&state.pool)
        .await?;
    get_media(state, media_id).await
}

pub async fn remove_favorite(state: &AppState, user_id: Uuid, media_id: Uuid) -> ApiResult<()> {
    sqlx::query("delete from favorites where user_id = $1 and media_id = $2")
        .bind(user_id)
        .bind(media_id)
        .execute(&state.pool)
        .await?;
    Ok(())
}

pub async fn favorites(
    state: &AppState,
    user_id: Uuid,
    offset: i64,
    limit: i64,
) -> ApiResult<Page<MediaItem>> {
    let rows = sqlx::query(
        "select m.* from favorites f join media_items m on m.id = f.media_id where f.user_id = $1 order by f.created_at desc offset $2 limit $3",
    )
    .bind(user_id)
    .bind(offset)
    .bind(limit + 1)
    .fetch_all(&state.pool)
    .await?;
    page_from_rows(rows, offset, limit)
}

fn page_from_rows(rows: Vec<PgRow>, offset: i64, limit: i64) -> ApiResult<Page<MediaItem>> {
    let has_more = rows.len() as i64 > limit;
    let mut items = Vec::new();
    for row in rows.into_iter().take(limit as usize) {
        items.push(media_from_row(&row)?);
    }
    Ok(Page {
        items,
        next_cursor: has_more.then(|| (offset + limit).to_string()),
    })
}

pub async fn create_playlist(
    state: &AppState,
    user_id: Uuid,
    title: &str,
    description: Option<&str>,
) -> ApiResult<Playlist> {
    let id: Uuid = sqlx::query(
        "insert into playlists (owner_id, title, description) values ($1,$2,$3) returning id",
    )
    .bind(user_id)
    .bind(title)
    .bind(description)
    .fetch_one(&state.pool)
    .await?
    .get("id");
    get_playlist(state, user_id, id).await
}

pub async fn get_playlist(state: &AppState, user_id: Uuid, id: Uuid) -> ApiResult<Playlist> {
    let row = sqlx::query(
        "select p.*, count(i.media_id)::bigint as item_count from playlists p left join playlist_items i on i.playlist_id = p.id where p.id = $1 and p.owner_id = $2 group by p.id",
    )
    .bind(id)
    .bind(user_id)
    .fetch_optional(&state.pool)
    .await?
    .ok_or_else(|| ApiError::not_found("Playlist"))?;
    playlist_from_row(&row)
}

fn playlist_from_row(row: &PgRow) -> ApiResult<Playlist> {
    Ok(Playlist {
        id: row.try_get("id").map_err(ApiError::from)?,
        owner_id: row.try_get("owner_id").map_err(ApiError::from)?,
        title: row.try_get("title").map_err(ApiError::from)?,
        description: row.try_get("description").map_err(ApiError::from)?,
        item_count: row.try_get("item_count").map_err(ApiError::from)?,
        created_at: row.try_get("created_at").map_err(ApiError::from)?,
        updated_at: row.try_get("updated_at").map_err(ApiError::from)?,
    })
}

pub async fn playlists(state: &AppState, user_id: Uuid) -> ApiResult<Vec<Playlist>> {
    let rows = sqlx::query(
        "select p.*, count(i.media_id)::bigint as item_count from playlists p left join playlist_items i on i.playlist_id = p.id where p.owner_id = $1 group by p.id order by p.updated_at desc",
    )
    .bind(user_id)
    .fetch_all(&state.pool)
    .await?;
    rows.iter().map(playlist_from_row).collect()
}

pub async fn update_playlist(
    state: &AppState,
    user_id: Uuid,
    id: Uuid,
    title: &str,
    description: Option<&str>,
) -> ApiResult<Playlist> {
    let result = sqlx::query("update playlists set title = $3, description = $4, updated_at = now() where id = $1 and owner_id = $2")
        .bind(id)
        .bind(user_id)
        .bind(title)
        .bind(description)
        .execute(&state.pool)
        .await?;
    if result.rows_affected() == 0 {
        return Err(ApiError::not_found("Playlist"));
    }
    get_playlist(state, user_id, id).await
}

pub async fn delete_playlist(state: &AppState, user_id: Uuid, id: Uuid) -> ApiResult<()> {
    let result = sqlx::query("delete from playlists where id = $1 and owner_id = $2")
        .bind(id)
        .bind(user_id)
        .execute(&state.pool)
        .await?;
    if result.rows_affected() == 0 {
        return Err(ApiError::not_found("Playlist"));
    }
    Ok(())
}

pub async fn playlist_items(
    state: &AppState,
    user_id: Uuid,
    playlist_id: Uuid,
    offset: i64,
    limit: i64,
) -> ApiResult<Page<MediaItem>> {
    get_playlist(state, user_id, playlist_id).await?;
    let rows = sqlx::query(
        "select m.* from playlist_items i join media_items m on m.id = i.media_id where i.playlist_id = $1 order by i.position asc, i.added_at asc offset $2 limit $3",
    )
    .bind(playlist_id)
    .bind(offset)
    .bind(limit + 1)
    .fetch_all(&state.pool)
    .await?;
    page_from_rows(rows, offset, limit)
}

pub async fn add_playlist_item(
    state: &AppState,
    user_id: Uuid,
    playlist_id: Uuid,
    input: ExternalMediaItemInput,
    position: Option<i32>,
) -> ApiResult<MediaItem> {
    get_playlist(state, user_id, playlist_id).await?;
    let media_id = upsert_external_input(state, input).await?;
    let position = match position {
        Some(position) => position,
        None => {
            sqlx::query("select coalesce(max(position), 0) + 10 as position from playlist_items where playlist_id = $1")
                .bind(playlist_id)
                .fetch_one(&state.pool)
                .await?
                .get("position")
        }
    };
    sqlx::query("insert into playlist_items (playlist_id, media_id, position, added_by) values ($1,$2,$3,$4) on conflict (playlist_id, media_id) do update set position = excluded.position")
        .bind(playlist_id)
        .bind(media_id)
        .bind(position)
        .bind(user_id)
        .execute(&state.pool)
        .await?;
    sqlx::query("update playlists set updated_at = now() where id = $1")
        .bind(playlist_id)
        .execute(&state.pool)
        .await?;
    get_media(state, media_id).await
}

pub async fn remove_playlist_item(
    state: &AppState,
    user_id: Uuid,
    playlist_id: Uuid,
    media_id: Uuid,
) -> ApiResult<()> {
    get_playlist(state, user_id, playlist_id).await?;
    sqlx::query("delete from playlist_items where playlist_id = $1 and media_id = $2")
        .bind(playlist_id)
        .bind(media_id)
        .execute(&state.pool)
        .await?;
    sqlx::query("update playlists set updated_at = now() where id = $1")
        .bind(playlist_id)
        .execute(&state.pool)
        .await?;
    Ok(())
}

pub async fn add_history(
    state: &AppState,
    user_id: Uuid,
    input: crate::models::HistoryInput,
) -> ApiResult<()> {
    let media_id = upsert_external_input(state, input.media).await?;
    sqlx::query("insert into history (user_id, media_id, played_at, position_ms, device_id) values ($1,$2,coalesce($3, now()),$4,$5)")
        .bind(user_id)
        .bind(media_id)
        .bind(input.played_at)
        .bind(input.position_ms)
        .bind(input.device_id)
        .execute(&state.pool)
        .await?;
    Ok(())
}

pub async fn history(
    state: &AppState,
    user_id: Uuid,
    offset: i64,
    limit: i64,
) -> ApiResult<Page<HistoryEntry>> {
    let rows = sqlx::query(
        "select h.id as history_entry_id, h.played_at, h.position_ms, h.device_id, m.* from history h join media_items m on m.id = h.media_id where h.user_id = $1 order by h.played_at desc offset $2 limit $3",
    )
    .bind(user_id)
    .bind(offset)
    .bind(limit + 1)
    .fetch_all(&state.pool)
    .await?;
    let has_more = rows.len() as i64 > limit;
    let mut items = Vec::new();
    for row in rows.into_iter().take(limit as usize) {
        items.push(HistoryEntry {
            id: row.try_get("history_entry_id").map_err(ApiError::from)?,
            media: media_from_row(&row)?,
            played_at: row.try_get("played_at").map_err(ApiError::from)?,
            position_ms: row.try_get("position_ms").map_err(ApiError::from)?,
            device_id: row.try_get("device_id").map_err(ApiError::from)?,
        });
    }
    Ok(Page {
        items,
        next_cursor: has_more.then(|| (offset + limit).to_string()),
    })
}

pub async fn put_progress(
    state: &AppState,
    user_id: Uuid,
    input: crate::models::ProgressInput,
) -> ApiResult<()> {
    let media_id = upsert_external_input(state, input.media).await?;
    sqlx::query(
        "insert into playback_progress (user_id, media_id, position_ms, duration_ms, device_id) values ($1,$2,$3,$4,$5)
         on conflict (user_id, media_id) do update set position_ms = excluded.position_ms, duration_ms = excluded.duration_ms, device_id = excluded.device_id, updated_at = now()",
    )
    .bind(user_id)
    .bind(media_id)
    .bind(input.position_ms.max(0))
    .bind(input.duration_ms)
    .bind(input.device_id)
    .execute(&state.pool)
    .await?;
    Ok(())
}

pub async fn progress(
    state: &AppState,
    user_id: Uuid,
    offset: i64,
    limit: i64,
) -> ApiResult<Page<ProgressEntry>> {
    let rows = sqlx::query(
        "select p.position_ms, p.duration_ms, p.device_id, p.updated_at, m.* from playback_progress p join media_items m on m.id = p.media_id where p.user_id = $1 order by p.updated_at desc offset $2 limit $3",
    )
    .bind(user_id)
    .bind(offset)
    .bind(limit + 1)
    .fetch_all(&state.pool)
    .await?;
    let has_more = rows.len() as i64 > limit;
    let mut items = Vec::new();
    for row in rows.into_iter().take(limit as usize) {
        items.push(ProgressEntry {
            media: media_from_row(&row)?,
            position_ms: row.try_get("position_ms").map_err(ApiError::from)?,
            duration_ms: row.try_get("duration_ms").map_err(ApiError::from)?,
            device_id: row.try_get("device_id").map_err(ApiError::from)?,
            updated_at: row.try_get("updated_at").map_err(ApiError::from)?,
        });
    }
    Ok(Page {
        items,
        next_cursor: has_more.then(|| (offset + limit).to_string()),
    })
}

pub async fn put_queue(
    state: &AppState,
    user_id: Uuid,
    input: crate::models::QueueInput,
) -> ApiResult<QueueState> {
    let mut ids = Vec::new();
    for media in input.media {
        ids.push(upsert_external_input(state, media).await?);
    }
    sqlx::query(
        "insert into queues (user_id, device_id, media_ids, current_index, position_ms) values ($1,$2,$3,$4,$5)
         on conflict (user_id, device_id) do update set media_ids = excluded.media_ids, current_index = excluded.current_index, position_ms = excluded.position_ms, updated_at = now()",
    )
    .bind(user_id)
    .bind(&input.device_id)
    .bind(serde_json::to_value(&ids).unwrap_or_else(|_| serde_json::json!([])))
    .bind(input.current_index)
    .bind(input.position_ms)
    .execute(&state.pool)
    .await?;
    get_queue(state, user_id, &input.device_id).await
}

pub async fn get_queue(state: &AppState, user_id: Uuid, device_id: &str) -> ApiResult<QueueState> {
    let row = sqlx::query("select * from queues where user_id = $1 and device_id = $2")
        .bind(user_id)
        .bind(device_id)
        .fetch_optional(&state.pool)
        .await?
        .ok_or_else(|| ApiError::not_found("Queue"))?;
    let ids: Vec<Uuid> = serde_json::from_value(
        row.try_get::<Value, _>("media_ids")
            .map_err(ApiError::from)?,
    )
    .unwrap_or_default();
    Ok(QueueState {
        device_id: row.try_get("device_id").map_err(ApiError::from)?,
        media: media_by_ids(state, &ids).await?,
        current_index: row.try_get("current_index").map_err(ApiError::from)?,
        position_ms: row.try_get("position_ms").map_err(ApiError::from)?,
        updated_at: row.try_get("updated_at").map_err(ApiError::from)?,
    })
}

pub async fn put_download(
    state: &AppState,
    user_id: Uuid,
    input: crate::models::DownloadInput,
) -> ApiResult<()> {
    let media_id = upsert_external_input(state, input.media).await?;
    sqlx::query(
        "insert into download_records (user_id, device_id, media_id, state, file_size) values ($1,$2,$3,$4,$5)
         on conflict (user_id, device_id, media_id) do update set state = excluded.state, file_size = excluded.file_size, updated_at = now()",
    )
    .bind(user_id)
    .bind(&input.device_id)
    .bind(media_id)
    .bind(&input.state)
    .bind(input.file_size)
    .execute(&state.pool)
    .await?;
    Ok(())
}

pub async fn downloads(
    state: &AppState,
    user_id: Uuid,
    device_id: Option<&str>,
) -> ApiResult<Vec<DownloadRecord>> {
    let rows = match device_id {
        Some(device_id) => sqlx::query("select d.device_id, d.state, d.file_size, d.updated_at, m.* from download_records d join media_items m on m.id = d.media_id where d.user_id = $1 and d.device_id = $2 order by d.updated_at desc")
            .bind(user_id)
            .bind(device_id)
            .fetch_all(&state.pool)
            .await?,
        None => sqlx::query("select d.device_id, d.state, d.file_size, d.updated_at, m.* from download_records d join media_items m on m.id = d.media_id where d.user_id = $1 order by d.updated_at desc")
            .bind(user_id)
            .fetch_all(&state.pool)
            .await?,
    };
    let mut out = Vec::new();
    for row in rows {
        out.push(DownloadRecord {
            device_id: row.try_get("device_id").map_err(ApiError::from)?,
            media: media_from_row(&row)?,
            state: row.try_get("state").map_err(ApiError::from)?,
            file_size: row.try_get("file_size").map_err(ApiError::from)?,
            updated_at: row
                .try_get::<DateTime<Utc>, _>("updated_at")
                .map_err(ApiError::from)?,
        });
    }
    Ok(out)
}

#[cfg(test)]
mod tests {
    use super::{proxied_artwork_id, validate_external_item};
    use crate::models::ExternalMediaItem;

    #[test]
    fn detects_relative_and_absolute_proxied_artwork() {
        let id = uuid::Uuid::new_v4();
        assert_eq!(
            proxied_artwork_id(&format!("/api/v1/media/{id}/artwork")),
            Some(id)
        );
        assert_eq!(
            proxied_artwork_id(&format!("https://server.example/api/v1/media/{id}/artwork")),
            Some(id)
        );
        assert_eq!(
            proxied_artwork_id("https://backend.example/cover.jpg"),
            None
        );
    }
    #[test]
    fn rejects_oversized_or_invalid_media_input() {
        fn item() -> ExternalMediaItem {
            ExternalMediaItem {
                backend_item_id: "song-1".into(),
                kind: "song".into(),
                title: "Track".into(),
                artists: vec!["Artist".into()],
                album: None,
                album_id: None,
                duration_seconds: Some(120),
                artwork_url: None,
                metadata: serde_json::json!({}),
            }
        }

        assert!(validate_external_item(&item()).is_ok());
        let mut invalid = item();
        invalid.kind = "video".into();
        assert!(validate_external_item(&invalid).is_err());
        let mut invalid = item();
        invalid.metadata = serde_json::json!({"padding": "x".repeat(33 * 1024)});
        assert!(validate_external_item(&invalid).is_err());
    }
}
