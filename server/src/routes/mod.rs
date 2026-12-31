pub mod admin;
pub mod auth;
pub mod backends;
pub mod catalog;
pub mod events;
pub mod library;
pub mod media;
pub mod users;

use axum::routing::{delete, get, post, put};
use axum::Router;
use tower_http::trace::TraceLayer;

use crate::state::AppState;

async fn health(
    axum::extract::State(state): axum::extract::State<AppState>,
) -> Result<axum::Json<serde_json::Value>, axum::http::StatusCode> {
    crate::dbx!(&state.pool, "select 1", (sql, db) => async move {
        sqlx::query(sql)
            .execute(db)
            .await
            .map(|_| ())
    })
    .map_err(|_| axum::http::StatusCode::SERVICE_UNAVAILABLE)?;
    Ok(axum::Json(serde_json::json!({"status":"ok"})))
}

pub fn router(state: AppState) -> Router {
    Router::new()
        .route("/health", get(health))
        .route("/api/v1/meta", get(admin::meta))
        .route("/api/v1/setup/status", get(auth::setup_status))
        .route("/api/v1/setup", post(auth::setup))
        .route("/api/v1/auth/login", post(auth::login))
        .route("/api/v1/auth/logout", post(auth::logout))
        .route("/api/v1/auth/me", get(auth::me))
        .route("/api/v1/auth/password", put(auth::change_password))
        .route("/api/v1/auth/sessions", get(auth::sessions))
        .route(
            "/api/v1/auth/sessions/{id}",
            delete(auth::revoke_own_session),
        )
        .route(
            "/api/v1/admin/users",
            get(users::list_users).post(users::create_user),
        )
        .route(
            "/api/v1/admin/users/{id}",
            put(users::update_user).delete(users::delete_user),
        )
        .route(
            "/api/v1/admin/users/{id}/sessions",
            delete(users::revoke_user_sessions),
        )
        .route(
            "/api/v1/backends",
            get(backends::list).post(backends::create),
        )
        .route(
            "/api/v1/backends/{id}",
            put(backends::update).delete(backends::remove),
        )
        .route(
            "/api/v1/backends/{id}/test",
            post(backends::test_connection),
        )
        .route(
            "/api/v1/backends/{id}/playlists",
            post(backends::create_upstream_playlist),
        )
        .route(
            "/api/v1/backends/{id}/playlists/{playlist_id}/items",
            post(backends::add_upstream_playlist_items)
                .delete(backends::remove_upstream_playlist_items),
        )
        .route("/api/v1/catalog/search", get(catalog::search))
        .route("/api/v1/catalog/{kind}", get(catalog::library))
        .route(
            "/api/v1/catalog/albums/{backend_item_id}/tracks",
            get(catalog::album_tracks),
        )
        .route("/api/v1/favorites", get(library::favorites))
        .route(
            "/api/v1/favorites/{media_id}",
            delete(library::remove_favorite),
        )
        .route("/api/v1/favorites", put(library::add_favorite))
        .route(
            "/api/v1/playlists",
            get(library::playlists).post(library::create_playlist),
        )
        .route(
            "/api/v1/playlists/{id}",
            put(library::update_playlist).delete(library::delete_playlist),
        )
        .route(
            "/api/v1/playlists/{id}/items",
            get(library::playlist_items).post(library::add_playlist_item),
        )
        .route(
            "/api/v1/playlists/{id}/items/{media_id}",
            delete(library::remove_playlist_item),
        )
        .route(
            "/api/v1/playback/history",
            get(library::history).post(library::add_history),
        )
        .route(
            "/api/v1/playback/progress",
            get(library::progress).put(library::put_progress),
        )
        .route(
            "/api/v1/playback/queue/{device_id}",
            get(library::get_queue).put(library::put_queue),
        )
        .route(
            "/api/v1/downloads",
            get(library::downloads).put(library::put_download),
        )
        .route("/api/v1/downloads/summary", get(library::download_summary))
        .route("/api/v1/media/{id}/stream", get(media::stream))
        .route("/api/v1/media/{id}/artwork", get(media::artwork))
        .route("/api/v1/events", get(events::events))
        .route(
            "/api/v1/admin/settings",
            get(admin::settings).patch(admin::patch_settings),
        )
        .route("/api/v1/admin/audit", get(admin::audit_log))
        .route(
            "/api/v1/admin/update",
            get(admin::update_status).post(admin::run_update),
        )
        .route("/api/v1/admin/restart", post(admin::restart))
        .route("/api/v1/admin/rollback", post(admin::run_rollback))
        .route("/api/v1/admin/backup", get(admin::backup))
        .route(
            "/api/v1/admin/import/hmb",
            post(admin::import_hmb).layer(axum::extract::DefaultBodyLimit::disable()),
        )
        .route(
            "/api/v1/admin/import/hmb/uploads/{upload_id}/chunks",
            post(admin::import_hmb_chunk).layer(axum::extract::DefaultBodyLimit::disable()),
        )
        .route(
            "/api/v1/admin/import/hmb/uploads/{upload_id}/finish",
            post(admin::import_hmb_finish),
        )
        .route(
            "/api/v1/admin/import/hmb/uploads/{upload_id}",
            delete(admin::import_hmb_cancel),
        )
        .layer(TraceLayer::new_for_http())
        .with_state(state)
}
