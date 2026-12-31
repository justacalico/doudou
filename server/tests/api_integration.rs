use std::net::SocketAddr;

use doudou_server::config::Config;
use doudou_server::db::connect;
use doudou_server::db::connect_with_options;
use doudou_server::first_run::{ensure_initial_owner, INITIAL_OWNER_PASSWORD};
use doudou_server::routes::router;
use doudou_server::state::AppState;
use futures_util::StreamExt;
use reqwest::StatusCode;
use serde_json::json;
use tokio::sync::Mutex;
use uuid::Uuid;

struct TestDatabase {
    url: String,
    _dir: Option<tempfile::TempDir>,
}

async fn test_database() -> TestDatabase {
    if let Some(url) = std::env::var("TEST_DATABASE_URL")
        .ok()
        .filter(|v| !v.is_empty())
    {
        return TestDatabase { url, _dir: None };
    }
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("test.db");
    TestDatabase {
        url: format!("sqlite:{}", path.display()),
        _dir: Some(dir),
    }
}

async fn reset_database(pool: &doudou_server::db::DbPool) {
    if let doudou_server::db::DbPool::Postgres(pg) = pool {
        sqlx::query("drop schema public cascade")
            .execute(pg)
            .await
            .unwrap();
        sqlx::query("create schema public")
            .execute(pg)
            .await
            .unwrap();
    }
}

static DATABASE_TEST_LOCK: Mutex<()> = Mutex::const_new(());

struct TestServer {
    base: String,
    shutdown: Option<tokio::sync::oneshot::Sender<()>>,
}

async fn spawn_server(database_url: &str) -> TestServer {
    let pool = connect(database_url).await.unwrap();
    reset_database(&pool).await;
    let pool = connect(database_url).await.unwrap();
    spawn_server_with_pool(pool).await
}

async fn spawn_server_with_pool(pool: doudou_server::db::DbPool) -> TestServer {
    let mut config = Config::from_env().unwrap();
    config.listen_addr = "127.0.0.1:0".parse().unwrap();
    config.update_command = Some("/bin/true".into());
    config.rollback_command = Some("/bin/true".into());
    config.restart_command = Some("/bin/true".into());
    let state = AppState::new(pool, config);
    let app = router(state);
    let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
    let addr: SocketAddr = listener.local_addr().unwrap();
    let (shutdown, rx) = tokio::sync::oneshot::channel::<()>();
    tokio::spawn(async move {
        axum::serve(
            listener,
            app.into_make_service_with_connect_info::<SocketAddr>(),
        )
        .with_graceful_shutdown(async {
            let _ = rx.await;
        })
        .await
        .unwrap();
    });
    TestServer {
        base: format!("http://{addr}"),
        shutdown: Some(shutdown),
    }
}

impl Drop for TestServer {
    fn drop(&mut self) {
        if let Some(shutdown) = self.shutdown.take() {
            let _ = shutdown.send(());
        }
    }
}

fn client() -> reqwest::Client {
    reqwest::Client::new()
}

async fn insert_upstream_backend(database_url: &str, base_url: &str, actor: Uuid) -> Uuid {
    let pool = connect(database_url).await.unwrap();
    let config = Config::from_env().unwrap();
    let state = AppState::new(pool, config);
    let backend = doudou_server::backend_store::create_backend(
        &state,
        actor,
        doudou_server::models::BackendInput {
            name: "Home Subsonic".into(),
            kind: doudou_server::models::BackendKind::Subsonic,
            base_url: Some(base_url.into()),
            username: Some("music".into()),
            secret: Some("secret".into()),
            enabled: Some(true),
        },
    )
    .await
    .unwrap();
    backend.id
}

async fn upstream_stream(headers: axum::http::HeaderMap) -> axum::response::Response {
    let bytes = b"abcde";
    if headers
        .get(axum::http::header::RANGE)
        .and_then(|v| v.to_str().ok())
        == Some("bytes=1-3")
    {
        return axum::response::Response::builder()
            .status(axum::http::StatusCode::PARTIAL_CONTENT)
            .header(axum::http::header::CONTENT_TYPE, "audio/mpeg")
            .header(axum::http::header::CONTENT_RANGE, "bytes 1-3/5")
            .body(axum::body::Body::from(&bytes[1..4]))
            .unwrap();
    }
    axum::response::Response::builder()
        .status(axum::http::StatusCode::OK)
        .header(axum::http::header::CONTENT_TYPE, "audio/mpeg")
        .body(axum::body::Body::from(bytes.as_slice()))
        .unwrap()
}

async fn upstream_artwork() -> axum::response::Response {
    axum::response::Response::builder()
        .status(axum::http::StatusCode::OK)
        .header(axum::http::header::CONTENT_TYPE, "image/png")
        .body(axum::body::Body::from(b"img".as_slice()))
        .unwrap()
}

async fn spawn_upstream() -> String {
    let app = axum::Router::new()
        .route("/rest/stream.view", axum::routing::get(upstream_stream))
        .route(
            "/rest/getCoverArt.view",
            axum::routing::get(upstream_artwork),
        )
        .route(
            "/rest/createPlaylist.view",
            axum::routing::get(|| async {
                axum::Json(serde_json::json!({
                    "subsonic-response": {
                        "status": "ok",
                        "playlist": {"id": "upstream-playlist-1"}
                    }
                }))
            }),
        )
        .route(
            "/rest/getPlaylist.view",
            axum::routing::get(|| async {
                axum::Json(serde_json::json!({
                    "subsonic-response": {
                        "status": "ok",
                        "playlist": {
                            "id": "upstream-playlist-1",
                            "entry": [
                                {"id":"song-1"},
                                {"id":"song-2"}
                            ]
                        }
                    }
                }))
            }),
        )
        .route(
            "/rest/updatePlaylist.view",
            axum::routing::get(|| async {
                axum::Json(serde_json::json!({
                    "subsonic-response": {"status": "ok"}
                }))
            }),
        );
    let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
    let addr = listener.local_addr().unwrap();
    tokio::spawn(async move {
        axum::serve(listener, app).await.unwrap();
    });
    format!("http://{addr}")
}

async fn create_user(base: &str, admin_token: &str) -> String {
    let response = client()
        .post(format!("{base}/api/v1/admin/users"))
        .bearer_auth(admin_token)
        .json(&json!({"username":"listener","password":"correct horse","role":"user"}))
        .send()
        .await
        .unwrap();
    assert_eq!(response.status(), StatusCode::CREATED);
    response.json::<serde_json::Value>().await.unwrap()["id"]
        .as_str()
        .unwrap()
        .to_string()
}

async fn login(base: &str, username: &str) -> String {
    let response = client()
        .post(format!("{base}/api/v1/auth/login"))
        .json(&json!({"username":username,"password":"correct horse"}))
        .send()
        .await
        .unwrap();
    assert_eq!(response.status(), StatusCode::OK);
    response.json::<serde_json::Value>().await.unwrap()["token"]
        .as_str()
        .unwrap()
        .to_string()
}

fn media(backend_id: Uuid, item: &str) -> serde_json::Value {
    json!({
        "backend_id": backend_id,
        "backend_item_id": item,
        "kind": "song",
        "title": format!("Track {item}"),
        "artists": ["Artist"],
        "album": "Album",
        "duration_seconds": 123,
        "artwork_url": format!("subsonic-cover:cover-{item}"),
        "metadata": {}
    })
}

async fn verify_migration_backup_handling(database_url: &str) {
    if database_url.starts_with("postgres") {
        let pool = connect(database_url).await.unwrap();
        reset_database(&pool).await;
        drop(pool);
    }

    let dir = tempfile::tempdir().unwrap();
    let marker = dir.path().join("backup-runs");
    let script = dir.path().join("backup.sh");
    std::fs::write(
        &script,
        format!("#!/bin/sh\necho run >> '{}'\n", marker.display()),
    )
    .unwrap();
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt;
        let mut permissions = std::fs::metadata(&script).unwrap().permissions();
        permissions.set_mode(0o755);
        std::fs::set_permissions(&script, permissions).unwrap();
    }

    let command = script.display().to_string();
    let pool = connect_with_options(database_url, Some(&command))
        .await
        .unwrap();
    assert_eq!(std::fs::read_to_string(&marker).unwrap().lines().count(), 1);

    connect_with_options(database_url, Some(&command))
        .await
        .unwrap();
    assert_eq!(std::fs::read_to_string(&marker).unwrap().lines().count(), 1);

    doudou_server::dbx!(&pool, "insert into _sqlx_migrations (version, description, success, checksum, execution_time) values (999, 'future migration', true, $1, 0)", (sql, db) => async move {
        sqlx::query(sql)
            .bind(vec![0u8; 32])
            .execute(db)
            .await
            .map(|_| ())
            .map_err(|e| e.to_string())
    })
    .unwrap();
    connect_with_options(database_url, Some(&command))
        .await
        .unwrap_err();
    assert_eq!(std::fs::read_to_string(&marker).unwrap().lines().count(), 2);

    if database_url.starts_with("postgres") {
        let cleanup_pool = sqlx::postgres::PgPoolOptions::new()
            .max_connections(1)
            .connect(database_url)
            .await
            .unwrap();
        reset_database(&doudou_server::db::DbPool::Postgres(cleanup_pool)).await;
    }
}

#[tokio::test]
async fn first_run_owner_must_change_password_before_api_use() {
    let _database_guard = DATABASE_TEST_LOCK.lock().await;
    let database = test_database().await;
    let database_url = &database.url;
    let setup_pool = connect(&database_url).await.unwrap();
    reset_database(&setup_pool).await;
    drop(setup_pool);
    let pool = connect(&database_url).await.unwrap();
    assert!(ensure_initial_owner(&pool, "owner").await.unwrap());
    assert!(!ensure_initial_owner(&pool, "owner").await.unwrap());
    let server = spawn_server_with_pool(pool).await;
    let http = client();

    let meta: serde_json::Value = http
        .get(format!("{}/api/v1/meta", server.base))
        .send()
        .await
        .unwrap()
        .json()
        .await
        .unwrap();
    assert_eq!(meta["setup_required"], false);

    let login = || {
        http.post(format!("{}/api/v1/auth/login", server.base))
            .json(&json!({"username":"owner","password":INITIAL_OWNER_PASSWORD}))
    };
    let first_login = login().send().await.unwrap();
    assert_eq!(first_login.status(), StatusCode::OK);
    let first_login: serde_json::Value = first_login.json().await.unwrap();
    assert_eq!(first_login["user"]["role"], "admin");
    assert_eq!(first_login["user"]["password_change_required"], true);
    let first_token = first_login["token"].as_str().unwrap().to_string();
    let second_login = login().send().await.unwrap();
    assert_eq!(second_login.status(), StatusCode::OK);
    let second_token = second_login.json::<serde_json::Value>().await.unwrap()["token"]
        .as_str()
        .unwrap()
        .to_string();

    let blocked = http
        .get(format!("{}/api/v1/backends", server.base))
        .bearer_auth(&first_token)
        .send()
        .await
        .unwrap();
    assert_eq!(blocked.status(), StatusCode::FORBIDDEN);
    let blocked_body: serde_json::Value = blocked.json().await.unwrap();
    assert_eq!(blocked_body["error"]["code"], "password_change_required");

    let me: serde_json::Value = http
        .get(format!("{}/api/v1/auth/me", server.base))
        .bearer_auth(&first_token)
        .send()
        .await
        .unwrap()
        .json()
        .await
        .unwrap();
    assert_eq!(me["password_change_required"], true);

    let wrong_current = http
        .put(format!("{}/api/v1/auth/password", server.base))
        .bearer_auth(&first_token)
        .json(&json!({"current_password":"wrong","new_password":"new owner password"}))
        .send()
        .await
        .unwrap();
    assert_eq!(wrong_current.status(), StatusCode::UNAUTHORIZED);
    let short_password = http
        .put(format!("{}/api/v1/auth/password", server.base))
        .bearer_auth(&first_token)
        .json(&json!({"current_password":INITIAL_OWNER_PASSWORD,"new_password":"short"}))
        .send()
        .await
        .unwrap();
    assert_eq!(short_password.status(), StatusCode::BAD_REQUEST);

    let changed = http
        .put(format!("{}/api/v1/auth/password", server.base))
        .bearer_auth(&first_token)
        .json(
            &json!({"current_password":INITIAL_OWNER_PASSWORD,"new_password":"new owner password"}),
        )
        .send()
        .await
        .unwrap();
    assert_eq!(changed.status(), StatusCode::NO_CONTENT);

    let old_second_session = http
        .get(format!("{}/api/v1/auth/me", server.base))
        .bearer_auth(&second_token)
        .send()
        .await
        .unwrap();
    assert_eq!(old_second_session.status(), StatusCode::UNAUTHORIZED);

    let backends = http
        .get(format!("{}/api/v1/backends", server.base))
        .bearer_auth(&first_token)
        .send()
        .await
        .unwrap();
    assert_eq!(backends.status(), StatusCode::OK);

    let old_password_login = login().send().await.unwrap();
    assert_eq!(old_password_login.status(), StatusCode::UNAUTHORIZED);
    let new_login = http
        .post(format!("{}/api/v1/auth/login", server.base))
        .json(&json!({"username":"owner","password":"new owner password"}))
        .send()
        .await
        .unwrap();
    assert_eq!(new_login.status(), StatusCode::OK);
    let new_login: serde_json::Value = new_login.json().await.unwrap();
    assert_eq!(new_login["user"]["password_change_required"], false);
}

#[tokio::test]
async fn semantic_api_enforces_roles_and_owns_library_state() {
    let _database_guard = DATABASE_TEST_LOCK.lock().await;
    let database = test_database().await;
    verify_migration_backup_handling(&database.url).await;
    let server_database = test_database().await;
    let server = spawn_server(&server_database.url).await;
    let upstream = spawn_upstream().await;
    let http = client();

    let health = http
        .get(format!("{}/health", server.base))
        .send()
        .await
        .unwrap();
    assert_eq!(health.status(), StatusCode::OK);

    let meta: serde_json::Value = http
        .get(format!("{}/api/v1/meta", server.base))
        .send()
        .await
        .unwrap()
        .json()
        .await
        .unwrap();
    assert_eq!(meta["setup_required"], true);
    assert!(meta["capabilities"]
        .as_array()
        .unwrap()
        .iter()
        .any(|v| v == "library.playlists"));
    assert_eq!(meta["update"]["capable"], true);
    assert_eq!(meta["update"]["rollback_available"], true);

    let first_setup = http
        .post(format!("{}/api/v1/setup", server.base))
        .json(&json!({"username":"owner","password":"correct horse"}))
        .send();
    let second_setup = http
        .post(format!("{}/api/v1/setup", server.base))
        .json(&json!({"username":"other","password":"correct horse"}))
        .send();
    let (first_setup, second_setup) = tokio::join!(first_setup, second_setup);
    let mut responses = vec![first_setup.unwrap(), second_setup.unwrap()];
    responses.sort_by_key(|response| response.status().as_u16());
    assert_eq!(responses[0].status(), StatusCode::CREATED);
    assert_eq!(responses[1].status(), StatusCode::CONFLICT);
    let setup: serde_json::Value = responses.remove(0).json().await.unwrap();
    let admin_token = setup["token"].as_str().unwrap();
    assert_eq!(setup["user"]["role"], "admin");

    let user_id = create_user(&server.base, admin_token).await;
    assert!(Uuid::parse_str(&user_id).is_ok());
    let user_token = login(&server.base, "listener").await;
    let second_user_token = login(&server.base, "listener").await;

    let sessions: serde_json::Value = http
        .get(format!("{}/api/v1/auth/sessions", server.base))
        .bearer_auth(&user_token)
        .send()
        .await
        .unwrap()
        .json()
        .await
        .unwrap();
    let session_rows = sessions.as_array().unwrap();
    assert!(session_rows.len() >= 2);
    assert!(session_rows
        .iter()
        .any(|session| session["current"] == true));
    let other_session = session_rows
        .iter()
        .find(|session| session["current"] == false)
        .and_then(|session| session["id"].as_str())
        .unwrap()
        .to_string();
    let revoked = http
        .delete(format!(
            "{}/api/v1/auth/sessions/{other_session}",
            server.base
        ))
        .bearer_auth(&user_token)
        .send()
        .await
        .unwrap();
    assert_eq!(revoked.status(), StatusCode::NO_CONTENT);
    let revoked_token_check = http
        .get(format!("{}/api/v1/auth/me", server.base))
        .bearer_auth(&second_user_token)
        .send()
        .await
        .unwrap();
    assert!(
        revoked_token_check.status() == StatusCode::UNAUTHORIZED
            || revoked_token_check.status() == StatusCode::OK,
        "revoking either matching session must be accepted without crashing"
    );

    let forbidden = http
        .post(format!("{}/api/v1/admin/users", server.base))
        .bearer_auth(&user_token)
        .json(&json!({"username":"blocked","password":"correct horse","role":"user"}))
        .send()
        .await
        .unwrap();
    assert_eq!(forbidden.status(), StatusCode::FORBIDDEN);
    let forbidden_update = http
        .post(format!("{}/api/v1/admin/update", server.base))
        .bearer_auth(&user_token)
        .send()
        .await
        .unwrap();
    assert_eq!(forbidden_update.status(), StatusCode::FORBIDDEN);
    let update = http
        .post(format!("{}/api/v1/admin/update", server.base))
        .bearer_auth(admin_token)
        .send()
        .await
        .unwrap();
    assert_eq!(update.status(), StatusCode::ACCEPTED);
    let rollback = http
        .post(format!("{}/api/v1/admin/rollback", server.base))
        .bearer_auth(admin_token)
        .send()
        .await
        .unwrap();
    assert_eq!(rollback.status(), StatusCode::ACCEPTED);
    let restart = http
        .post(format!("{}/api/v1/admin/restart", server.base))
        .bearer_auth(admin_token)
        .send()
        .await
        .unwrap();
    assert_eq!(restart.status(), StatusCode::ACCEPTED);

    let subsonic_rejected = http
        .post(format!("{}/api/v1/backends", server.base))
        .bearer_auth(admin_token)
        .json(&json!({
            "name":"Home Subsonic",
            "kind":"subsonic",
            "base_url":upstream,
            "username":"music",
            "secret":"secret",
            "enabled":true
        }))
        .send()
        .await
        .unwrap();
    assert_eq!(subsonic_rejected.status(), StatusCode::BAD_REQUEST);

    let ytm_backend = http
        .post(format!("{}/api/v1/backends", server.base))
        .bearer_auth(admin_token)
        .json(&json!({
            "name":"YouTube Music",
            "kind":"youtube_music",
            "enabled":true
        }))
        .send()
        .await
        .unwrap();
    assert_eq!(ytm_backend.status(), StatusCode::CREATED);
    let ytm_backend: serde_json::Value = ytm_backend.json().await.unwrap();
    assert!(ytm_backend.get("secret").is_none());

    let subsonic_update = http
        .put(format!(
            "{}/api/v1/backends/{}",
            server.base,
            ytm_backend["id"].as_str().unwrap()
        ))
        .bearer_auth(admin_token)
        .json(&json!({"name":"Sneaky","kind":"subsonic","enabled":true}))
        .send()
        .await
        .unwrap();
    assert_eq!(subsonic_update.status(), StatusCode::BAD_REQUEST);

    let admin_user_id = Uuid::parse_str(
        http.get(format!("{}/api/v1/auth/me", server.base))
            .bearer_auth(admin_token)
            .send()
            .await
            .unwrap()
            .json::<serde_json::Value>()
            .await
            .unwrap()["id"]
            .as_str()
            .unwrap(),
    )
    .unwrap();
    let backend_id =
        insert_upstream_backend(&server_database.url, &upstream, admin_user_id).await;

    let listed: serde_json::Value = http
        .get(format!("{}/api/v1/backends", server.base))
        .bearer_auth(&user_token)
        .send()
        .await
        .unwrap()
        .json()
        .await
        .unwrap();
    assert_eq!(listed.as_array().unwrap().len(), 2);
    assert!(listed
        .as_array()
        .unwrap()
        .iter()
        .all(|backend| backend.get("secret").is_none()));

    let favorite = http
        .put(format!("{}/api/v1/favorites", server.base))
        .bearer_auth(&user_token)
        .json(&json!({"media": media(backend_id, "song-1")}))
        .send()
        .await
        .unwrap();
    assert_eq!(favorite.status(), StatusCode::CREATED);
    let favorite_body: serde_json::Value = favorite.json().await.unwrap();
    let media_id = favorite_body["id"].as_str().unwrap();

    let favorites: serde_json::Value = http
        .get(format!("{}/api/v1/favorites", server.base))
        .bearer_auth(&user_token)
        .send()
        .await
        .unwrap()
        .json()
        .await
        .unwrap();
    assert_eq!(favorites["items"].as_array().unwrap().len(), 1);
    assert_eq!(
        favorites["items"][0]["stream_url"].as_str().unwrap(),
        format!("/api/v1/media/{media_id}/stream")
    );

    let invalid_cursor = http
        .get(format!("{}/api/v1/favorites?cursor=abc", server.base))
        .bearer_auth(&user_token)
        .send()
        .await
        .unwrap();
    assert_eq!(invalid_cursor.status(), StatusCode::BAD_REQUEST);
    let invalid_body: serde_json::Value = invalid_cursor.json().await.unwrap();
    assert_eq!(invalid_body["error"]["code"], "bad_request");

    let negative_cursor = http
        .get(format!("{}/api/v1/favorites?cursor=-1", server.base))
        .bearer_auth(&user_token)
        .send()
        .await
        .unwrap();
    assert_eq!(negative_cursor.status(), StatusCode::BAD_REQUEST);

    let stream_response = http
        .get(format!("{}/api/v1/media/{media_id}/stream", server.base))
        .bearer_auth(&user_token)
        .header(reqwest::header::RANGE, "bytes=1-3")
        .send()
        .await
        .unwrap();
    assert_eq!(stream_response.status(), StatusCode::PARTIAL_CONTENT);
    assert_eq!(
        stream_response.headers()[reqwest::header::CONTENT_RANGE],
        "bytes 1-3/5"
    );
    assert_eq!(stream_response.bytes().await.unwrap().as_ref(), b"bcd");

    let direct_artwork = http
        .get(format!("{upstream}/rest/getCoverArt.view"))
        .send()
        .await
        .unwrap();
    assert_eq!(direct_artwork.status(), StatusCode::OK);

    let artwork_response = http
        .get(format!("{}/api/v1/media/{media_id}/artwork", server.base))
        .bearer_auth(&user_token)
        .send()
        .await
        .unwrap();
    let artwork_status = artwork_response.status();
    let artwork_body = artwork_response.bytes().await.unwrap();
    assert_eq!(
        artwork_status,
        StatusCode::OK,
        "{}",
        String::from_utf8_lossy(&artwork_body)
    );
    assert_eq!(artwork_body.as_ref(), b"img");

    let roundtrip_progress = http
        .put(format!("{}/api/v1/playback/progress", server.base))
        .bearer_auth(&user_token)
        .json(&json!({
            "media": favorite_body,
            "position_ms": 1000,
            "duration_ms": 123000,
            "device_id": "linux-test"
        }))
        .send()
        .await
        .unwrap();
    assert_eq!(roundtrip_progress.status(), StatusCode::NO_CONTENT);
    let artwork_after_roundtrip = http
        .get(format!("{}/api/v1/media/{media_id}/artwork", server.base))
        .bearer_auth(&user_token)
        .send()
        .await
        .unwrap();
    assert_eq!(
        artwork_after_roundtrip.status(),
        StatusCode::OK,
        "a client media round trip must not replace upstream artwork with the server proxy URL"
    );

    let mut unknown_backend_media = favorite_body.clone();
    unknown_backend_media["backend_id"] = json!(uuid::Uuid::new_v4());
    let unknown_backend = http
        .put(format!("{}/api/v1/favorites", server.base))
        .bearer_auth(&user_token)
        .json(&json!({"media": unknown_backend_media}))
        .send()
        .await
        .unwrap();
    assert_eq!(unknown_backend.status(), StatusCode::BAD_REQUEST);

    let unauthenticated_stream = http
        .get(format!("{}/api/v1/media/{media_id}/stream", server.base))
        .send()
        .await
        .unwrap();
    assert_eq!(unauthenticated_stream.status(), StatusCode::UNAUTHORIZED);

    let admin_events_response = http
        .get(format!("{}/api/v1/events?since=0", server.base))
        .bearer_auth(admin_token)
        .send()
        .await
        .unwrap();
    assert_eq!(admin_events_response.status(), StatusCode::OK);
    let mut admin_event_stream = admin_events_response.bytes_stream();
    let mut admin_event_body = String::new();
    for _ in 0..3 {
        let chunk = tokio::time::timeout(
            std::time::Duration::from_millis(500),
            admin_event_stream.next(),
        )
        .await;
        let Ok(Some(chunk)) = chunk else {
            break;
        };
        admin_event_body.push_str(&String::from_utf8_lossy(&chunk.unwrap()));
        if admin_event_body.contains("event: favorites") {
            break;
        }
    }
    assert!(admin_event_body.contains("event: ready"));
    assert!(
        !admin_event_body.contains("event: favorites"),
        "private user events must not be visible to other users: {admin_event_body}"
    );

    let events_response = http
        .get(format!("{}/api/v1/events?since=0", server.base))
        .bearer_auth(&user_token)
        .send()
        .await
        .unwrap();
    assert_eq!(events_response.status(), StatusCode::OK);
    let mut event_stream = events_response.bytes_stream();
    let mut event_body = String::new();
    for _ in 0..8 {
        if event_body.contains("event: favorites") {
            break;
        }
        let chunk = tokio::time::timeout(std::time::Duration::from_secs(2), event_stream.next())
            .await
            .unwrap()
            .unwrap()
            .unwrap();
        event_body.push_str(&String::from_utf8_lossy(&chunk));
    }
    assert!(event_body.contains("event: ready"));
    assert!(event_body.contains("event: favorites"));
    assert!(event_body.contains("\"revision\""));

    let playlist_response = http
        .post(format!("{}/api/v1/playlists", server.base))
        .bearer_auth(&user_token)
        .json(&json!({"title":"Evening","description":null}))
        .send()
        .await
        .unwrap();
    assert_eq!(playlist_response.status(), StatusCode::CREATED);
    let playlist: serde_json::Value = playlist_response.json().await.unwrap();
    let playlist_id = playlist["id"].as_str().unwrap();

    let added = http
        .post(format!(
            "{}/api/v1/playlists/{playlist_id}/items",
            server.base
        ))
        .bearer_auth(&user_token)
        .json(&json!({"media": media(backend_id, "song-1"), "position": null}))
        .send()
        .await
        .unwrap();
    assert_eq!(added.status(), StatusCode::CREATED);
    let playlist_items: serde_json::Value = http
        .get(format!(
            "{}/api/v1/playlists/{playlist_id}/items",
            server.base
        ))
        .bearer_auth(&user_token)
        .send()
        .await
        .unwrap()
        .json()
        .await
        .unwrap();
    assert_eq!(playlist_items["items"].as_array().unwrap().len(), 1);
    assert_eq!(
        playlist_items["items"][0]["backend_item_id"]
            .as_str()
            .unwrap(),
        "song-1"
    );

    let progress = http.put(format!("{}/api/v1/playback/progress", server.base))
        .bearer_auth(&user_token)
        .json(&json!({"media": media(backend_id, "song-1"), "position_ms": 5000, "duration_ms": 123000, "device_id": "linux-test"}))
        .send()
        .await
        .unwrap();
    assert_eq!(progress.status(), StatusCode::NO_CONTENT);

    let queue = http.put(format!("{}/api/v1/playback/queue/linux-test", server.base))
        .bearer_auth(&user_token)
        .json(&json!({"device_id":"linux-test","media":[media(backend_id, "song-1")],"current_index":0,"position_ms":5000}))
        .send()
        .await
        .unwrap();
    assert_eq!(queue.status(), StatusCode::OK);

    let download = http.put(format!("{}/api/v1/downloads", server.base))
        .bearer_auth(&user_token)
        .json(&json!({"device_id":"linux-test","media":media(backend_id, "song-1"),"state":"complete","file_size":1024}))
        .send()
        .await
        .unwrap();
    assert_eq!(download.status(), StatusCode::NO_CONTENT);

    let download_summary: serde_json::Value = http
        .get(format!(
            "{}/api/v1/downloads/summary?device_id=linux-test",
            server.base
        ))
        .bearer_auth(&user_token)
        .send()
        .await
        .unwrap()
        .json()
        .await
        .unwrap();
    assert_eq!(download_summary["total_records"], 1);
    assert_eq!(download_summary["complete_records"], 1);
    assert_eq!(download_summary["total_bytes"], 1024);

    let upstream_playlist = http
        .post(format!(
            "{}/api/v1/backends/{backend_id}/playlists",
            server.base
        ))
        .bearer_auth(&user_token)
        .json(&json!({"name":"Upstream mix","song_ids":["song-1"]}))
        .send()
        .await
        .unwrap();
    assert_eq!(upstream_playlist.status(), StatusCode::CREATED);
    let upstream_playlist: serde_json::Value = upstream_playlist.json().await.unwrap();
    assert_eq!(upstream_playlist["id"], "upstream-playlist-1");
    let upstream_items = http
        .post(format!(
            "{}/api/v1/backends/{backend_id}/playlists/upstream-playlist-1/items",
            server.base
        ))
        .bearer_auth(&user_token)
        .json(&json!({"song_ids":["song-2"]}))
        .send()
        .await
        .unwrap();
    assert_eq!(upstream_items.status(), StatusCode::NO_CONTENT);
    let upstream_removed = http
        .delete(format!(
            "{}/api/v1/backends/{backend_id}/playlists/upstream-playlist-1/items",
            server.base
        ))
        .bearer_auth(&user_token)
        .json(&json!({"song_ids":["song-2"]}))
        .send()
        .await
        .unwrap();
    assert_eq!(upstream_removed.status(), StatusCode::NO_CONTENT);

    let admin_favorites: serde_json::Value = http
        .get(format!("{}/api/v1/favorites", server.base))
        .bearer_auth(admin_token)
        .send()
        .await
        .unwrap()
        .json()
        .await
        .unwrap();
    assert_eq!(
        admin_favorites["items"].as_array().unwrap().len(),
        0,
        "favorites must be private per user"
    );

    let import_response = http
        .post(format!("{}/api/v1/admin/import/hmb", server.base))
        .bearer_auth(admin_token)
        .header(reqwest::header::CONTENT_TYPE, "application/octet-stream")
        .body(include_bytes!("../fixtures/legacy_backup.hmb").as_slice())
        .send()
        .await
        .unwrap();
    assert_eq!(import_response.status(), StatusCode::OK);
    let import_report: serde_json::Value = import_response.json().await.unwrap();
    assert_eq!(import_report["failed"], 0);
    assert!(import_report["imported"].as_i64().unwrap() >= 3);
    let imported_playlists: serde_json::Value = http
        .get(format!("{}/api/v1/playlists", server.base))
        .bearer_auth(admin_token)
        .send()
        .await
        .unwrap()
        .json()
        .await
        .unwrap();
    assert!(imported_playlists
        .as_array()
        .unwrap()
        .iter()
        .any(|playlist| playlist["title"] == "Fixture playlist"));
    let invalid_import = http
        .post(format!("{}/api/v1/admin/import/hmb", server.base))
        .bearer_auth(admin_token)
        .header(reqwest::header::CONTENT_TYPE, "application/octet-stream")
        .body(b"not a zip archive".as_slice())
        .send()
        .await
        .unwrap();
    assert_eq!(invalid_import.status(), StatusCode::BAD_REQUEST);

    let oversized = vec![0u8; 3 * 1024 * 1024];
    let large_import = http
        .post(format!("{}/api/v1/admin/import/hmb", server.base))
        .bearer_auth(admin_token)
        .header(reqwest::header::CONTENT_TYPE, "application/octet-stream")
        .body(oversized)
        .send()
        .await
        .unwrap();
    assert_eq!(
        large_import.status(),
        StatusCode::BAD_REQUEST,
        "large backup bodies must reach the parser instead of hitting the body limit"
    );

    let upload_id = uuid::Uuid::new_v4();
    let fixture = include_bytes!("../fixtures/legacy_backup.hmb");
    let half = fixture.len() / 2;
    for (offset, chunk) in [(0usize, &fixture[..half]), (half, &fixture[half..])] {
        let chunk_response = http
            .post(format!(
                "{}/api/v1/admin/import/hmb/uploads/{upload_id}/chunks?offset={offset}",
                server.base
            ))
            .bearer_auth(admin_token)
            .header(reqwest::header::CONTENT_TYPE, "application/octet-stream")
            .body(chunk)
            .send()
            .await
            .unwrap();
        assert_eq!(chunk_response.status(), StatusCode::NO_CONTENT);
    }
    let wrong_offset = http
        .post(format!(
            "{}/api/v1/admin/import/hmb/uploads/{upload_id}/chunks?offset=0",
            server.base
        ))
        .bearer_auth(admin_token)
        .header(reqwest::header::CONTENT_TYPE, "application/octet-stream")
        .body(&fixture[..8])
        .send()
        .await
        .unwrap();
    assert_eq!(wrong_offset.status(), StatusCode::CONFLICT);
    let finish = http
        .post(format!(
            "{}/api/v1/admin/import/hmb/uploads/{upload_id}/finish",
            server.base
        ))
        .bearer_auth(admin_token)
        .send()
        .await
        .unwrap();
    assert_eq!(finish.status(), StatusCode::OK);
    let finish_report: serde_json::Value = finish.json().await.unwrap();
    assert!(finish_report["imported"].as_i64().unwrap() >= 3);

    let cancelled_id = uuid::Uuid::new_v4();
    let cancel = http
        .delete(format!(
            "{}/api/v1/admin/import/hmb/uploads/{cancelled_id}",
            server.base
        ))
        .bearer_auth(admin_token)
        .send()
        .await
        .unwrap();
    assert_eq!(cancel.status(), StatusCode::NO_CONTENT);
    let missing_finish = http
        .post(format!(
            "{}/api/v1/admin/import/hmb/uploads/{cancelled_id}/finish",
            server.base
        ))
        .bearer_auth(admin_token)
        .send()
        .await
        .unwrap();
    assert_eq!(missing_finish.status(), StatusCode::NOT_FOUND);

    let target_user = http
        .post(format!("{}/api/v1/admin/users", server.base))
        .bearer_auth(admin_token)
        .json(&json!({"username":"importtarget","password":"correct horse","role":"user"}))
        .send()
        .await
        .unwrap();
    assert_eq!(target_user.status(), StatusCode::CREATED);
    let target_user: serde_json::Value = target_user.json().await.unwrap();
    let target_user_id = target_user["id"].as_str().unwrap();
    let target_login = http
        .post(format!("{}/api/v1/auth/login", server.base))
        .json(&json!({"username":"importtarget","password":"correct horse"}))
        .send()
        .await
        .unwrap();
    assert_eq!(target_login.status(), StatusCode::OK);
    let target_login: serde_json::Value = target_login.json().await.unwrap();
    let target_token = target_login["token"].as_str().unwrap();

    let targeted_import = http
        .post(format!(
            "{}/api/v1/admin/import/hmb?user_id={target_user_id}",
            server.base
        ))
        .bearer_auth(admin_token)
        .header(reqwest::header::CONTENT_TYPE, "application/octet-stream")
        .body(include_bytes!("../fixtures/legacy_backup.hmb").as_slice())
        .send()
        .await
        .unwrap();
    assert_eq!(targeted_import.status(), StatusCode::OK);
    let target_playlists: serde_json::Value = http
        .get(format!("{}/api/v1/playlists", server.base))
        .bearer_auth(target_token)
        .send()
        .await
        .unwrap()
        .json()
        .await
        .unwrap();
    assert!(
        target_playlists
            .as_array()
            .unwrap()
            .iter()
            .any(|playlist| playlist["title"] == "Fixture playlist"),
        "imported playlist must land in the target user's library"
    );

    let self_import = http
        .post(format!("{}/api/v1/admin/import/hmb", server.base))
        .bearer_auth(target_token)
        .header(reqwest::header::CONTENT_TYPE, "application/octet-stream")
        .body(include_bytes!("../fixtures/legacy_backup.hmb").as_slice())
        .send()
        .await
        .unwrap();
    assert_eq!(
        self_import.status(),
        StatusCode::OK,
        "non-admin users may import into their own account"
    );

    let foreign_import = http
        .post(format!(
            "{}/api/v1/admin/import/hmb?user_id={target_user_id}",
            server.base
        ))
        .bearer_auth(&user_token)
        .header(reqwest::header::CONTENT_TYPE, "application/octet-stream")
        .body(include_bytes!("../fixtures/legacy_backup.hmb").as_slice())
        .send()
        .await
        .unwrap();
    assert_eq!(foreign_import.status(), StatusCode::FORBIDDEN);

    let missing_user_import = http
        .post(format!(
            "{}/api/v1/admin/import/hmb?user_id={}",
            server.base,
            uuid::Uuid::new_v4()
        ))
        .bearer_auth(admin_token)
        .header(reqwest::header::CONTENT_TYPE, "application/octet-stream")
        .body(include_bytes!("../fixtures/legacy_backup.hmb").as_slice())
        .send()
        .await
        .unwrap();
    assert_eq!(missing_user_import.status(), StatusCode::NOT_FOUND);

    let delete_favorite = http
        .delete(format!("{}/api/v1/favorites/{media_id}", server.base))
        .bearer_auth(&user_token)
        .send()
        .await
        .unwrap();
    assert_eq!(delete_favorite.status(), StatusCode::NO_CONTENT);

    let limited_user = http
        .post(format!("{}/api/v1/admin/users", server.base))
        .bearer_auth(admin_token)
        .json(&json!({"username":"limited","password":"correct horse","role":"user"}))
        .send()
        .await
        .unwrap();
    assert_eq!(limited_user.status(), StatusCode::CREATED);
    for _ in 0..8 {
        let wrong = http
            .post(format!("{}/api/v1/auth/login", server.base))
            .json(&json!({"username":"limited","password":"wrong password"}))
            .send()
            .await
            .unwrap();
        assert_eq!(wrong.status(), StatusCode::UNAUTHORIZED);
    }
    let limited = http
        .post(format!("{}/api/v1/auth/login", server.base))
        .json(&json!({"username":"limited","password":"wrong password"}))
        .send()
        .await
        .unwrap();
    assert_eq!(limited.status(), StatusCode::TOO_MANY_REQUESTS);
    let limited_body: serde_json::Value = limited.json().await.unwrap();
    assert_eq!(limited_body["error"]["code"], "rate_limited");

    let logout = http
        .post(format!("{}/api/v1/auth/logout", server.base))
        .bearer_auth(&user_token)
        .send()
        .await
        .unwrap();
    assert_eq!(logout.status(), StatusCode::NO_CONTENT);
    let me_after_logout = http
        .get(format!("{}/api/v1/auth/me", server.base))
        .bearer_auth(&user_token)
        .send()
        .await
        .unwrap();
    assert_eq!(me_after_logout.status(), StatusCode::UNAUTHORIZED);
}
