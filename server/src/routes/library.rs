use axum::extract::{Path, Query, State};
use axum::http::StatusCode;
use axum::Json;
use serde::Deserialize;
use sqlx::Row;
use uuid::Uuid;

use crate::auth::AuthUser;
use crate::error::{ApiError, ApiResult};
use crate::events::record_event;
use crate::library_store;
use crate::models::{
    CreatePlaylistRequest, DownloadInput, DownloadRecord, DownloadSummary, FavoriteInput,
    HistoryEntry, HistoryInput, MediaItem, Page, Playlist, PlaylistItemInput, ProgressEntry,
    ProgressInput, QueueInput, QueueState,
};
use crate::state::AppState;

#[derive(Debug, Deserialize)]
pub struct CursorQuery {
    pub cursor: Option<String>,
    pub limit: Option<i64>,
}

#[derive(Debug, Deserialize)]
pub struct DownloadQuery {
    pub device_id: Option<String>,
}

fn pagination(query: &CursorQuery) -> ApiResult<(i64, i64)> {
    let offset = match query.cursor.as_deref() {
        None | Some("") => 0,
        Some(value) => value
            .parse::<i64>()
            .map_err(|_| ApiError::bad_request("Invalid cursor"))?,
    };
    if offset < 0 {
        return Err(ApiError::bad_request("Invalid cursor"));
    }
    Ok((offset, query.limit.unwrap_or(50).clamp(1, 200)))
}

pub async fn favorites(
    State(state): State<AppState>,
    auth: AuthUser,
    Query(query): Query<CursorQuery>,
) -> ApiResult<Json<Page<MediaItem>>> {
    let (offset, limit) = pagination(&query)?;
    Ok(Json(
        library_store::favorites(&state, auth.user.id, offset, limit).await?,
    ))
}

pub async fn add_favorite(
    State(state): State<AppState>,
    auth: AuthUser,
    Json(input): Json<FavoriteInput>,
) -> ApiResult<(StatusCode, Json<MediaItem>)> {
    let media = library_store::add_favorite(&state, auth.user.id, input.media).await?;
    record_event(
        &state,
        Some(auth.user.id),
        "favorites",
        Some(&media.id.to_string()),
        serde_json::json!({"action":"add"}),
    )
    .await?;
    Ok((StatusCode::CREATED, Json(media)))
}

pub async fn remove_favorite(
    State(state): State<AppState>,
    auth: AuthUser,
    Path(media_id): Path<Uuid>,
) -> ApiResult<StatusCode> {
    library_store::remove_favorite(&state, auth.user.id, media_id).await?;
    record_event(
        &state,
        Some(auth.user.id),
        "favorites",
        Some(&media_id.to_string()),
        serde_json::json!({"action":"remove"}),
    )
    .await?;
    Ok(StatusCode::NO_CONTENT)
}

pub async fn playlists(
    State(state): State<AppState>,
    auth: AuthUser,
) -> ApiResult<Json<Vec<Playlist>>> {
    Ok(Json(library_store::playlists(&state, auth.user.id).await?))
}

pub async fn create_playlist(
    State(state): State<AppState>,
    auth: AuthUser,
    Json(input): Json<CreatePlaylistRequest>,
) -> ApiResult<(StatusCode, Json<Playlist>)> {
    if input.title.trim().is_empty() {
        return Err(ApiError::bad_request("Playlist title is required"));
    }
    let playlist = library_store::create_playlist(
        &state,
        auth.user.id,
        input.title.trim(),
        input.description.as_deref(),
    )
    .await?;
    record_event(
        &state,
        Some(auth.user.id),
        "playlists",
        Some(&playlist.id.to_string()),
        serde_json::json!({"action":"create"}),
    )
    .await?;
    Ok((StatusCode::CREATED, Json(playlist)))
}

pub async fn update_playlist(
    State(state): State<AppState>,
    auth: AuthUser,
    Path(id): Path<Uuid>,
    Json(input): Json<CreatePlaylistRequest>,
) -> ApiResult<Json<Playlist>> {
    if input.title.trim().is_empty() {
        return Err(ApiError::bad_request("Playlist title is required"));
    }
    let playlist = library_store::update_playlist(
        &state,
        auth.user.id,
        id,
        input.title.trim(),
        input.description.as_deref(),
    )
    .await?;
    record_event(
        &state,
        Some(auth.user.id),
        "playlists",
        Some(&id.to_string()),
        serde_json::json!({"action":"update"}),
    )
    .await?;
    Ok(Json(playlist))
}

pub async fn delete_playlist(
    State(state): State<AppState>,
    auth: AuthUser,
    Path(id): Path<Uuid>,
) -> ApiResult<StatusCode> {
    library_store::delete_playlist(&state, auth.user.id, id).await?;
    record_event(
        &state,
        Some(auth.user.id),
        "playlists",
        Some(&id.to_string()),
        serde_json::json!({"action":"delete"}),
    )
    .await?;
    Ok(StatusCode::NO_CONTENT)
}

pub async fn playlist_items(
    State(state): State<AppState>,
    auth: AuthUser,
    Path(id): Path<Uuid>,
    Query(query): Query<CursorQuery>,
) -> ApiResult<Json<Page<MediaItem>>> {
    let (offset, limit) = pagination(&query)?;
    Ok(Json(
        library_store::playlist_items(&state, auth.user.id, id, offset, limit).await?,
    ))
}

pub async fn add_playlist_item(
    State(state): State<AppState>,
    auth: AuthUser,
    Path(id): Path<Uuid>,
    Json(input): Json<PlaylistItemInput>,
) -> ApiResult<(StatusCode, Json<MediaItem>)> {
    let media =
        library_store::add_playlist_item(&state, auth.user.id, id, input.media, input.position)
            .await?;
    record_event(
        &state,
        Some(auth.user.id),
        "playlists",
        Some(&id.to_string()),
        serde_json::json!({"action":"add_item","media_id":media.id}),
    )
    .await?;
    Ok((StatusCode::CREATED, Json(media)))
}

pub async fn remove_playlist_item(
    State(state): State<AppState>,
    auth: AuthUser,
    Path((id, media_id)): Path<(Uuid, Uuid)>,
) -> ApiResult<StatusCode> {
    library_store::remove_playlist_item(&state, auth.user.id, id, media_id).await?;
    record_event(
        &state,
        Some(auth.user.id),
        "playlists",
        Some(&id.to_string()),
        serde_json::json!({"action":"remove_item","media_id":media_id}),
    )
    .await?;
    Ok(StatusCode::NO_CONTENT)
}

pub async fn add_history(
    State(state): State<AppState>,
    auth: AuthUser,
    Json(input): Json<HistoryInput>,
) -> ApiResult<StatusCode> {
    library_store::add_history(&state, auth.user.id, input).await?;
    record_event(
        &state,
        Some(auth.user.id),
        "history",
        None,
        serde_json::json!({"action":"add"}),
    )
    .await?;
    Ok(StatusCode::CREATED)
}

pub async fn history(
    State(state): State<AppState>,
    auth: AuthUser,
    Query(query): Query<CursorQuery>,
) -> ApiResult<Json<Page<HistoryEntry>>> {
    let (offset, limit) = pagination(&query)?;
    Ok(Json(
        library_store::history(&state, auth.user.id, offset, limit).await?,
    ))
}

pub async fn put_progress(
    State(state): State<AppState>,
    auth: AuthUser,
    Json(input): Json<ProgressInput>,
) -> ApiResult<StatusCode> {
    library_store::put_progress(&state, auth.user.id, input).await?;
    record_event(
        &state,
        Some(auth.user.id),
        "progress",
        None,
        serde_json::json!({"action":"put"}),
    )
    .await?;
    Ok(StatusCode::NO_CONTENT)
}

pub async fn progress(
    State(state): State<AppState>,
    auth: AuthUser,
    Query(query): Query<CursorQuery>,
) -> ApiResult<Json<Page<ProgressEntry>>> {
    let (offset, limit) = pagination(&query)?;
    Ok(Json(
        library_store::progress(&state, auth.user.id, offset, limit).await?,
    ))
}

pub async fn put_queue(
    State(state): State<AppState>,
    auth: AuthUser,
    Path(device_id): Path<String>,
    Json(mut input): Json<QueueInput>,
) -> ApiResult<Json<QueueState>> {
    input.device_id = device_id;
    let queue = library_store::put_queue(&state, auth.user.id, input).await?;
    record_event(
        &state,
        Some(auth.user.id),
        "queue",
        Some(&queue.device_id),
        serde_json::json!({"action":"put"}),
    )
    .await?;
    Ok(Json(queue))
}

pub async fn get_queue(
    State(state): State<AppState>,
    auth: AuthUser,
    Path(device_id): Path<String>,
) -> ApiResult<Json<QueueState>> {
    Ok(Json(
        library_store::get_queue(&state, auth.user.id, &device_id).await?,
    ))
}

pub async fn put_download(
    State(state): State<AppState>,
    auth: AuthUser,
    Json(input): Json<DownloadInput>,
) -> ApiResult<StatusCode> {
    library_store::put_download(&state, auth.user.id, input).await?;
    record_event(
        &state,
        Some(auth.user.id),
        "downloads",
        None,
        serde_json::json!({"action":"put"}),
    )
    .await?;
    Ok(StatusCode::NO_CONTENT)
}

pub async fn downloads(
    State(state): State<AppState>,
    auth: AuthUser,
    Query(query): Query<DownloadQuery>,
) -> ApiResult<Json<Vec<DownloadRecord>>> {
    Ok(Json(
        library_store::downloads(&state, auth.user.id, query.device_id.as_deref()).await?,
    ))
}

pub async fn download_summary(
    State(state): State<AppState>,
    auth: AuthUser,
    Query(query): Query<DownloadQuery>,
) -> ApiResult<Json<DownloadSummary>> {
    let row = if let Some(device_id) = query.device_id.as_deref() {
        sqlx::query(
            "select count(*)::bigint as total_records, count(*) filter (where state = 'complete')::bigint as complete_records, count(*) filter (where state = 'missing')::bigint as missing_records, coalesce(sum(file_size), 0)::bigint as total_bytes from download_records where user_id = $1 and device_id = $2",
        )
        .bind(auth.user.id)
        .bind(device_id)
        .fetch_one(&state.pool)
        .await?
    } else {
        sqlx::query(
            "select count(*)::bigint as total_records, count(*) filter (where state = 'complete')::bigint as complete_records, count(*) filter (where state = 'missing')::bigint as missing_records, coalesce(sum(file_size), 0)::bigint as total_bytes from download_records where user_id = $1",
        )
        .bind(auth.user.id)
        .fetch_one(&state.pool)
        .await?
    };
    Ok(Json(DownloadSummary {
        device_id: query.device_id,
        total_records: row.try_get("total_records").map_err(ApiError::from)?,
        complete_records: row.try_get("complete_records").map_err(ApiError::from)?,
        missing_records: row.try_get("missing_records").map_err(ApiError::from)?,
        total_bytes: row.try_get("total_bytes").map_err(ApiError::from)?,
    }))
}
