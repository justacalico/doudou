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
    let pool = doudou_server::db::connect(&config.database_url).await?;
    let state = doudou_server::state::AppState::new(pool, config.clone());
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
