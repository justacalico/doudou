use chrono::{DateTime, Utc};
use serde::Serialize;
use serde_json::Value;
use sqlx::Row;
use uuid::Uuid;

use crate::error::{ApiError, ApiResult};
use crate::state::AppState;

#[derive(Clone, Debug, Serialize)]
pub struct EventMessage {
    pub revision: i64,
    #[serde(skip)]
    pub user_id: Option<Uuid>,
    pub aggregate: String,
    pub aggregate_id: Option<String>,
    pub payload: Value,
    pub created_at: DateTime<Utc>,
}

pub async fn record_event(
    state: &AppState,
    user_id: Option<Uuid>,
    aggregate: &str,
    aggregate_id: Option<&str>,
    payload: Value,
) -> ApiResult<i64> {
    let insert_payload = payload.clone();
    let (revision, created_at) = crate::dbx!(&state.pool, "insert into events (user_id, aggregate, aggregate_id, payload) values ($1,$2,$3,$4) returning id, created_at", (sql, db) => async move {
        let row = sqlx::query(sql)
            .bind(user_id)
            .bind(aggregate)
            .bind(aggregate_id)
            .bind(insert_payload)
            .fetch_one(db)
            .await?;
        let revision: i64 = row.get("id");
        let created_at: DateTime<Utc> = row.get("created_at");
        Ok::<_, ApiError>((revision, created_at))
    })?;
    let _ = state.events.send(EventMessage {
        revision,
        user_id,
        aggregate: aggregate.to_string(),
        aggregate_id: aggregate_id.map(str::to_string),
        payload,
        created_at,
    });
    Ok(revision)
}
