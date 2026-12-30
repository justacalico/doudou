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
