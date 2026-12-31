use chrono::{DateTime, Utc};
use serde_json::Value;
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

pub fn media_from_row<R>(row: &R) -> ApiResult<MediaItem>
where
    for<'c> &'c str: sqlx::ColumnIndex<R>,
    R: sqlx::Row,
    for<'d> Uuid: sqlx::Decode<'d, R::Database> + sqlx::Type<R::Database>,
    for<'d> String: sqlx::Decode<'d, R::Database> + sqlx::Type<R::Database>,
    for<'d> Option<String>: sqlx::Decode<'d, R::Database> + sqlx::Type<R::Database>,
    for<'d> Option<i32>: sqlx::Decode<'d, R::Database> + sqlx::Type<R::Database>,
    for<'d> Value: sqlx::Decode<'d, R::Database> + sqlx::Type<R::Database>,
{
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
    let existing: Option<(Uuid, Option<String>)> = crate::dbx!(&state.pool, "select id, artwork_url from media_items where backend_id = $1 and backend_item_id = $2 and kind = $3", (sql, db) => async move {
        let row = sqlx::query(sql)
            .bind(backend_id)
            .bind(&item.backend_item_id)
            .bind(&item.kind)
            .fetch_optional(db)
            .await?;
        Ok::<_, ApiError>(row.map(|row| (row.get("id"), row.get("artwork_url"))))
    })?;
    let artwork_url = match (existing.as_ref(), item.artwork_url.as_deref()) {
        (Some(existing), Some(value)) => {
            if proxied_artwork_id(value).is_some() {
                existing.1.clone()
            } else {
                Some(value.to_string())
            }
        }
        (Some(existing), None) => existing.1.clone(),
        (None, Some(value)) => {
            if proxied_artwork_id(value).is_some() {
                None
            } else {
                Some(value.to_string())
            }
        }
        (None, None) => None,
    };
    let artists_json =
        serde_json::to_value(&item.artists).unwrap_or_else(|_| serde_json::json!([]));
    crate::dbx!(&state.pool, "insert into media_items (id, backend_id, backend_item_id, kind, title, artists, album, album_id, duration_seconds, artwork_url, metadata)
         values ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11)
         on conflict (backend_id, backend_item_id, kind) do update set
           title = excluded.title,
           artists = excluded.artists,
           album = excluded.album,
           album_id = excluded.album_id,
           duration_seconds = excluded.duration_seconds,
           artwork_url = excluded.artwork_url,
           metadata = excluded.metadata,
           updated_at = now()
         returning id", (sql, db) => async move {
        let row = sqlx::query(sql)
            .bind(Uuid::new_v4())
            .bind(backend_id)
            .bind(&item.backend_item_id)
            .bind(&item.kind)
            .bind(&item.title)
            .bind(artists_json)
            .bind(&item.album)
            .bind(&item.album_id)
            .bind(item.duration_seconds)
            .bind(&artwork_url)
            .bind(&item.metadata)
            .fetch_one(db)
            .await?;
        Ok::<_, crate::error::ApiError>(row.get::<Uuid, _>("id"))
    })
}

pub async fn upsert_external_input(
    state: &AppState,
    input: ExternalMediaItemInput,
) -> ApiResult<Uuid> {
    let backend_id = input.backend_id;
    let backend_exists = crate::dbx!(&state.pool, "select 1 from backends where id = $1", (sql, db) => async move {
        sqlx::query(sql)
            .bind(backend_id)
            .fetch_optional(db)
            .await
            .map(|row| row.is_some())
    })?;
    if !backend_exists {
        return Err(ApiError::bad_request("Unknown media backend"));
    }
    let item = input_to_external(input);
    upsert_media(state, backend_id, &item).await
}

pub async fn get_media(state: &AppState, id: Uuid) -> ApiResult<MediaItem> {
    crate::dbx!(&state.pool, "select * from media_items where id = $1", (sql, db) => async move {
        let row = sqlx::query(sql)
            .bind(id)
            .fetch_optional(db)
            .await?
            .ok_or_else(|| ApiError::not_found("Media item"))?;
        media_from_row(&row)
    })
}

pub async fn media_by_ids(state: &AppState, ids: &[Uuid]) -> ApiResult<Vec<MediaItem>> {
    if ids.is_empty() {
        return Ok(Vec::new());
    }
    let placeholders: Vec<String> = (1..=ids.len()).map(|i| format!("${i}")).collect();
    let query_text = format!(
        "select * from media_items where id in ({})",
        placeholders.join(",")
    );
    crate::dbx!(&state.pool, query_text, (sql, db) => async move {
        let mut query = sqlx::query(sql);
        for id in ids {
            query = query.bind(*id);
        }
        let rows = query.fetch_all(db).await?;
        let mut items = Vec::new();
        for row in rows {
            items.push(media_from_row(&row)?);
        }
        items.sort_by_key(|item| {
            ids.iter()
                .position(|id| *id == item.id)
                .unwrap_or(usize::MAX)
        });
        Ok::<_, ApiError>(items)
    })
}

pub async fn add_favorite(
    state: &AppState,
    user_id: Uuid,
    input: ExternalMediaItemInput,
) -> ApiResult<MediaItem> {
    let media_id = upsert_external_input(state, input).await?;
    crate::dbx!(&state.pool, "insert into favorites (user_id, media_id) values ($1,$2) on conflict do nothing", (sql, db) => async move {
        sqlx::query(sql)
            .bind(user_id)
            .bind(media_id)
            .execute(db)
            .await?;
        Ok::<_, ApiError>(())
    })?;
    get_media(state, media_id).await
}

pub async fn remove_favorite(state: &AppState, user_id: Uuid, media_id: Uuid) -> ApiResult<()> {
    crate::dbx!(&state.pool, "delete from favorites where user_id = $1 and media_id = $2", (sql, db) => async move {
        sqlx::query(sql)
            .bind(user_id)
            .bind(media_id)
            .execute(db)
            .await?;
        Ok::<_, ApiError>(())
    })?;
    Ok(())
}

pub async fn favorites(
    state: &AppState,
    user_id: Uuid,
    offset: i64,
    limit: i64,
) -> ApiResult<Page<MediaItem>> {
    crate::dbx!(&state.pool, "select m.* from favorites f join media_items m on m.id = f.media_id where f.user_id = $1 order by f.created_at desc limit $3 offset $2", (sql, db) => async move {
        let rows = sqlx::query(sql)
            .bind(user_id)
            .bind(offset)
            .bind(limit + 1)
            .fetch_all(db)
            .await?;
        page_from_rows(rows, offset, limit)
    })
}

fn page_from_rows<R>(rows: Vec<R>, offset: i64, limit: i64) -> ApiResult<Page<MediaItem>>
where
    for<'c> &'c str: sqlx::ColumnIndex<R>,
    R: sqlx::Row,
    for<'d> Uuid: sqlx::Decode<'d, R::Database> + sqlx::Type<R::Database>,
    for<'d> String: sqlx::Decode<'d, R::Database> + sqlx::Type<R::Database>,
    for<'d> Option<String>: sqlx::Decode<'d, R::Database> + sqlx::Type<R::Database>,
    for<'d> Option<i32>: sqlx::Decode<'d, R::Database> + sqlx::Type<R::Database>,
    for<'d> Value: sqlx::Decode<'d, R::Database> + sqlx::Type<R::Database>,
{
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
    let id = Uuid::new_v4();
    crate::dbx!(&state.pool, "insert into playlists (id, owner_id, title, description) values ($1,$2,$3,$4)", (sql, db) => async move {
        sqlx::query(sql)
            .bind(id)
            .bind(user_id)
            .bind(title)
            .bind(description)
            .execute(db)
            .await?;
        Ok::<_, ApiError>(())
    })?;
    get_playlist(state, user_id, id).await
}

pub async fn get_playlist(state: &AppState, user_id: Uuid, id: Uuid) -> ApiResult<Playlist> {
    crate::dbx!(&state.pool, "select p.*, count(i.media_id) as item_count from playlists p left join playlist_items i on i.playlist_id = p.id where p.id = $1 and p.owner_id = $2 group by p.id", (sql, db) => async move {
        let row = sqlx::query(sql)
            .bind(id)
            .bind(user_id)
            .fetch_optional(db)
            .await?
            .ok_or_else(|| ApiError::not_found("Playlist"))?;
        playlist_from_row(&row)
    })
}

fn playlist_from_row<R>(row: &R) -> ApiResult<Playlist>
where
    for<'c> &'c str: sqlx::ColumnIndex<R>,
    R: sqlx::Row,
    for<'d> Uuid: sqlx::Decode<'d, R::Database> + sqlx::Type<R::Database>,
    for<'d> String: sqlx::Decode<'d, R::Database> + sqlx::Type<R::Database>,
    for<'d> Option<String>: sqlx::Decode<'d, R::Database> + sqlx::Type<R::Database>,
    for<'d> i64: sqlx::Decode<'d, R::Database> + sqlx::Type<R::Database>,
    for<'d> DateTime<Utc>: sqlx::Decode<'d, R::Database> + sqlx::Type<R::Database>,
{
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
    crate::dbx!(&state.pool, "select p.*, count(i.media_id) as item_count from playlists p left join playlist_items i on i.playlist_id = p.id where p.owner_id = $1 group by p.id order by p.updated_at desc", (sql, db) => async move {
        let rows = sqlx::query(sql)
            .bind(user_id)
            .fetch_all(db)
            .await?;
        rows.iter()
            .map(playlist_from_row)
            .collect::<ApiResult<Vec<Playlist>>>()
    })
}

pub async fn update_playlist(
    state: &AppState,
    user_id: Uuid,
    id: Uuid,
    title: &str,
    description: Option<&str>,
) -> ApiResult<Playlist> {
    let affected = crate::dbx!(&state.pool, "update playlists set title = $3, description = $4, updated_at = now() where id = $1 and owner_id = $2", (sql, db) => async move {
        sqlx::query(sql)
            .bind(id)
            .bind(user_id)
            .bind(title)
            .bind(description)
            .execute(db)
            .await
            .map(|result| result.rows_affected())
    })?;
    if affected == 0 {
        return Err(ApiError::not_found("Playlist"));
    }
    get_playlist(state, user_id, id).await
}

pub async fn delete_playlist(state: &AppState, user_id: Uuid, id: Uuid) -> ApiResult<()> {
    let affected = crate::dbx!(&state.pool, "delete from playlists where id = $1 and owner_id = $2", (sql, db) => async move {
        sqlx::query(sql)
            .bind(id)
            .bind(user_id)
            .execute(db)
            .await
            .map(|result| result.rows_affected())
    })?;
    if affected == 0 {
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
    crate::dbx!(&state.pool, "select m.* from playlist_items i join media_items m on m.id = i.media_id where i.playlist_id = $1 order by i.position asc, i.added_at asc limit $3 offset $2", (sql, db) => async move {
        let rows = sqlx::query(sql)
            .bind(playlist_id)
            .bind(offset)
            .bind(limit + 1)
            .fetch_all(db)
            .await?;
        page_from_rows(rows, offset, limit)
    })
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
            crate::dbx!(&state.pool, "select coalesce(max(position), 0) + 10 as position from playlist_items where playlist_id = $1", (sql, db) => async move {
                sqlx::query(sql)
                    .bind(playlist_id)
                    .fetch_one(db)
                    .await
                    .map(|row| row.get::<i32, _>("position"))
            })?
        }
    };
    crate::dbx!(&state.pool, "insert into playlist_items (playlist_id, media_id, position, added_by) values ($1,$2,$3,$4) on conflict (playlist_id, media_id) do update set position = excluded.position", (sql, db) => async move {
        sqlx::query(sql)
            .bind(playlist_id)
            .bind(media_id)
            .bind(position)
            .bind(user_id)
            .execute(db)
            .await?;
        Ok::<_, ApiError>(())
    })?;
    crate::dbx!(&state.pool, "update playlists set updated_at = now() where id = $1", (sql, db) => async move {
        sqlx::query(sql)
            .bind(playlist_id)
            .execute(db)
            .await?;
        Ok::<_, ApiError>(())
    })?;
    get_media(state, media_id).await
}

pub async fn remove_playlist_item(
    state: &AppState,
    user_id: Uuid,
    playlist_id: Uuid,
    media_id: Uuid,
) -> ApiResult<()> {
    get_playlist(state, user_id, playlist_id).await?;
    crate::dbx!(&state.pool, "delete from playlist_items where playlist_id = $1 and media_id = $2", (sql, db) => async move {
        sqlx::query(sql)
            .bind(playlist_id)
            .bind(media_id)
            .execute(db)
            .await?;
        Ok::<_, ApiError>(())
    })?;
    crate::dbx!(&state.pool, "update playlists set updated_at = now() where id = $1", (sql, db) => async move {
        sqlx::query(sql)
            .bind(playlist_id)
            .execute(db)
            .await?;
        Ok::<_, ApiError>(())
    })?;
    Ok(())
}

pub async fn add_history(
    state: &AppState,
    user_id: Uuid,
    input: crate::models::HistoryInput,
) -> ApiResult<()> {
    let media_id = upsert_external_input(state, input.media).await?;
    crate::dbx!(&state.pool, "insert into history (id, user_id, media_id, played_at, position_ms, device_id) values ($1,$2,$3,coalesce($4, now()),$5,$6)", (sql, db) => async move {
        sqlx::query(sql)
            .bind(Uuid::new_v4())
            .bind(user_id)
            .bind(media_id)
            .bind(input.played_at)
            .bind(input.position_ms)
            .bind(input.device_id)
            .execute(db)
            .await?;
        Ok::<_, ApiError>(())
    })?;
    Ok(())
}

pub async fn history(
    state: &AppState,
    user_id: Uuid,
    offset: i64,
    limit: i64,
) -> ApiResult<Page<HistoryEntry>> {
    crate::dbx!(&state.pool, "select h.id as history_entry_id, h.played_at, h.position_ms, h.device_id, m.* from history h join media_items m on m.id = h.media_id where h.user_id = $1 order by h.played_at desc limit $3 offset $2", (sql, db) => async move {
        let rows = sqlx::query(sql)
            .bind(user_id)
            .bind(offset)
            .bind(limit + 1)
            .fetch_all(db)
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
        Ok::<_, ApiError>(Page {
            items,
            next_cursor: has_more.then(|| (offset + limit).to_string()),
        })
    })
}

pub async fn put_progress(
    state: &AppState,
    user_id: Uuid,
    input: crate::models::ProgressInput,
) -> ApiResult<()> {
    let media_id = upsert_external_input(state, input.media).await?;
    crate::dbx!(&state.pool, "insert into playback_progress (user_id, media_id, position_ms, duration_ms, device_id) values ($1,$2,$3,$4,$5)
         on conflict (user_id, media_id) do update set position_ms = excluded.position_ms, duration_ms = excluded.duration_ms, device_id = excluded.device_id, updated_at = now()", (sql, db) => async move {
        sqlx::query(sql)
            .bind(user_id)
            .bind(media_id)
            .bind(input.position_ms.max(0))
            .bind(input.duration_ms)
            .bind(input.device_id)
            .execute(db)
            .await?;
        Ok::<_, ApiError>(())
    })?;
    Ok(())
}

pub async fn progress(
    state: &AppState,
    user_id: Uuid,
    offset: i64,
    limit: i64,
) -> ApiResult<Page<ProgressEntry>> {
    crate::dbx!(&state.pool, "select p.position_ms, p.duration_ms, p.device_id, p.updated_at, m.* from playback_progress p join media_items m on m.id = p.media_id where p.user_id = $1 order by p.updated_at desc limit $3 offset $2", (sql, db) => async move {
        let rows = sqlx::query(sql)
            .bind(user_id)
            .bind(offset)
            .bind(limit + 1)
            .fetch_all(db)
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
        Ok::<_, ApiError>(Page {
            items,
            next_cursor: has_more.then(|| (offset + limit).to_string()),
        })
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
    let ids_json = serde_json::to_value(&ids).unwrap_or_else(|_| serde_json::json!([]));
    let queue_device_id = input.device_id.clone();
    crate::dbx!(&state.pool, "insert into queues (user_id, device_id, media_ids, current_index, position_ms) values ($1,$2,$3,$4,$5)
         on conflict (user_id, device_id) do update set media_ids = excluded.media_ids, current_index = excluded.current_index, position_ms = excluded.position_ms, updated_at = now()", (sql, db) => async move {
        sqlx::query(sql)
            .bind(user_id)
            .bind(&queue_device_id)
            .bind(ids_json)
            .bind(input.current_index)
            .bind(input.position_ms)
            .execute(db)
            .await?;
        Ok::<_, ApiError>(())
    })?;
    get_queue(state, user_id, &input.device_id).await
}

pub async fn get_queue(state: &AppState, user_id: Uuid, device_id: &str) -> ApiResult<QueueState> {
    let device_id = device_id.to_string();
    let (ids, device_id, current_index, position_ms, updated_at) = crate::dbx!(&state.pool, "select * from queues where user_id = $1 and device_id = $2", (sql, db) => {
        let device_id = device_id.clone();
        async move {
            let row = sqlx::query(sql)
                .bind(user_id)
                .bind(&device_id)
                .fetch_optional(db)
                .await?
                .ok_or_else(|| ApiError::not_found("Queue"))?;
            let ids: Vec<Uuid> = serde_json::from_value(
                row.try_get::<Value, _>("media_ids")
                    .map_err(ApiError::from)?,
            )
            .unwrap_or_default();
            Ok::<_, ApiError>((
                ids,
                row.try_get::<String, _>("device_id").map_err(ApiError::from)?,
                row.try_get::<i32, _>("current_index").map_err(ApiError::from)?,
                row.try_get::<i64, _>("position_ms").map_err(ApiError::from)?,
                row.try_get::<DateTime<Utc>, _>("updated_at").map_err(ApiError::from)?,
            ))
        }
    })?;
    Ok(QueueState {
        device_id,
        media: media_by_ids(state, &ids).await?,
        current_index,
        position_ms,
        updated_at,
    })
}

pub async fn put_download(
    state: &AppState,
    user_id: Uuid,
    input: crate::models::DownloadInput,
) -> ApiResult<()> {
    let media_id = upsert_external_input(state, input.media).await?;
    crate::dbx!(&state.pool, "insert into download_records (user_id, device_id, media_id, state, file_size) values ($1,$2,$3,$4,$5)
         on conflict (user_id, device_id, media_id) do update set state = excluded.state, file_size = excluded.file_size, updated_at = now()", (sql, db) => async move {
        sqlx::query(sql)
            .bind(user_id)
            .bind(&input.device_id)
            .bind(media_id)
            .bind(&input.state)
            .bind(input.file_size)
            .execute(db)
            .await?;
        Ok::<_, ApiError>(())
    })?;
    Ok(())
}

pub async fn downloads(
    state: &AppState,
    user_id: Uuid,
    device_id: Option<&str>,
) -> ApiResult<Vec<DownloadRecord>> {
    let device_id = device_id.map(str::to_string);
    crate::dbx!(&state.pool, "select d.device_id, d.state, d.file_size, d.updated_at, m.* from download_records d join media_items m on m.id = d.media_id where d.user_id = $1 and ($2 is null or d.device_id = $2) order by d.updated_at desc", (sql, db) => async move {
        let rows = sqlx::query(sql)
            .bind(user_id)
            .bind(&device_id)
            .fetch_all(db)
            .await?;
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
        Ok::<_, ApiError>(out)
    })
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
