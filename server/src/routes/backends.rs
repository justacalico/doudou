use axum::extract::{Path, State};
use axum::http::StatusCode;
use axum::Json;
use uuid::Uuid;

use crate::adapters::adapter_for;
use crate::audit::audit;
use crate::auth::{require_admin, AuthUser};
use crate::backend_store::{
    create_backend, delete_backend, get_backend_record, list_backends, update_backend,
};
use crate::error::ApiResult;
use crate::models::{
    Backend, BackendInput, UpstreamPlaylist, UpstreamPlaylistInput, UpstreamPlaylistItemsInput,
};
use crate::state::AppState;

pub async fn list(State(state): State<AppState>, auth: AuthUser) -> ApiResult<Json<Vec<Backend>>> {
    let include_disabled = auth.user.role == crate::models::Role::Admin;
    Ok(Json(list_backends(&state, include_disabled).await?))
}

pub async fn create(
    State(state): State<AppState>,
    auth: AuthUser,
    Json(input): Json<BackendInput>,
) -> ApiResult<(StatusCode, Json<Backend>)> {
    require_admin(&auth)?;
    if input.kind != crate::models::BackendKind::YoutubeMusic {
        return Err(crate::error::ApiError::bad_request(
            "Only YouTube Music backends are supported",
        ));
    }
    let backend = create_backend(&state, auth.user.id, input).await?;
    audit(
        &state,
        Some(auth.user.id),
        "backends.create",
        Some(&backend.id.to_string()),
        serde_json::json!({"kind": backend.kind}),
    )
    .await?;
    Ok((StatusCode::CREATED, Json(backend)))
}

pub async fn update(
    State(state): State<AppState>,
    auth: AuthUser,
    Path(id): Path<Uuid>,
    Json(input): Json<BackendInput>,
) -> ApiResult<Json<Backend>> {
    require_admin(&auth)?;
    if input.kind != crate::models::BackendKind::YoutubeMusic {
        return Err(crate::error::ApiError::bad_request(
            "Only YouTube Music backends are supported",
        ));
    }
    let backend = update_backend(&state, id, input).await?;
    audit(
        &state,
        Some(auth.user.id),
        "backends.update",
        Some(&id.to_string()),
        serde_json::json!({"kind": backend.kind}),
    )
    .await?;
    Ok(Json(backend))
}

pub async fn remove(
    State(state): State<AppState>,
    auth: AuthUser,
    Path(id): Path<Uuid>,
) -> ApiResult<StatusCode> {
    require_admin(&auth)?;
    delete_backend(&state, id).await?;
    audit(
        &state,
        Some(auth.user.id),
        "backends.delete",
        Some(&id.to_string()),
        serde_json::json!({}),
    )
    .await?;
    Ok(StatusCode::NO_CONTENT)
}

pub async fn test_connection(
    State(state): State<AppState>,
    auth: AuthUser,
    Path(id): Path<Uuid>,
) -> ApiResult<Json<serde_json::Value>> {
    require_admin(&auth)?;
    let backend = get_backend_record(&state, id).await?;
    let adapter = adapter_for(backend.backend.kind);
    adapter
        .library(&state.http, &backend, "artists", 1, 0)
        .await
        .map_err(|_| {
            crate::error::ApiError::new(
                StatusCode::BAD_GATEWAY,
                "backend_unavailable",
                "Upstream backend request failed",
            )
        })?;
    Ok(Json(serde_json::json!({"ok": true})))
}

pub async fn create_upstream_playlist(
    State(state): State<AppState>,
    auth: AuthUser,
    Path(id): Path<Uuid>,
    Json(input): Json<UpstreamPlaylistInput>,
) -> ApiResult<(StatusCode, Json<UpstreamPlaylist>)> {
    if input.name.trim().is_empty() {
        return Err(crate::error::ApiError::bad_request(
            "Playlist name is required",
        ));
    }
    let backend = get_backend_record(&state, id).await?;
    let adapter = adapter_for(backend.backend.kind);
    let playlist_id = adapter
        .create_playlist(
            &state.http,
            &backend,
            input.name.trim(),
            &input.song_ids.unwrap_or_default(),
        )
        .await
        .map_err(|err| match err {
            crate::adapters::AdapterError::Unsupported => {
                crate::error::ApiError::conflict("This backend does not support playlist mutation")
            }
            other => crate::error::ApiError::new(
                StatusCode::BAD_GATEWAY,
                "backend_mutation_failed",
                other.to_string(),
            ),
        })?;
    audit(
        &state,
        Some(auth.user.id),
        "backends.playlist_create",
        Some(&id.to_string()),
        serde_json::json!({"upstream_playlist_id": playlist_id}),
    )
    .await?;
    Ok((
        StatusCode::CREATED,
        Json(UpstreamPlaylist { id: playlist_id }),
    ))
}

pub async fn remove_upstream_playlist_items(
    State(state): State<AppState>,
    auth: AuthUser,
    Path((id, playlist_id)): Path<(Uuid, String)>,
    Json(input): Json<UpstreamPlaylistItemsInput>,
) -> ApiResult<StatusCode> {
    if input.song_ids.is_empty() {
        return Err(crate::error::ApiError::bad_request(
            "At least one song is required",
        ));
    }
    let backend = get_backend_record(&state, id).await?;
    let adapter = adapter_for(backend.backend.kind);
    adapter
        .remove_playlist_items(&state.http, &backend, &playlist_id, &input.song_ids)
        .await
        .map_err(|err| match err {
            crate::adapters::AdapterError::Unsupported => {
                crate::error::ApiError::conflict("This backend does not support playlist mutation")
            }
            other => crate::error::ApiError::new(
                StatusCode::BAD_GATEWAY,
                "backend_mutation_failed",
                other.to_string(),
            ),
        })?;
    audit(
        &state,
        Some(auth.user.id),
        "backends.playlist_items_remove",
        Some(&id.to_string()),
        serde_json::json!({"upstream_playlist_id": playlist_id, "songs": input.song_ids.len()}),
    )
    .await?;
    Ok(StatusCode::NO_CONTENT)
}

pub async fn add_upstream_playlist_items(
    State(state): State<AppState>,
    auth: AuthUser,
    Path((id, playlist_id)): Path<(Uuid, String)>,
    Json(input): Json<UpstreamPlaylistItemsInput>,
) -> ApiResult<StatusCode> {
    if input.song_ids.is_empty() {
        return Err(crate::error::ApiError::bad_request(
            "At least one song is required",
        ));
    }
    let backend = get_backend_record(&state, id).await?;
    let adapter = adapter_for(backend.backend.kind);
    adapter
        .add_playlist_items(&state.http, &backend, &playlist_id, &input.song_ids)
        .await
        .map_err(|err| match err {
            crate::adapters::AdapterError::Unsupported => {
                crate::error::ApiError::conflict("This backend does not support playlist mutation")
            }
            other => crate::error::ApiError::new(
                StatusCode::BAD_GATEWAY,
                "backend_mutation_failed",
                other.to_string(),
            ),
        })?;
    audit(
        &state,
        Some(auth.user.id),
        "backends.playlist_items_add",
        Some(&id.to_string()),
        serde_json::json!({"upstream_playlist_id": playlist_id, "songs": input.song_ids.len()}),
    )
    .await?;
    Ok(StatusCode::NO_CONTENT)
}
