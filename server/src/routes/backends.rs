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
use crate::models::{Backend, BackendInput};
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
