use std::net::SocketAddr;

use axum::extract::ConnectInfo;
use axum::http::StatusCode;
use axum::Json;
use sqlx::Row;
use uuid::Uuid;

use crate::audit::audit;
use crate::auth::{
    check_login_rate_limit, clear_login_failures, create_session, hash_password,
    record_failed_login, revoke_session, user_from_row, validate_password, validate_username,
    verify_password, AuthUser,
};
use crate::error::{ApiError, ApiResult};
use crate::models::{
    ChangePasswordRequest, LoginRequest, LoginResponse, SessionEntry, SetupRequest, SetupStatus,
    User,
};
use crate::state::AppState;

pub async fn setup_status(
    axum::extract::State(state): axum::extract::State<AppState>,
) -> ApiResult<Json<SetupStatus>> {
    let count: i64 = crate::dbx!(&state.pool, "select cast(count(*) as bigint) as count from users", (sql, db) => async move {
        sqlx::query(sql)
            .fetch_one(db)
            .await?
            .try_get("count")
            .map_err(ApiError::from)
    })?;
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
    let password_hash = hash_password(&input.password).map_err(ApiError::internal)?;
    let lower_username = input.username.to_lowercase();
    let user = crate::dbx!(&state.pool, "select pg_advisory_xact_lock(8461)", (sql, db, tr, begin_stmt) => async move {
        let mut tx = db.begin_with(begin_stmt).await?;
        sqlx::query(sql).execute(&mut *tx).await?;
        let count: i64 = sqlx::query_scalar("select count(*) from users")
            .fetch_one(&mut *tx)
            .await?;
        if count != 0 {
            return Err(ApiError::conflict("Initial setup is already complete"));
        }
        let user_id = Uuid::new_v4();
        let insert_user = tr("insert into users (id, username, lower_username, password_hash, role) values ($1,$2,$3,$4,'admin')");
        sqlx::query(insert_user.as_ref())
            .bind(user_id)
            .bind(&input.username)
            .bind(&lower_username)
            .bind(&password_hash)
            .execute(&mut *tx)
            .await?;
        tx.commit().await?;
        let user_row_sql = tr("select id, username, role, created_at, disabled_at, password_change_required from users where id = $1");
        let row = sqlx::query(user_row_sql.as_ref())
            .bind(user_id)
            .fetch_one(db)
            .await?;
        user_from_row(&row)
    })?;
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
    let lower_username = input.username.to_lowercase();
    let row = crate::dbx!(&state.pool, "select id, username, role, created_at, disabled_at, password_change_required, password_hash from users where lower_username = $1", (sql, db) => async move {
        sqlx::query(sql)
            .bind(&lower_username)
            .fetch_optional(db)
            .await?
            .map(|row| {
                let user = user_from_row(&row)?;
                let password_hash: String = row.get("password_hash");
                Ok::<_, ApiError>((user, password_hash))
            })
            .transpose()
    })?;
    let Some((user, password_hash)) = row else {
        record_failed_login(&state, &rate_key);
        return Err(ApiError::unauthorized());
    };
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

pub async fn change_password(
    axum::extract::State(state): axum::extract::State<AppState>,
    auth: AuthUser,
    Json(input): Json<ChangePasswordRequest>,
) -> ApiResult<StatusCode> {
    validate_password(&input.new_password)?;
    if input.current_password == input.new_password {
        return Err(ApiError::bad_request(
            "The new password must be different from the current password",
        ));
    }
    let password_hash: String = crate::dbx!(&state.pool, "select password_hash from users where id = $1", (sql, db) => async move {
        sqlx::query(sql)
            .bind(auth.user.id)
            .fetch_one(db)
            .await
            .map(|row| row.get("password_hash"))
    })?;
    if !verify_password(&input.current_password, &password_hash) {
        return Err(ApiError::unauthorized());
    }
    let new_hash = hash_password(&input.new_password).map_err(ApiError::internal)?;
    crate::dbx!(&state.pool, "update users set password_hash=$2, password_change_required=false, updated_at=now() where id=$1", (sql, db) => async move {
        sqlx::query(sql)
            .bind(auth.user.id)
            .bind(new_hash)
            .execute(db)
            .await?;
        Ok::<_, ApiError>(())
    })?;
    crate::dbx!(&state.pool, "update sessions set revoked_at = now() where user_id = $1 and id != $2 and revoked_at is null", (sql, db) => async move {
        sqlx::query(sql)
            .bind(auth.user.id)
            .bind(auth.session_id)
            .execute(db)
            .await?;
        Ok::<_, ApiError>(())
    })?;
    audit(
        &state,
        Some(auth.user.id),
        "auth.password_change",
        None,
        serde_json::json!({}),
    )
    .await?;
    Ok(StatusCode::NO_CONTENT)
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

pub async fn sessions(
    axum::extract::State(state): axum::extract::State<AppState>,
    auth: AuthUser,
) -> ApiResult<Json<Vec<SessionEntry>>> {
    let current_session = auth.session_id;
    let out = crate::dbx!(&state.pool, "select id, user_id, device_name, created_at, expires_at, last_seen_at, host(last_ip) as last_ip from sessions where user_id = $1 and revoked_at is null and expires_at > now() order by created_at desc", (sql, db) => async move {
        let rows = sqlx::query(sql)
            .bind(auth.user.id)
            .fetch_all(db)
            .await?;
        let mut out = Vec::new();
        for row in rows {
            let id: Uuid = row.try_get("id").map_err(ApiError::from)?;
            out.push(SessionEntry {
                id,
                user_id: row.try_get("user_id").map_err(ApiError::from)?,
                device_name: row.try_get("device_name").map_err(ApiError::from)?,
                created_at: row.try_get("created_at").map_err(ApiError::from)?,
                expires_at: row.try_get("expires_at").map_err(ApiError::from)?,
                last_seen_at: row.try_get("last_seen_at").map_err(ApiError::from)?,
                last_ip: row.try_get("last_ip").map_err(ApiError::from)?,
                current: id == current_session,
            });
        }
        Ok::<_, ApiError>(out)
    })?;
    Ok(Json(out))
}

pub async fn revoke_own_session(
    axum::extract::State(state): axum::extract::State<AppState>,
    auth: AuthUser,
    axum::extract::Path(id): axum::extract::Path<Uuid>,
) -> ApiResult<StatusCode> {
    let affected = crate::dbx!(&state.pool, "update sessions set revoked_at = now() where id = $1 and user_id = $2 and revoked_at is null", (sql, db) => async move {
        sqlx::query(sql)
            .bind(id)
            .bind(auth.user.id)
            .execute(db)
            .await
            .map(|result| result.rows_affected())
    })?;
    if affected == 0 {
        return Err(ApiError::not_found("Session"));
    }
    audit(
        &state,
        Some(auth.user.id),
        "sessions.revoke",
        Some(&id.to_string()),
        serde_json::json!({"current": id == auth.session_id}),
    )
    .await?;
    Ok(StatusCode::NO_CONTENT)
}
