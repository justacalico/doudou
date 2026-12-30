use std::net::SocketAddr;

use axum::extract::ConnectInfo;
use axum::http::StatusCode;
use axum::Json;
use sqlx::Row;

use crate::audit::audit;
use crate::auth::{
    check_login_rate_limit, clear_login_failures, create_session, hash_password,
    record_failed_login, revoke_session, user_from_row, validate_password, validate_username,
    verify_password, AuthUser,
};
use crate::error::{ApiError, ApiResult};
use crate::models::{LoginRequest, LoginResponse, SetupRequest, SetupStatus, User};
use crate::state::AppState;

pub async fn setup_status(
    axum::extract::State(state): axum::extract::State<AppState>,
) -> ApiResult<Json<SetupStatus>> {
    let count: i64 = sqlx::query("select count(*)::bigint as count from users")
        .fetch_one(&state.pool)
        .await?
        .get("count");
    Ok(Json(SetupStatus {
        required: count == 0,
    }))
}

pub async fn setup(
    axum::extract::State(state): axum::extract::State<AppState>,
    Json(input): Json<SetupRequest>,
) -> ApiResult<(StatusCode, Json<LoginResponse>)> {
    validate_username(&input.username)?;
    validate_password(&input.password)?;
    let mut tx = state.pool.begin().await?;
    sqlx::query("select pg_advisory_xact_lock(8461)")
        .execute(&mut *tx)
        .await?;
    let count: i64 = sqlx::query("select count(*)::bigint as count from users")
        .fetch_one(&mut *tx)
        .await?
        .get("count");
    if count != 0 {
        return Err(ApiError::conflict("Initial setup is already complete"));
    }
    let password_hash = hash_password(&input.password).map_err(ApiError::internal)?;
    let row = sqlx::query(
        "insert into users (username, lower_username, password_hash, role) values ($1,$2,$3,'admin') returning id, username, role, created_at, disabled_at",
    )
    .bind(&input.username)
    .bind(input.username.to_lowercase())
    .bind(password_hash)
    .fetch_one(&mut *tx)
    .await?;
    tx.commit().await?;
    let user = user_from_row(&row)?;
    let (token, expires_at, _) = create_session(&state, user.id, Some("initial setup")).await?;
    audit(
        &state,
        Some(user.id),
        "server.setup",
        None,
        serde_json::json!({}),
    )
    .await?;
    Ok((
        StatusCode::CREATED,
        Json(LoginResponse {
            token,
            expires_at,
            user,
        }),
    ))
}

pub async fn login(
    axum::extract::State(state): axum::extract::State<AppState>,
    ConnectInfo(addr): ConnectInfo<SocketAddr>,
    Json(input): Json<LoginRequest>,
) -> ApiResult<Json<LoginResponse>> {
    let ip = addr.ip().to_string();
    let rate_key = format!("{}:{}", input.username.to_lowercase(), ip);
    if !check_login_rate_limit(&state, &rate_key) {
        return Err(ApiError::new(
            StatusCode::TOO_MANY_REQUESTS,
            "rate_limited",
            "Too many login attempts",
        ));
    }
    let row = sqlx::query(
        "select id, username, role, created_at, disabled_at, password_hash from users where lower_username = $1",
    )
    .bind(input.username.to_lowercase())
    .fetch_optional(&state.pool)
    .await?;
    let Some(row) = row else {
        record_failed_login(&state, &rate_key);
        return Err(ApiError::unauthorized());
    };
    let user = user_from_row(&row)?;
    let password_hash: String = row.get("password_hash");
    if user.disabled_at.is_some() || !verify_password(&input.password, &password_hash) {
        record_failed_login(&state, &rate_key);
        return Err(ApiError::unauthorized());
    }
    clear_login_failures(&state, &rate_key);
    let (token, expires_at, _) =
        create_session(&state, user.id, input.device_name.as_deref()).await?;
    Ok(Json(LoginResponse {
        token,
        expires_at,
        user,
    }))
}

pub async fn logout(
    axum::extract::State(state): axum::extract::State<AppState>,
    auth: AuthUser,
) -> ApiResult<StatusCode> {
    revoke_session(&state, auth.session_id).await?;
    Ok(StatusCode::NO_CONTENT)
}

pub async fn me(auth: AuthUser) -> Json<User> {
    Json(auth.user)
}
