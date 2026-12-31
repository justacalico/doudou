use chrono::{DateTime, Utc};
use serde_json::Value;

use uuid::Uuid;

use crate::adapters::adapter_for;
use crate::error::{ApiError, ApiResult};
use crate::models::{Backend, BackendInput, BackendKind, BackendRecord};
use crate::state::AppState;

fn backend_kind_value(kind: BackendKind) -> &'static str {
    kind.as_str()
}

pub fn backend_from_row<R>(row: &R) -> ApiResult<BackendRecord>
where
    for<'c> &'c str: sqlx::ColumnIndex<R>,
    R: sqlx::Row,
    for<'d> Uuid: sqlx::Decode<'d, R::Database> + sqlx::Type<R::Database>,
    for<'d> String: sqlx::Decode<'d, R::Database> + sqlx::Type<R::Database>,
    for<'d> Option<String>: sqlx::Decode<'d, R::Database> + sqlx::Type<R::Database>,
    for<'d> bool: sqlx::Decode<'d, R::Database> + sqlx::Type<R::Database>,
    for<'d> DateTime<Utc>: sqlx::Decode<'d, R::Database> + sqlx::Type<R::Database>,
    for<'d> Value: sqlx::Decode<'d, R::Database> + sqlx::Type<R::Database>,
{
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
    crate::dbx!(&state.pool, "insert into backends (id, name, kind, base_url, username, secret, enabled, capabilities, created_by) values ($1,$2,$3,$4,$5,$6,$7,$8,$9) returning *", (sql, db) => async move {
        let row = sqlx::query(sql)
            .bind(Uuid::new_v4())
            .bind(input.name.trim())
            .bind(backend_kind_value(input.kind))
            .bind(input.base_url.unwrap_or_default().trim_end_matches('/'))
            .bind(input.username)
            .bind(input.secret)
            .bind(input.enabled.unwrap_or(true))
            .bind(serde_json::to_value(capabilities).unwrap_or_else(|_| serde_json::json!([])))
            .bind(actor)
            .fetch_one(db)
            .await?;
        Ok::<_, ApiError>(backend_from_row(&row)?.backend)
    })
}

pub async fn update_backend(state: &AppState, id: Uuid, input: BackendInput) -> ApiResult<Backend> {
    validate_backend_input(&input)?;
    let existing = get_backend_record(state, id).await?;
    let capabilities = adapter_for(input.kind).capabilities();
    crate::dbx!(&state.pool, "update backends set name=$2, kind=$3, base_url=$4, username=$5, secret=coalesce($6, secret), enabled=$7, capabilities=$8, updated_at=now() where id=$1 returning *", (sql, db) => async move {
        let row = sqlx::query(sql)
            .bind(id)
            .bind(input.name.trim())
            .bind(backend_kind_value(input.kind))
            .bind(input.base_url.unwrap_or_default().trim_end_matches('/'))
            .bind(input.username.or(existing.backend.username))
            .bind(input.secret)
            .bind(input.enabled.unwrap_or(existing.backend.enabled))
            .bind(serde_json::to_value(capabilities).unwrap_or_else(|_| serde_json::json!([])))
            .fetch_one(db)
            .await?;
        Ok::<_, ApiError>(backend_from_row(&row)?.backend)
    })
}

pub async fn list_backends(state: &AppState, include_disabled: bool) -> ApiResult<Vec<Backend>> {
    let query_text = if include_disabled {
        "select * from backends order by name"
    } else {
        "select * from backends where enabled order by name"
    };
    crate::dbx!(&state.pool, query_text, (sql, db) => async move {
        let rows = sqlx::query(sql).fetch_all(db).await?;
        rows.iter()
            .map(|row| Ok(backend_from_row(row)?.backend))
            .collect::<ApiResult<Vec<Backend>>>()
    })
}

pub async fn get_backend_record(state: &AppState, id: Uuid) -> ApiResult<BackendRecord> {
    crate::dbx!(&state.pool, "select * from backends where id = $1", (sql, db) => async move {
        let row = sqlx::query(sql)
            .bind(id)
            .fetch_optional(db)
            .await?
            .ok_or_else(|| ApiError::not_found("Backend"))?;
        backend_from_row(&row)
    })
}

pub async fn default_backend_record(state: &AppState) -> ApiResult<BackendRecord> {
    crate::dbx!(&state.pool, "select * from backends where enabled order by created_at limit 1", (sql, db) => async move {
        let row = sqlx::query(sql)
            .fetch_optional(db)
            .await?
            .ok_or_else(|| ApiError::not_found("Enabled backend"))?;
        backend_from_row(&row)
    })
}

pub async fn delete_backend(state: &AppState, id: Uuid) -> ApiResult<()> {
    let affected = crate::dbx!(&state.pool, "delete from backends where id = $1", (sql, db) => async move {
        sqlx::query(sql)
            .bind(id)
            .execute(db)
            .await
            .map(|result| result.rows_affected())
    })?;
    if affected == 0 {
        return Err(ApiError::not_found("Backend"));
    }
    Ok(())
}
