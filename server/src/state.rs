use std::sync::Arc;

use dashmap::DashMap;
use tokio::sync::broadcast;

use crate::config::Config;
use crate::db::DbPool;

#[derive(Clone)]
pub struct AppState {
    pub pool: DbPool,
    pub config: Arc<Config>,
    pub events: broadcast::Sender<crate::events::EventMessage>,
    pub login_attempts: Arc<DashMap<String, (u32, std::time::Instant)>>,
    pub http: reqwest::Client,
}

impl AppState {
    pub fn new(pool: DbPool, config: Config) -> Self {
        let (events, _) = broadcast::channel(512);
        Self {
            pool,
            config: Arc::new(config),
            events,
            login_attempts: Arc::new(DashMap::new()),
            http: reqwest::Client::builder()
                .user_agent(concat!("DoudouServer/", env!("CARGO_PKG_VERSION")))
                .build()
                .expect("reqwest client"),
        }
    }
}
