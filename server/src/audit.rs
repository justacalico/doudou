use serde_json::Value;
use uuid::Uuid;

use crate::error::ApiResult;
use crate::state::AppState;

pub async fn audit(
    state: &AppState,
    actor_id: Option<Uuid>,
    action: &str,
    target: Option<&str>,
    details: Value,
) -> ApiResult<()> {
    sqlx::query("insert into audit_log (actor_id, action, target, details) values ($1,$2,$3,$4)")
        .bind(actor_id)
        .bind(action)
        .bind(target)
        .bind(details)
        .execute(&state.pool)
        .await?;
    Ok(())
}
