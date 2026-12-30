use sqlx::PgPool;

use crate::auth::hash_password;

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

pub async fn ensure_initial_owner(pool: &PgPool, username: &str) -> anyhow::Result<bool> {
    let username = normalize_owner_username(username);
    let mut tx = pool.begin().await?;
    sqlx::query("select pg_advisory_xact_lock(8461)")
        .execute(&mut *tx)
        .await?;
    let count: i64 = sqlx::query_scalar("select count(*)::bigint from users")
        .fetch_one(&mut *tx)
        .await?;
    if count != 0 {
        tx.commit().await?;
        return Ok(false);
    }
    let password_hash = hash_password(INITIAL_OWNER_PASSWORD)
        .map_err(|err| anyhow::anyhow!("failed to hash initial owner password: {err}"))?;
    let user_id: uuid::Uuid = sqlx::query_scalar(
        "insert into users (username, lower_username, password_hash, role, password_change_required) values ($1,$2,$3,'admin',true) returning id",
    )
    .bind(&username)
    .bind(username.to_lowercase())
    .bind(password_hash)
    .fetch_one(&mut *tx)
    .await?;
    sqlx::query("insert into audit_log (actor_id, action, details) values ($1,$2,$3)")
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
}

pub async fn ensure_initial_owner_from_environment(pool: &PgPool) -> anyhow::Result<bool> {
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
