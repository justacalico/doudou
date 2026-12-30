use std::env;
use std::net::SocketAddr;

#[derive(Clone, Debug)]
pub struct Config {
    pub database_url: String,
    pub listen_addr: SocketAddr,
    pub server_version: String,
    pub api_version: String,
    pub minimum_client_version: String,
    pub session_days: i64,
    pub login_attempts_per_minute: u32,
    pub update_manifest_url: Option<String>,
    pub update_command: Option<String>,
    pub migration_backup_command: Option<String>,
    pub restart_command: Option<String>,
    pub rollback_command: Option<String>,
    pub public_url: Option<String>,
    pub discovery_enabled: bool,
    pub discovery_port: u16,
}

impl Config {
    pub fn from_env() -> anyhow::Result<Self> {
        let host = env::var("DOUDOU_HOST").unwrap_or_else(|_| "0.0.0.0".to_string());
        let port = env::var("DOUDOU_PORT")
            .ok()
            .and_then(|v| v.parse::<u16>().ok())
            .unwrap_or(8461);
        Ok(Self {
            database_url: env::var("DATABASE_URL")
                .or_else(|_| env::var("DOUDOU_DATABASE_URL"))
                .unwrap_or_else(|_| "postgres://doudou:doudou@localhost:5432/doudou".to_string()),
            listen_addr: format!("{host}:{port}").parse()?,
            server_version: env!("CARGO_PKG_VERSION").to_string(),
            api_version: "1.0.0".to_string(),
            minimum_client_version: "24.1.0".to_string(),
            session_days: env::var("DOUDOU_SESSION_DAYS")
                .ok()
                .and_then(|v| v.parse().ok())
                .unwrap_or(30),
            login_attempts_per_minute: env::var("DOUDOU_LOGIN_ATTEMPTS_PER_MINUTE")
                .ok()
                .and_then(|v| v.parse().ok())
                .unwrap_or(8),
            update_manifest_url: env::var("DOUDOU_UPDATE_MANIFEST_URL").ok(),
            update_command: env::var("DOUDOU_UPDATE_COMMAND").ok(),
            migration_backup_command: env::var("DOUDOU_MIGRATION_BACKUP_COMMAND").ok(),
            restart_command: env::var("DOUDOU_RESTART_COMMAND").ok(),
            rollback_command: env::var("DOUDOU_ROLLBACK_COMMAND").ok(),
            public_url: env::var("DOUDOU_PUBLIC_URL").ok(),
            discovery_enabled: env::var("DOUDOU_DISCOVERY_ENABLED")
                .map(|v| !matches!(v.as_str(), "0" | "false" | "no"))
                .unwrap_or(true),
            discovery_port: env::var("DOUDOU_DISCOVERY_PORT")
                .ok()
                .and_then(|v| v.parse().ok())
                .unwrap_or(8462),
        })
    }

    pub fn http_warning(&self) -> Option<&'static str> {
        match self.public_url.as_deref() {
            Some(url) if url.starts_with("http://") => Some("plain_http_public_url"),
            _ => None,
        }
    }
}

#[cfg(test)]
mod tests {
    use super::Config;

    #[test]
    fn detects_plain_http_public_url() {
        let mut config = Config::from_env().unwrap();
        config.public_url = Some("http://music.example".into());
        assert_eq!(config.http_warning(), Some("plain_http_public_url"));
        config.public_url = Some("https://music.example".into());
        assert_eq!(config.http_warning(), None);
    }

    #[test]
    fn discovery_defaults_enabled_on_port_8462() {
        let config = Config::from_env().unwrap();
        assert!(config.discovery_enabled);
        assert_eq!(config.discovery_port, 8462);
    }
}
