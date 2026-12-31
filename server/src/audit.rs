use serde_json::Value;
use uuid::Uuid;

use crate::error::{ApiError, ApiResult};
use crate::state::AppState;

pub async fn audit(
    state: &AppState,
    actor_id: Option<Uuid>,
    action: &str,
    target: Option<&str>,
    details: Value,
) -> ApiResult<()> {
    crate::dbx!(&state.pool, "insert into audit_log (id, actor_id, action, target, details) values ($1,$2,$3,$4,$5)", (sql, db) => async move {
        sqlx::query(sql)
            .bind(Uuid::new_v4())
            .bind(actor_id)
            .bind(action)
            .bind(target)
            .bind(details)
            .execute(db)
            .await?;
        Ok::<_, ApiError>(())
    })?;
    Ok(())
}
