use std::time::{Duration, Instant};

use argon2::password_hash::rand_core::OsRng;
use argon2::password_hash::{PasswordHash, PasswordHasher, PasswordVerifier, SaltString};
use argon2::{Algorithm, Argon2, Params, Version};
use axum::extract::FromRequestParts;
use axum::http::request::Parts;
use base64::engine::general_purpose::URL_SAFE_NO_PAD;
use base64::Engine;
use chrono::{DateTime, Duration as ChronoDuration, Utc};
use sha2::{Digest, Sha256};
use sqlx::Row;
use uuid::Uuid;

use crate::error::{ApiError, ApiResult};
use crate::models::{Role, User};
use crate::state::AppState;

#[derive(Clone, Debug)]
pub struct AuthUser {
    pub user: User,
    pub session_id: Uuid,
}

pub fn hash_password(password: &str) -> Result<String, argon2::password_hash::Error> {
    let salt = SaltString::generate(OsRng);
    let params = Params::new(19_456, 2, 1, Some(32))?;
    Argon2::new(Algorithm::Argon2id, Version::V0x13, params)
        .hash_password(password.as_bytes(), &salt)
        .map(|hash| hash.to_string())
}

pub fn verify_password(password: &str, encoded: &str) -> bool {
    let Ok(parsed) = PasswordHash::new(encoded) else {
        return false;
    };
    Argon2::default()
        .verify_password(password.as_bytes(), &parsed)
        .is_ok()
}

pub fn generate_token() -> String {
    let bytes: [u8; 32] = rand::random();
    URL_SAFE_NO_PAD.encode(bytes)
}

pub fn token_hash(token: &str) -> Vec<u8> {
    Sha256::digest(token.as_bytes()).to_vec()
}

pub fn validate_username(username: &str) -> ApiResult<()> {
    let valid = (3..=64).contains(&username.len())
        && username
            .chars()
            .all(|c| c.is_ascii_alphanumeric() || matches!(c, '_' | '-' | '.'));
    if valid {
        Ok(())
    } else {
        Err(ApiError::bad_request(
            "Usernames must be 3 to 64 letters, numbers, dots, underscores or hyphens",
        ))
    }
}

pub fn validate_password(password: &str) -> ApiResult<()> {
    if password.len() >= 10 {
        Ok(())
    } else {
        Err(ApiError::bad_request(
            "Passwords must be at least 10 characters",
        ))
    }
}

pub fn user_from_row<R>(row: &R) -> ApiResult<User>
where
    for<'c> &'c str: sqlx::ColumnIndex<R>,
    R: sqlx::Row,
    for<'d> Uuid: sqlx::Decode<'d, R::Database> + sqlx::Type<R::Database>,
    for<'d> String: sqlx::Decode<'d, R::Database> + sqlx::Type<R::Database>,
    for<'d> chrono::DateTime<Utc>: sqlx::Decode<'d, R::Database> + sqlx::Type<R::Database>,
    for<'d> Option<chrono::DateTime<Utc>>: sqlx::Decode<'d, R::Database> + sqlx::Type<R::Database>,
    for<'d> bool: sqlx::Decode<'d, R::Database> + sqlx::Type<R::Database>,
{
    let role_text: String = row.try_get("role").map_err(ApiError::from)?;
    Ok(User {
        id: row.try_get("id").map_err(ApiError::from)?,
        username: row.try_get("username").map_err(ApiError::from)?,
        role: Role::parse(&role_text).ok_or_else(|| ApiError::internal("unknown user role"))?,
        created_at: row.try_get("created_at").map_err(ApiError::from)?,
        disabled_at: row.try_get("disabled_at").map_err(ApiError::from)?,
        password_change_required: row
            .try_get("password_change_required")
            .map_err(ApiError::from)?,
    })
}

pub fn check_login_rate_limit(state: &AppState, key: &str) -> bool {
    let now = Instant::now();
    match state.login_attempts.get(key) {
        Some(entry)
            if now.duration_since(entry.1) <= Duration::from_secs(60)
                && entry.0 >= state.config.login_attempts_per_minute =>
        {
            false
        }
        _ => true,
    }
}

pub fn record_failed_login(state: &AppState, key: &str) {
    let now = Instant::now();
    state
        .login_attempts
        .retain(|_, entry| now.duration_since(entry.1) <= Duration::from_secs(60));
    let mut entry = state
        .login_attempts
        .entry(key.to_string())
        .or_insert((0, now));
    if now.duration_since(entry.1) > Duration::from_secs(60) {
        *entry = (0, now);
    }
    entry.0 += 1;
}

pub fn clear_login_failures(state: &AppState, key: &str) {
    state.login_attempts.remove(key);
}

pub async fn create_session(
    state: &AppState,
    user_id: Uuid,
    device_name: Option<&str>,
) -> ApiResult<(String, DateTime<Utc>, Uuid)> {
    let token = generate_token();
    let expires_at = Utc::now() + ChronoDuration::days(state.config.session_days);
    let session_id = Uuid::new_v4();
    let digest = token_hash(&token);
    crate::dbx!(&state.pool, "insert into sessions (id, user_id, token_hash, device_name, expires_at) values ($1,$2,$3,$4,$5)", (sql, db) => async move {
        sqlx::query(sql)
            .bind(session_id)
            .bind(user_id)
            .bind(digest)
            .bind(device_name)
            .bind(expires_at)
            .execute(db)
            .await?;
        Ok::<_, ApiError>(())
    })?;
    Ok((token, expires_at, session_id))
}

pub async fn revoke_session(state: &AppState, session_id: Uuid) -> ApiResult<()> {
    crate::dbx!(&state.pool, "update sessions set revoked_at = now() where id = $1 and revoked_at is null", (sql, db) => async move {
        sqlx::query(sql)
            .bind(session_id)
            .execute(db)
            .await?;
        Ok::<_, ApiError>(())
    })?;
    Ok(())
}

pub fn require_admin(auth: &AuthUser) -> ApiResult<()> {
    if auth.user.role == Role::Admin {
        Ok(())
    } else {
        Err(ApiError::forbidden())
    }
}

impl FromRequestParts<AppState> for AuthUser {
    type Rejection = ApiError;

    async fn from_request_parts(
        parts: &mut Parts,
        state: &AppState,
    ) -> Result<Self, Self::Rejection> {
        let app = state.clone();
        let header = parts
            .headers
            .get(axum::http::header::AUTHORIZATION)
            .and_then(|v| v.to_str().ok())
            .ok_or_else(ApiError::unauthorized)?;
        let token = header
            .strip_prefix("Bearer ")
            .filter(|v| !v.is_empty())
            .ok_or_else(ApiError::unauthorized)?;
        let token_digest = token_hash(token);
        let (user, session_id) = crate::dbx!(&app.pool, "select u.id, u.username, u.role, u.created_at, u.disabled_at, u.password_change_required, s.id as session_id
             from sessions s join users u on u.id = s.user_id
             where s.token_hash = $1 and s.revoked_at is null and s.expires_at > now()", (sql, db) => async move {
            let row = sqlx::query(sql)
                .bind(token_digest)
                .fetch_optional(db)
                .await?
                .ok_or_else(ApiError::unauthorized)?;
            let user = user_from_row(&row)?;
            let session_id: Uuid = row.try_get("session_id").map_err(ApiError::from)?;
            Ok::<_, ApiError>((user, session_id))
        })?;
        if user.disabled_at.is_some() {
            return Err(ApiError::unauthorized());
        }
        let password_change_allowed = matches!(
            parts.uri.path(),
            "/api/v1/auth/password" | "/api/v1/auth/logout" | "/api/v1/auth/me"
        );
        if user.password_change_required && !password_change_allowed {
            return Err(ApiError::new(
                axum::http::StatusCode::FORBIDDEN,
                "password_change_required",
                "Password must be changed before using the server",
            ));
        }
        let _ = crate::dbx!(&app.pool, "update sessions set last_seen_at = now() where id = $1", (sql, db) => async move {
            sqlx::query(sql)
                .bind(session_id)
                .execute(db)
                .await
                .map(|_| ())
        });
        Ok(AuthUser { user, session_id })
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn password_round_trip_uses_argon2id() {
        let hash = hash_password("correct horse battery").unwrap();
        assert!(hash.starts_with("$argon2id$"));
        assert!(verify_password("correct horse battery", &hash));
        assert!(!verify_password("wrong", &hash));
    }

    #[test]
    fn tokens_are_opaque_and_hashed() {
        let a = generate_token();
        let b = generate_token();
        assert_ne!(a, b);
        assert!(a.len() >= 40);
        assert_eq!(token_hash(&a).len(), 32);
        assert_ne!(token_hash(&a), token_hash(&b));
    }

    fn rate_limit_state() -> AppState {
        let pool = crate::db::DbPool::Postgres(
            sqlx::postgres::PgPoolOptions::new()
                .connect_lazy("postgres://doudou:doudou@localhost/doudou")
                .unwrap(),
        );
        let mut config = crate::config::Config::from_env().unwrap();
        config.login_attempts_per_minute = 2;
        AppState::new(pool, config)
    }

    #[tokio::test]
    async fn rate_limit_counts_failures_not_successes() {
        let state = rate_limit_state();
        let key = "user:ip";
        assert!(check_login_rate_limit(&state, key));
        clear_login_failures(&state, key);
        assert!(check_login_rate_limit(&state, key));
        record_failed_login(&state, key);
        assert!(check_login_rate_limit(&state, key));
        record_failed_login(&state, key);
        assert!(!check_login_rate_limit(&state, key));
        clear_login_failures(&state, key);
        assert!(check_login_rate_limit(&state, key));
    }

    #[tokio::test]
    async fn failed_login_prunes_expired_attempt_buckets() {
        let state = rate_limit_state();
        state.login_attempts.insert(
            "old:ip".into(),
            (1, Instant::now() - Duration::from_secs(61)),
        );
        record_failed_login(&state, "new:ip");
        assert!(!state.login_attempts.contains_key("old:ip"));
        assert!(state.login_attempts.contains_key("new:ip"));
    }

    #[test]
    fn validates_credentials() {
        assert!(validate_username("calico.2").is_ok());
        assert!(validate_username("bad name").is_err());
        assert!(validate_password("1234567890").is_ok());
        assert!(validate_password("short").is_err());
    }
}
