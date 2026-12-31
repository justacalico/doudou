use doudou_server::config::Config;
use tracing_subscriber::EnvFilter;

#[tokio::main]
async fn main() -> anyhow::Result<()> {
    tracing_subscriber::fmt()
        .with_env_filter(
            EnvFilter::try_from_default_env()
                .unwrap_or_else(|_| "doudou_server=info,tower_http=info".into()),
        )
        .init();
    let config = Config::from_env()?;
    if std::env::var("DOUDOU_RESET_DB").is_ok() {
        reset_sqlite_database(&config.database_url)?;
    }
    let pool = doudou_server::db::connect_with_options(
        &config.database_url,
        config.migration_backup_command.as_deref(),
    )
    .await?;
    doudou_server::first_run::ensure_initial_owner_from_environment(&pool).await?;
    let state = doudou_server::state::AppState::new(pool, config.clone());
    if config.discovery_enabled {
        let discovery_state = state.clone();
        tokio::spawn(async move {
            if let Err(err) = doudou_server::discovery::serve(discovery_state).await {
                tracing::warn!(error = %err, "LAN discovery responder stopped");
            }
        });
    }
    let app = doudou_server::routes::router(state);
    tracing::info!(addr = %config.listen_addr, "doudou server listening");
    let listener = tokio::net::TcpListener::bind(config.listen_addr).await?;
    axum::serve(
        listener,
        app.into_make_service_with_connect_info::<std::net::SocketAddr>(),
    )
    .await?;
    Ok(())
}

fn reset_sqlite_database(database_url: &str) -> anyhow::Result<()> {
    if !database_url.starts_with("sqlite:") {
        tracing::warn!("DOUDOU_RESET_DB only applies to sqlite databases; skipping");
        return Ok(());
    }
    let path = database_url
        .trim_start_matches("sqlite:")
        .split('?')
        .next()
        .unwrap_or_default();
    if path.is_empty() || path == ":memory:" {
        return Ok(());
    }
    for suffix in ["", "-wal", "-shm"] {
        let file = format!("{path}{suffix}");
        match std::fs::remove_file(&file) {
            Ok(()) => tracing::warn!(file = %file, "database file removed by DOUDOU_RESET_DB"),
            Err(err) if err.kind() == std::io::ErrorKind::NotFound => {}
            Err(err) => anyhow::bail!("failed to remove {file}: {err}"),
        }
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::reset_sqlite_database;

    #[test]
    fn reset_removes_sqlite_files() {
        let dir = std::env::temp_dir().join(format!("doudou-reset-test-{}", std::process::id()));
        std::fs::create_dir_all(&dir).unwrap();
        let db = dir.join("test.db");
        for suffix in ["", "-wal", "-shm"] {
            std::fs::write(format!("{}{}", db.display(), suffix), b"x").unwrap();
        }
        reset_sqlite_database(&format!("sqlite:{}", db.display())).unwrap();
        for suffix in ["", "-wal", "-shm"] {
            assert!(!std::path::Path::new(&format!("{}{}", db.display(), suffix)).exists());
        }
        std::fs::remove_dir_all(&dir).unwrap();
    }

    #[test]
    fn reset_ignores_postgres_urls() {
        reset_sqlite_database("postgres://localhost/doudou").unwrap();
    }

    #[test]
    fn reset_tolerates_missing_files() {
        reset_sqlite_database("sqlite:/tmp/doudou-reset-nonexistent-file.db").unwrap();
    }
}
