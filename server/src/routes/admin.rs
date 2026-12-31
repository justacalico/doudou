use axum::body::Bytes;
use axum::extract::{Path, Query, State};
use axum::http::StatusCode;
use axum::Json;
use serde::Deserialize;
use serde_json::Value;
use sqlx::Row;
use uuid::Uuid;

use crate::audit::audit;
use crate::auth::{require_admin, AuthUser};
use crate::backend_store::list_backends;
use crate::error::{ApiError, ApiResult};
use crate::events::record_event;
use crate::hive_import::{legacy_song, parse_hmb, HiveBox};
use crate::library_store;
use crate::models::{
    AuditEntry, ImportReport, MetaResponse, ServerSettingsInput, UpdateCapability,
};
use crate::state::AppState;

async fn users_count(state: &AppState) -> ApiResult<i64> {
    crate::dbx!(&state.pool, "select count(*) as count from users", (sql, db) => async move {
        sqlx::query(sql)
            .fetch_one(db)
            .await
            .map(|row| row.get::<i64, _>("count"))
    })
    .map_err(ApiError::from)
}

async fn latest_version(state: &AppState) -> Option<String> {
    let url = state.config.update_manifest_url.as_ref()?;
    let body: Value = state.http.get(url).send().await.ok()?.json().await.ok()?;
    body.get("version")
        .or_else(|| body.get("tag_name"))
        .and_then(Value::as_str)
        .map(|v| v.trim_start_matches('v').to_string())
}

fn update_capable(state: &AppState, latest: Option<String>) -> UpdateCapability {
    let current = semver::Version::parse(&state.config.server_version).ok();
    let latest_parsed = latest
        .as_deref()
        .and_then(|v| semver::Version::parse(v).ok());
    UpdateCapability {
        capable: state.config.update_command.is_some(),
        rollback_available: state.config.rollback_command.is_some(),
        latest_version: latest,
        update_available: match (current, latest_parsed) {
            (Some(current), Some(latest)) => latest > current,
            _ => false,
        },
    }
}

pub async fn meta(State(state): State<AppState>) -> ApiResult<Json<MetaResponse>> {
    let mut capabilities = vec![
        "auth.users".to_string(),
        "auth.roles".to_string(),
        "library.favorites".to_string(),
        "library.playlists".to_string(),
        "playback.history".to_string(),
        "playback.progress".to_string(),
        "playback.queue.per_device".to_string(),
        "downloads.records".to_string(),
        "events.sse".to_string(),
        "import.hmb".to_string(),
    ];
    for backend in list_backends(&state, false).await.unwrap_or_default() {
        capabilities.extend(backend.capabilities);
    }
    capabilities.sort();
    capabilities.dedup();
    let latest = latest_version(&state).await;
    let warnings = state
        .config
        .http_warning()
        .into_iter()
        .map(str::to_string)
        .collect();
    Ok(Json(MetaResponse {
        server_version: state.config.server_version.clone(),
        api_version: state.config.api_version.clone(),
        minimum_client_version: state.config.minimum_client_version.clone(),
        capabilities,
        update: update_capable(&state, latest),
        security_warnings: warnings,
        setup_required: users_count(&state).await? == 0,
    }))
}

pub async fn settings(State(state): State<AppState>, auth: AuthUser) -> ApiResult<Json<Value>> {
    require_admin(&auth)?;
    crate::dbx!(&state.pool, "select key, value from server_settings order by key", (sql, db) => async move {
        let rows = sqlx::query(sql)
            .fetch_all(db)
            .await?;
        let mut out = serde_json::Map::new();
        for row in rows {
            out.insert(row.get("key"), row.get("value"));
        }
        Ok::<_, ApiError>(Json(Value::Object(out)))
    })
}

pub async fn patch_settings(
    State(state): State<AppState>,
    auth: AuthUser,
    Json(input): Json<ServerSettingsInput>,
) -> ApiResult<Json<Value>> {
    require_admin(&auth)?;
    for (key, value) in input.settings {
        if key.len() > 100 || key.trim().is_empty() {
            return Err(ApiError::bad_request("Invalid server setting key"));
        }
        crate::dbx!(&state.pool, "insert into server_settings (key, value, updated_by) values ($1,$2,$3) on conflict (key) do update set value = excluded.value, updated_by = excluded.updated_by, updated_at = now()", (sql, db) => async move {
            sqlx::query(sql)
                .bind(&key)
                .bind(&value)
                .bind(auth.user.id)
                .execute(db)
                .await?;
            Ok::<_, ApiError>(())
        })?;
    }
    audit(
        &state,
        Some(auth.user.id),
        "settings.update",
        None,
        serde_json::json!({}),
    )
    .await?;
    record_event(
        &state,
        None,
        "server_settings",
        None,
        serde_json::json!({"action":"update"}),
    )
    .await?;
    settings(State(state), auth).await
}

pub async fn audit_log(
    State(state): State<AppState>,
    auth: AuthUser,
) -> ApiResult<Json<Vec<AuditEntry>>> {
    require_admin(&auth)?;
    crate::dbx!(&state.pool, "select * from audit_log order by created_at desc limit 500", (sql, db) => async move {
        let rows = sqlx::query(sql)
            .fetch_all(db)
            .await?;
        let mut out = Vec::new();
        for row in rows {
            out.push(AuditEntry {
                id: row.get("id"),
                actor_id: row.get("actor_id"),
                action: row.get("action"),
                target: row.get("target"),
                details: row.get("details"),
                created_at: row.get("created_at"),
            });
        }
        Ok::<_, ApiError>(Json(out))
    })
}

async fn table_json(state: &AppState, query: &str) -> ApiResult<Value> {
    crate::dbx!(&state.pool, query, (sql, db) => async move {
        let rows = sqlx::query(sql)
            .fetch_all(db)
            .await?;
        Ok::<_, ApiError>(Value::Array(
            rows.iter().map(crate::db::row_to_json).collect(),
        ))
    })
    .map_err(ApiError::from)
}

pub async fn backup(State(state): State<AppState>, auth: AuthUser) -> ApiResult<Json<Value>> {
    require_admin(&auth)?;
    audit(
        &state,
        Some(auth.user.id),
        "backup.export",
        None,
        serde_json::json!({}),
    )
    .await?;
    let tables = [
        ("users", "select id, username, role, created_at, updated_at, disabled_at, password_change_required from users order by created_at"),
        ("backends", "select id, name, kind, base_url, username, enabled, capabilities, created_at, updated_at from backends order by created_at"),
        ("media_items", "select * from media_items order by created_at"),
        ("favorites", "select * from favorites order by created_at"),
        ("playlists", "select * from playlists order by created_at"),
        ("playlist_items", "select * from playlist_items order by added_at"),
        ("history", "select * from history order by played_at"),
        ("playback_progress", "select * from playback_progress"),
        ("queues", "select * from queues"),
        ("download_records", "select * from download_records"),
        ("server_settings", "select * from server_settings"),
    ];
    let mut exported = serde_json::Map::new();
    for (name, query) in tables {
        exported.insert(name.to_string(), table_json(&state, query).await?);
    }
    Ok(Json(serde_json::json!({
        "format": "doudou-server-backup",
        "version": 1,
        "created_at": chrono::Utc::now(),
        "tables": exported,
    })))
}

fn box_matches(name: &str, wanted: &str) -> bool {
    name.eq_ignore_ascii_case(wanted)
        || name
            .to_ascii_lowercase()
            .starts_with(&format!("{}_s_", wanted.to_ascii_lowercase()))
}

async fn import_backend(
    state: &AppState,
    requested: Option<Uuid>,
    backend_type: Option<&str>,
) -> ApiResult<Uuid> {
    let rows = crate::dbx!(&state.pool, "select id, kind from backends where enabled order by created_at", (sql, db) => async move {
        let rows = sqlx::query(sql)
            .fetch_all(db)
            .await?;
        let mut out = Vec::new();
        for row in rows {
            out.push((
                row.get::<uuid::Uuid, _>("id"),
                row.get::<String, _>("kind"),
            ));
        }
        Ok::<_, ApiError>(out)
    })?;
    if let Some(requested) = requested {
        return Ok(requested);
    }
    let normalized = match backend_type {
        Some("subsonic") => "subsonic",
        Some("jellyfin") => "jellyfin",
        Some("plex") => "plex",
        _ => "youtube_music",
    };
    for (id, kind) in &rows {
        if kind == normalized {
            return Ok(*id);
        }
    }
    rows.first()
        .map(|(id, _)| *id)
        .ok_or_else(|| ApiError::conflict("Create a backend before importing legacy data"))
}

fn legacy_backend_type(value: &Value) -> Option<&str> {
    value.get("backendType").and_then(Value::as_str)
}

fn playlist_boxes(boxes: &[HiveBox]) -> Vec<(&HiveBox, String, String)> {
    let mut out = Vec::new();
    for index in boxes {
        if !box_matches(&index.name, "libraryplaylists") {
            continue;
        }
        for value in index.values.values() {
            let Some(object) = value.as_object() else {
                continue;
            };
            let Some(id) = object
                .get("playlistId")
                .or_else(|| object.get("browseId"))
                .and_then(Value::as_str)
            else {
                continue;
            };
            let title = object
                .get("title")
                .and_then(Value::as_str)
                .unwrap_or("Imported playlist");
            out.push((index, id.to_string(), title.to_string()));
        }
    }
    out
}

pub async fn import_hmb(
    State(state): State<AppState>,
    auth: AuthUser,
    Query(query): Query<HmbImportQuery>,
    body: Bytes,
) -> ApiResult<Json<ImportReport>> {
    run_hmb_import(state, auth, query, body).await
}

fn import_upload_path(upload_id: Uuid) -> std::path::PathBuf {
    std::env::temp_dir()
        .join("doudou-import-uploads")
        .join(format!("{upload_id}.part"))
}

#[derive(Debug, Deserialize)]
pub struct HmbChunkQuery {
    pub offset: Option<u64>,
}

pub async fn import_hmb_chunk(
    State(_state): State<AppState>,
    auth: AuthUser,
    Path(upload_id): Path<Uuid>,
    Query(query): Query<HmbChunkQuery>,
    body: Bytes,
) -> ApiResult<StatusCode> {
    let _ = &auth;
    let path = import_upload_path(upload_id);
    if let Some(parent) = path.parent() {
        std::fs::create_dir_all(parent)
            .map_err(|_| ApiError::internal("chunk store unavailable"))?;
    }
    let current = std::fs::metadata(&path).map(|meta| meta.len()).unwrap_or(0);
    if query.offset.unwrap_or(0) != current {
        return Err(ApiError::conflict(
            "Chunk offset does not match the stored upload",
        ));
    }
    use std::io::Write;
    let mut file = std::fs::OpenOptions::new()
        .create(true)
        .append(true)
        .open(&path)
        .map_err(|_| ApiError::internal("chunk store unavailable"))?;
    file.write_all(&body)
        .map_err(|_| ApiError::internal("chunk store unavailable"))?;
    Ok(StatusCode::NO_CONTENT)
}

pub async fn import_hmb_finish(
    State(state): State<AppState>,
    auth: AuthUser,
    Path(upload_id): Path<Uuid>,
    Query(query): Query<HmbImportQuery>,
) -> ApiResult<Json<ImportReport>> {
    let path = import_upload_path(upload_id);
    let body = std::fs::read(&path).map_err(|_| ApiError::not_found("Import upload"))?;
    let report = run_hmb_import(state, auth, query, Bytes::from(body)).await;
    let _ = std::fs::remove_file(&path);
    report
}

pub async fn import_hmb_cancel(
    State(_state): State<AppState>,
    auth: AuthUser,
    Path(upload_id): Path<Uuid>,
) -> ApiResult<StatusCode> {
    let _ = &auth;
    let path = import_upload_path(upload_id);
    if path.exists() {
        std::fs::remove_file(&path).map_err(|_| ApiError::internal("chunk store unavailable"))?;
    }
    Ok(StatusCode::NO_CONTENT)
}

async fn run_hmb_import(
    state: AppState,
    auth: AuthUser,
    query: HmbImportQuery,
    body: Bytes,
) -> ApiResult<Json<ImportReport>> {
    let target_user = query.user_id.unwrap_or(auth.user.id);
    if target_user != auth.user.id {
        require_admin(&auth)?;
    }
    let target_exists = crate::dbx!(&state.pool, "select 1 as one from users where id = $1", (sql, db) => async move {
        let row = sqlx::query(sql)
            .bind(target_user)
            .fetch_optional(db)
            .await?;
        Ok::<_, ApiError>(row.is_some())
    })?;
    if !target_exists {
        return Err(ApiError::not_found("User not found"));
    }
    let mut boxes = crate::hive_import::parse_hmb_where(&body, |name| {
        box_matches(name, "libfav")
            || box_matches(name, "librp")
            || box_matches(name, "libraryplaylists")
    })
    .map_err(|err| ApiError::bad_request(err.to_string()))?;
    let item_box_names: std::collections::HashSet<String> = playlist_boxes(&boxes)
        .iter()
        .map(|(_, id, _)| id.to_ascii_lowercase())
        .collect();
    if !item_box_names.is_empty() {
        let mut item_boxes = crate::hive_import::parse_hmb_where(&body, |name| {
            item_box_names.contains(&name.to_ascii_lowercase())
        })
        .map_err(|err| ApiError::bad_request(err.to_string()))?;
        boxes.append(&mut item_boxes);
    }
    let mut report = ImportReport {
        imported: 0,
        skipped: 0,
        duplicates: 0,
        failed: 0,
        messages: Vec::new(),
    };
    let mut seen_songs = std::collections::HashSet::new();

    let mut bundle = crate::bulk_import::ImportBundle {
        favorites: Vec::new(),
        history: Vec::new(),
        playlists: Vec::new(),
    };
    let mut backend_cache: std::collections::HashMap<String, Option<uuid::Uuid>> =
        std::collections::HashMap::new();
    for hive_box in &boxes {
        if box_matches(&hive_box.name, "libfav") {
            for value in hive_box.values.values() {
                let backend_key = legacy_backend_type(value).unwrap_or("").to_string();
                if !backend_cache.contains_key(&backend_key) {
                    backend_cache.insert(
                        backend_key.clone(),
                        import_backend(&state, query.backend_id, legacy_backend_type(value))
                            .await
                            .ok(),
                    );
                }
                let Some(backend_id) = backend_cache[&backend_key] else {
                    report.failed += 1;
                    continue;
                };
                let Some(song) = legacy_song(value, backend_id) else {
                    report.skipped += 1;
                    continue;
                };
                if !seen_songs.insert((song.backend_id, song.backend_item_id.clone())) {
                    report.duplicates += 1;
                    continue;
                }
                bundle.favorites.push(song);
            }
        }
    }

    for hive_box in &boxes {
        if box_matches(&hive_box.name, "librp") {
            for value in hive_box.values.values() {
                let backend_key = legacy_backend_type(value).unwrap_or("").to_string();
                if !backend_cache.contains_key(&backend_key) {
                    backend_cache.insert(
                        backend_key.clone(),
                        import_backend(&state, query.backend_id, legacy_backend_type(value))
                            .await
                            .ok(),
                    );
                }
                let Some(backend_id) = backend_cache[&backend_key] else {
                    report.failed += 1;
                    continue;
                };
                let Some(song) = legacy_song(value, backend_id) else {
                    report.skipped += 1;
                    continue;
                };
                bundle.history.push(song);
            }
        }
    }

    let playlist_defs = playlist_boxes(&boxes);
    for (_, playlist_id, title) in playlist_defs {
        let wanted = playlist_id.to_ascii_lowercase();
        let mut items = Vec::new();
        for item_box in &boxes {
            if item_box.name.to_ascii_lowercase() != wanted {
                continue;
            }
            for value in item_box.values.values() {
                let backend_key = legacy_backend_type(value).unwrap_or("").to_string();
                if !backend_cache.contains_key(&backend_key) {
                    backend_cache.insert(
                        backend_key.clone(),
                        import_backend(&state, query.backend_id, legacy_backend_type(value))
                            .await
                            .ok(),
                    );
                }
                let Some(backend_id) = backend_cache[&backend_key] else {
                    report.failed += 1;
                    continue;
                };
                let Some(song) = legacy_song(value, backend_id) else {
                    report.skipped += 1;
                    continue;
                };
                items.push(song);
            }
        }
        bundle.playlists.push(crate::bulk_import::PlaylistImport {
            title: title.clone(),
            items,
        });
    }

    let outcome = crate::bulk_import::write_import(&state, target_user, bundle).await?;
    report.imported += outcome.imported;
    report.failed += outcome.failed;

    report.messages.push("Cache and downloaded file metadata were not imported because they are rebuildable or device-owned".into());
    let report_json = serde_json::to_value(&report).unwrap_or_else(|_| serde_json::json!({}));
    crate::dbx!(&state.pool, "insert into import_reports (id, actor_id, source_format, report) values ($1,$2,'hmb',$3)", (sql, db) => async move {
        sqlx::query(sql)
            .bind(uuid::Uuid::new_v4())
            .bind(auth.user.id)
            .bind(report_json)
            .execute(db)
            .await?;
        Ok::<_, ApiError>(())
    })?;
    audit(
        &state,
        Some(auth.user.id),
        "import.hmb",
        None,
        serde_json::json!({"target_user": target_user, "report": serde_json::to_value(&report).unwrap_or_else(|_| serde_json::json!({}))}),
    )
    .await?;
    record_event(
        &state,
        Some(target_user),
        "library",
        None,
        serde_json::json!({"action":"import"}),
    )
    .await?;
    Ok(Json(report))
}

#[derive(Debug, Deserialize)]
pub struct HmbImportQuery {
    pub backend_id: Option<Uuid>,
    pub user_id: Option<Uuid>,
}

pub async fn update_status(
    State(state): State<AppState>,
    auth: AuthUser,
) -> ApiResult<Json<UpdateCapability>> {
    require_admin(&auth)?;
    let latest = latest_version(&state).await;
    Ok(Json(update_capable(&state, latest)))
}

async fn spawn_configured_command(command: &str) -> ApiResult<()> {
    let mut parts = command.split_whitespace();
    let Some(program) = parts.next() else {
        return Err(ApiError::conflict("Configured command is empty"));
    };
    tokio::process::Command::new(program)
        .args(parts)
        .stdin(std::process::Stdio::null())
        .stdout(std::process::Stdio::null())
        .stderr(std::process::Stdio::null())
        .spawn()
        .map_err(|_| {
            ApiError::new(
                StatusCode::BAD_GATEWAY,
                "helper_start_failed",
                "The configured helper could not be started",
            )
        })?;
    Ok(())
}

pub async fn run_update(State(state): State<AppState>, auth: AuthUser) -> ApiResult<StatusCode> {
    require_admin(&auth)?;
    let Some(command) = state.config.update_command.clone() else {
        return Err(ApiError::conflict(
            "This installation does not advertise a safe update helper",
        ));
    };
    audit(
        &state,
        Some(auth.user.id),
        "server.update",
        None,
        serde_json::json!({}),
    )
    .await?;
    spawn_configured_command(&command).await?;
    Ok(StatusCode::ACCEPTED)
}

pub async fn run_rollback(State(state): State<AppState>, auth: AuthUser) -> ApiResult<StatusCode> {
    require_admin(&auth)?;
    let Some(command) = state.config.rollback_command.clone() else {
        return Err(ApiError::conflict(
            "This installation does not advertise a safe rollback helper",
        ));
    };
    audit(
        &state,
        Some(auth.user.id),
        "server.rollback",
        None,
        serde_json::json!({}),
    )
    .await?;
    spawn_configured_command(&command).await?;
    Ok(StatusCode::ACCEPTED)
}

pub async fn restart(State(state): State<AppState>, auth: AuthUser) -> ApiResult<StatusCode> {
    require_admin(&auth)?;
    let Some(command) = state.config.restart_command.clone() else {
        return Err(ApiError::conflict(
            "This installation does not advertise a safe restart helper",
        ));
    };
    audit(
        &state,
        Some(auth.user.id),
        "server.restart",
        None,
        serde_json::json!({}),
    )
    .await?;
    spawn_configured_command(&command).await?;
    Ok(StatusCode::ACCEPTED)
}
