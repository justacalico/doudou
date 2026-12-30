use axum::extract::{Path, State};
use axum::http::StatusCode;
use axum::Json;
use sqlx::Row;
use uuid::Uuid;

use crate::audit::audit;
use crate::auth::{
    hash_password, require_admin, user_from_row, validate_password, validate_username, AuthUser,
};
use crate::error::{ApiError, ApiResult};
use crate::models::{CreateUserRequest, Role, UpdateUserRequest, User};
use crate::state::AppState;

pub async fn list_users(
    State(state): State<AppState>,
    auth: AuthUser,
) -> ApiResult<Json<Vec<User>>> {
    require_admin(&auth)?;
    let rows = sqlx::query(
        "select id, username, role, created_at, disabled_at, password_change_required from users order by username",
    )
    .fetch_all(&state.pool)
    .await?;
    rows.iter()
        .map(user_from_row)
        .collect::<Result<Vec<_>, _>>()
        .map(Json)
}

pub async fn create_user(
    State(state): State<AppState>,
    auth: AuthUser,
    Json(input): Json<CreateUserRequest>,
) -> ApiResult<(StatusCode, Json<User>)> {
    require_admin(&auth)?;
    validate_username(&input.username)?;
    validate_password(&input.password)?;
    let password_hash = hash_password(&input.password).map_err(ApiError::internal)?;
    let row = sqlx::query(
        "insert into users (username, lower_username, password_hash, role) values ($1,$2,$3,$4) returning id, username, role, created_at, disabled_at, password_change_required",
    )
    .bind(&input.username)
    .bind(input.username.to_lowercase())
    .bind(password_hash)
    .bind(input.role.as_str())
    .fetch_one(&state.pool)
    .await
    .map_err(|err| {
        if err.to_string().contains("duplicate key") {
            ApiError::conflict("A user with that name already exists")
        } else {
            ApiError::from(err)
        }
    })?;
    let user = user_from_row(&row)?;
    audit(
        &state,
        Some(auth.user.id),
        "users.create",
        Some(&user.id.to_string()),
        serde_json::json!({"username": user.username}),
    )
    .await?;
    Ok((StatusCode::CREATED, Json(user)))
}

async fn count_active_admins(state: &AppState) -> ApiResult<i64> {
    Ok(sqlx::query(
        "select count(*)::bigint as count from users where role = 'admin' and disabled_at is null",
    )
    .fetch_one(&state.pool)
    .await?
    .get("count"))
}

async fn load_user(state: &AppState, id: Uuid) -> ApiResult<(User, String)> {
    let row = sqlx::query("select id, username, role, created_at, disabled_at, password_change_required, password_hash from users where id = $1")
        .bind(id)
        .fetch_optional(&state.pool)
        .await?
        .ok_or_else(|| ApiError::not_found("User"))?;
    Ok((user_from_row(&row)?, row.get("password_hash")))
}

pub async fn update_user(
    State(state): State<AppState>,
    auth: AuthUser,
    Path(id): Path<Uuid>,
    Json(input): Json<UpdateUserRequest>,
) -> ApiResult<Json<User>> {
    require_admin(&auth)?;
    let (user, current_hash) = load_user(&state, id).await?;
    let role = input.role.unwrap_or(user.role);
    let disabled = input.disabled.unwrap_or(user.disabled_at.is_some());
    if user.role == Role::Admin
        && (role != Role::Admin || disabled)
        && count_active_admins(&state).await? <= 1
    {
        return Err(ApiError::conflict(
            "The last active administrator cannot be demoted or disabled",
        ));
    }
    let password_hash = match input.password {
        Some(password) => {
            validate_password(&password)?;
            hash_password(&password).map_err(ApiError::internal)?
        }
        None => current_hash,
    };
    let row = sqlx::query(
        "update users set password_hash=$2, role=$3, disabled_at=case when $4 then coalesce(disabled_at, now()) else null end, updated_at=now() where id=$1 returning id, username, role, created_at, disabled_at, password_change_required",
    )
    .bind(id)
    .bind(password_hash)
    .bind(role.as_str())
    .bind(disabled)
    .fetch_one(&state.pool)
    .await?;
    let updated = user_from_row(&row)?;
    audit(
        &state,
        Some(auth.user.id),
        "users.update",
        Some(&id.to_string()),
        serde_json::json!({"role": role.as_str(), "disabled": disabled}),
    )
    .await?;
    Ok(Json(updated))
}

pub async fn delete_user(
    State(state): State<AppState>,
    auth: AuthUser,
    Path(id): Path<Uuid>,
) -> ApiResult<StatusCode> {
    require_admin(&auth)?;
    if id == auth.user.id {
        return Err(ApiError::conflict(
            "Administrators cannot delete their own account",
        ));
    }
    let (user, _) = load_user(&state, id).await?;
    if user.role == Role::Admin && count_active_admins(&state).await? <= 1 {
        return Err(ApiError::conflict(
            "The last administrator cannot be deleted",
        ));
    }
    sqlx::query("delete from users where id = $1")
        .bind(id)
        .execute(&state.pool)
        .await?;
    audit(
        &state,
        Some(auth.user.id),
        "users.delete",
        Some(&id.to_string()),
        serde_json::json!({"username": user.username}),
    )
    .await?;
    Ok(StatusCode::NO_CONTENT)
}

pub async fn revoke_user_sessions(
    State(state): State<AppState>,
    auth: AuthUser,
    Path(id): Path<Uuid>,
) -> ApiResult<StatusCode> {
    require_admin(&auth)?;
    sqlx::query("update sessions set revoked_at = now() where user_id = $1 and revoked_at is null")
        .bind(id)
        .execute(&state.pool)
        .await?;
    audit(
        &state,
        Some(auth.user.id),
        "users.revoke_sessions",
        Some(&id.to_string()),
        serde_json::json!({}),
    )
    .await?;
    Ok(StatusCode::NO_CONTENT)
}
