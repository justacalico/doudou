use axum::extract::{Path, Query, State};
use axum::http::StatusCode;
use axum::Json;
use serde::Deserialize;
use uuid::Uuid;

use crate::adapters::adapter_for;
use crate::auth::AuthUser;
use crate::backend_store::{default_backend_record, get_backend_record};
use crate::error::{ApiError, ApiResult};
use crate::library_store::upsert_media;
use crate::models::{BackendRecord, ExternalMediaItem, MediaItem, Page, SearchResults};
use crate::state::AppState;

#[derive(Debug, Deserialize)]
pub struct CatalogQuery {
    pub backend_id: Option<Uuid>,
    pub cursor: Option<String>,
    pub limit: Option<i64>,
}

#[derive(Debug, Deserialize)]
pub struct SearchQuery {
    pub q: String,
    pub backend_id: Option<Uuid>,
    pub cursor: Option<String>,
    pub limit: Option<i64>,
}

fn pagination(cursor: &Option<String>, limit: Option<i64>) -> ApiResult<(i64, i64)> {
    let offset = match cursor.as_deref() {
        None | Some("") => 0,
        Some(value) => value
            .parse::<i64>()
            .map_err(|_| ApiError::bad_request("Invalid cursor"))?,
    };
    if offset < 0 {
        return Err(ApiError::bad_request("Invalid cursor"));
    }
    Ok((offset, limit.unwrap_or(50).clamp(1, 200)))
}

async fn backend(state: &AppState, backend_id: Option<Uuid>) -> ApiResult<BackendRecord> {
    match backend_id {
        Some(id) => get_backend_record(state, id).await,
        None => default_backend_record(state).await,
    }
}

async fn persist_items(
    state: &AppState,
    backend_id: Uuid,
    items: Vec<ExternalMediaItem>,
) -> ApiResult<Vec<MediaItem>> {
    let mut out = Vec::new();
    for item in items {
        let id = upsert_media(state, backend_id, &item).await?;
        out.push(crate::library_store::get_media(state, id).await?);
    }
    Ok(out)
}

fn page_slice(items: Vec<MediaItem>, offset: i64, limit: i64) -> Page<MediaItem> {
    let start = offset.max(0) as usize;
    let end = (start + limit as usize).min(items.len());
    let slice = if start >= items.len() {
        Vec::new()
    } else {
        items[start..end].to_vec()
    };
    Page {
        items: slice,
        next_cursor: (end < items.len()).then(|| (offset + limit).to_string()),
    }
}

pub async fn search(
    State(state): State<AppState>,
    _auth: AuthUser,
    Query(query): Query<SearchQuery>,
) -> ApiResult<Json<SearchResults>> {
    if query.q.trim().is_empty() {
        return Err(ApiError::bad_request("Search query is required"));
    }
    let (offset, limit) = pagination(&query.cursor, query.limit)?;
    let backend = backend(&state, query.backend_id).await?;
    let adapter = adapter_for(backend.backend.kind);
    let results = adapter
        .search(&state.http, &backend, query.q.trim(), limit * 3)
        .await
        .map_err(|_| {
            ApiError::new(
                StatusCode::BAD_GATEWAY,
                "backend_unavailable",
                "Upstream backend request failed",
            )
        })?;
    let songs = persist_items(&state, backend.backend.id, results.songs).await?;
    let albums = persist_items(&state, backend.backend.id, results.albums).await?;
    let artists = persist_items(&state, backend.backend.id, results.artists).await?;
    Ok(Json(SearchResults {
        songs: page_slice(songs, offset, limit),
        albums: page_slice(albums, offset, limit),
        artists: page_slice(artists, offset, limit),
    }))
}

pub async fn library(
    State(state): State<AppState>,
    _auth: AuthUser,
    Path(kind): Path<String>,
    Query(query): Query<CatalogQuery>,
) -> ApiResult<Json<Page<MediaItem>>> {
    if !matches!(kind.as_str(), "songs" | "albums" | "artists") {
        return Err(ApiError::not_found("Catalog collection"));
    }
    let (offset, limit) = pagination(&query.cursor, query.limit)?;
    let backend = backend(&state, query.backend_id).await?;
    let adapter = adapter_for(backend.backend.kind);
    let items = adapter
        .library(&state.http, &backend, &kind, limit, offset)
        .await
        .map_err(|_| {
            ApiError::new(
                StatusCode::BAD_GATEWAY,
                "backend_unavailable",
                "Upstream backend request failed",
            )
        })?;
    let items = persist_items(&state, backend.backend.id, items).await?;
    let next_cursor = (items.len() as i64 == limit).then(|| (offset + limit).to_string());
    Ok(Json(Page { items, next_cursor }))
}

pub async fn album_tracks(
    State(state): State<AppState>,
    _auth: AuthUser,
    Path(backend_item_id): Path<String>,
    Query(query): Query<CatalogQuery>,
) -> ApiResult<Json<Vec<MediaItem>>> {
    let backend = backend(&state, query.backend_id).await?;
    let adapter = adapter_for(backend.backend.kind);
    let items = adapter
        .album_tracks(&state.http, &backend, &backend_item_id)
        .await
        .map_err(|_| {
            ApiError::new(
                StatusCode::BAD_GATEWAY,
                "backend_unavailable",
                "Upstream backend request failed",
            )
        })?;
    Ok(Json(
        persist_items(&state, backend.backend.id, items).await?,
    ))
}
