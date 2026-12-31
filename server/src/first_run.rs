use uuid::Uuid;

use crate::auth::hash_password;
use crate::db::DbPool;

pub const INITIAL_OWNER_PASSWORD: &str = "password";

pub fn normalize_owner_username(value: &str) -> String {
    let normalized: String = value
        .trim()
        .chars()
        .filter(|c| c.is_ascii_alphanumeric() || matches!(c, '_' | '-' | '.'))
        .take(64)
        .collect();
    if (3..=64).contains(&normalized.len()) {
        normalized
    } else {
        "owner".to_string()
    }
}

pub fn environment_owner_username() -> String {
    std::env::var("USER")
        .ok()
        .filter(|v| !v.trim().is_empty())
        .or_else(|| {
            std::env::var("LOGNAME")
                .ok()
                .filter(|v| !v.trim().is_empty())
        })
        .map(|v| normalize_owner_username(&v))
        .unwrap_or_else(|| "owner".to_string())
}

pub async fn ensure_initial_owner(pool: &DbPool, username: &str) -> anyhow::Result<bool> {
    let username = normalize_owner_username(username);
    let password_hash = hash_password(INITIAL_OWNER_PASSWORD)
        .map_err(|err| anyhow::anyhow!("failed to hash initial owner password: {err}"))?;
    let lower_username = username.to_lowercase();
    crate::dbx!(pool, "select pg_advisory_xact_lock(8461)", (sql, db, tr, begin_stmt) => async move {
        let mut tx = db.begin_with(begin_stmt).await?;
        sqlx::query(sql).execute(&mut *tx).await?;
        let count: i64 = sqlx::query_scalar("select count(*) from users")
            .fetch_one(&mut *tx)
            .await?;
        if count != 0 {
            tx.commit().await?;
            return Ok(false);
        }
        let user_id = Uuid::new_v4();
        let insert_user = tr("insert into users (id, username, lower_username, password_hash, role, password_change_required) values ($1,$2,$3,$4,'admin',true)");
        sqlx::query(insert_user.as_ref())
            .bind(user_id)
            .bind(&username)
            .bind(&lower_username)
            .bind(&password_hash)
            .execute(&mut *tx)
            .await?;
        let insert_audit = tr("insert into audit_log (id, actor_id, action, details) values ($1,$2,$3,$4)");
        sqlx::query(insert_audit.as_ref())
            .bind(Uuid::new_v4())
            .bind(user_id)
            .bind("server.initial_owner")
            .bind(serde_json::json!({"username": username}))
            .execute(&mut *tx)
            .await?;
        tx.commit().await?;
        tracing::warn!(
            username = %username,
            "created initial owner account with the default password; it must be changed at first login"
        );
        Ok(true)
    })
}

pub async fn ensure_initial_owner_from_environment(pool: &DbPool) -> anyhow::Result<bool> {
    ensure_initial_owner(pool, &environment_owner_username()).await
}

#[cfg(test)]
mod tests {
    use super::normalize_owner_username;

    #[test]
    fn owner_username_uses_valid_shell_name_or_fallback() {
        assert_eq!(normalize_owner_username("calico"), "calico");
        assert_eq!(normalize_owner_username("cali co"), "calico");
        assert_eq!(normalize_owner_username("ab"), "owner");
        assert_eq!(normalize_owner_username(""), "owner");
        assert_eq!(normalize_owner_username("a!@#$%^&*()bcd"), "abcd");
        assert_eq!(normalize_owner_username("a!@#$%^&*()b"), "owner");
        assert_eq!(normalize_owner_username(&"x".repeat(80)), "x".repeat(64));
    }
}
