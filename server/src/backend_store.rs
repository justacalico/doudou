use serde_json::Value;
use sqlx::postgres::PgRow;
use sqlx::Row;
use uuid::Uuid;

use crate::adapters::adapter_for;
use crate::error::{ApiError, ApiResult};
use crate::models::{Backend, BackendInput, BackendKind, BackendRecord};
use crate::state::AppState;

fn backend_kind_value(kind: BackendKind) -> &'static str {
    kind.as_str()
}

pub fn backend_from_row(row: &PgRow) -> ApiResult<BackendRecord> {
    let kind_text: String = row.try_get("kind").map_err(ApiError::from)?;
    let kind =
        BackendKind::parse(&kind_text).ok_or_else(|| ApiError::internal("unknown backend kind"))?;
    let capabilities: Vec<String> = serde_json::from_value(
        row.try_get::<Value, _>("capabilities")
            .map_err(ApiError::from)?,
    )
    .unwrap_or_default();
    Ok(BackendRecord {
        backend: Backend {
            id: row.try_get("id").map_err(ApiError::from)?,
            name: row.try_get("name").map_err(ApiError::from)?,
            kind,
            base_url: row.try_get("base_url").map_err(ApiError::from)?,
            username: row.try_get("username").map_err(ApiError::from)?,
            enabled: row.try_get("enabled").map_err(ApiError::from)?,
            capabilities,
            created_at: row.try_get("created_at").map_err(ApiError::from)?,
            updated_at: row.try_get("updated_at").map_err(ApiError::from)?,
        },
        secret: row.try_get("secret").map_err(ApiError::from)?,
    })
}

pub fn validate_backend_input(input: &BackendInput) -> ApiResult<()> {
    if input.name.trim().is_empty() {
        return Err(ApiError::bad_request("Backend name is required"));
    }
    if input.kind != BackendKind::YoutubeMusic {
        let base_url = input.base_url.as_deref().unwrap_or("");
        if !(base_url.starts_with("https://") || base_url.starts_with("http://")) {
            return Err(ApiError::bad_request(
                "Backend URL must start with http:// or https://",
            ));
        }
    }
    Ok(())
}

pub async fn create_backend(
    state: &AppState,
    actor: Uuid,
    input: BackendInput,
) -> ApiResult<Backend> {
    validate_backend_input(&input)?;
    let capabilities = adapter_for(input.kind).capabilities();
    let row = sqlx::query(
        "insert into backends (name, kind, base_url, username, secret, enabled, capabilities, created_by) values ($1,$2,$3,$4,$5,$6,$7,$8) returning *",
    )
    .bind(input.name.trim())
    .bind(backend_kind_value(input.kind))
    .bind(input.base_url.unwrap_or_default().trim_end_matches('/'))
    .bind(input.username)
    .bind(input.secret)
    .bind(input.enabled.unwrap_or(true))
    .bind(serde_json::to_value(capabilities).unwrap_or_else(|_| serde_json::json!([])))
    .bind(actor)
    .fetch_one(&state.pool)
    .await?;
    Ok(backend_from_row(&row)?.backend)
}

pub async fn update_backend(state: &AppState, id: Uuid, input: BackendInput) -> ApiResult<Backend> {
    validate_backend_input(&input)?;
    let existing = get_backend_record(state, id).await?;
    let capabilities = adapter_for(input.kind).capabilities();
    let row = sqlx::query(
        "update backends set name=$2, kind=$3, base_url=$4, username=$5, secret=coalesce($6, secret), enabled=$7, capabilities=$8, updated_at=now() where id=$1 returning *",
    )
    .bind(id)
    .bind(input.name.trim())
    .bind(backend_kind_value(input.kind))
    .bind(input.base_url.unwrap_or_default().trim_end_matches('/'))
    .bind(input.username.or(existing.backend.username))
    .bind(input.secret)
    .bind(input.enabled.unwrap_or(existing.backend.enabled))
    .bind(serde_json::to_value(capabilities).unwrap_or_else(|_| serde_json::json!([])))
    .fetch_one(&state.pool)
    .await?;
    Ok(backend_from_row(&row)?.backend)
}

pub async fn list_backends(state: &AppState, include_disabled: bool) -> ApiResult<Vec<Backend>> {
    let rows = if include_disabled {
        sqlx::query("select * from backends order by name")
            .fetch_all(&state.pool)
            .await?
    } else {
        sqlx::query("select * from backends where enabled order by name")
            .fetch_all(&state.pool)
            .await?
    };
    rows.iter()
        .map(|row| Ok(backend_from_row(row)?.backend))
        .collect()
}

pub async fn get_backend_record(state: &AppState, id: Uuid) -> ApiResult<BackendRecord> {
    let row = sqlx::query("select * from backends where id = $1")
        .bind(id)
        .fetch_optional(&state.pool)
        .await?
        .ok_or_else(|| ApiError::not_found("Backend"))?;
    backend_from_row(&row)
}

pub async fn default_backend_record(state: &AppState) -> ApiResult<BackendRecord> {
    let row = sqlx::query("select * from backends where enabled order by created_at limit 1")
        .fetch_optional(&state.pool)
        .await?
        .ok_or_else(|| ApiError::not_found("Enabled backend"))?;
    backend_from_row(&row)
}

pub async fn delete_backend(state: &AppState, id: Uuid) -> ApiResult<()> {
    let result = sqlx::query("delete from backends where id = $1")
        .bind(id)
        .execute(&state.pool)
        .await?;
    if result.rows_affected() == 0 {
        return Err(ApiError::not_found("Backend"));
    }
    Ok(())
}
