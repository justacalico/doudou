use chrono::{DateTime, Utc};
use serde::{Deserialize, Serialize};
use serde_json::Value;
use uuid::Uuid;

#[derive(Clone, Copy, Debug, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "lowercase")]
pub enum Role {
    Admin,
    User,
}

impl Role {
    pub fn as_str(self) -> &'static str {
        match self {
            Role::Admin => "admin",
            Role::User => "user",
        }
    }

    pub fn parse(value: &str) -> Option<Self> {
        match value {
            "admin" => Some(Role::Admin),
            "user" => Some(Role::User),
            _ => None,
        }
    }
}

#[derive(Clone, Debug, Serialize)]
pub struct SessionEntry {
    pub id: Uuid,
    pub user_id: Uuid,
    pub device_name: Option<String>,
    pub created_at: DateTime<Utc>,
    pub expires_at: DateTime<Utc>,
    pub last_seen_at: Option<DateTime<Utc>>,
    pub last_ip: Option<String>,
    pub current: bool,
}

#[derive(Clone, Debug, Serialize)]
pub struct User {
    pub id: Uuid,
    pub username: String,
    pub role: Role,
    pub created_at: DateTime<Utc>,
    pub disabled_at: Option<DateTime<Utc>>,
    pub password_change_required: bool,
}

#[derive(Debug, Deserialize)]
pub struct LoginRequest {
    pub username: String,
    pub password: String,
    pub device_name: Option<String>,
}

#[derive(Debug, Serialize)]
pub struct LoginResponse {
    pub token: String,
    pub expires_at: DateTime<Utc>,
    pub user: User,
}

#[derive(Debug, Deserialize)]
pub struct ChangePasswordRequest {
    pub current_password: String,
    pub new_password: String,
}

#[derive(Debug, Deserialize)]
pub struct CreateUserRequest {
    pub username: String,
    pub password: String,
    pub role: Role,
}

#[derive(Debug, Deserialize)]
pub struct UpdateUserRequest {
    pub password: Option<String>,
    pub role: Option<Role>,
    pub disabled: Option<bool>,
}

#[derive(Clone, Copy, Debug, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "snake_case")]
pub enum BackendKind {
    Subsonic,
    Jellyfin,
    Plex,
    YoutubeMusic,
}

impl BackendKind {
    pub fn as_str(self) -> &'static str {
        match self {
            Self::Subsonic => "subsonic",
            Self::Jellyfin => "jellyfin",
            Self::Plex => "plex",
            Self::YoutubeMusic => "youtube_music",
        }
    }

    pub fn parse(value: &str) -> Option<Self> {
        match value {
            "subsonic" | "opensubsonic" => Some(Self::Subsonic),
            "jellyfin" => Some(Self::Jellyfin),
            "plex" => Some(Self::Plex),
            "youtube_music" | "youtubeMusic" => Some(Self::YoutubeMusic),
            _ => None,
        }
    }
}

#[derive(Clone, Debug, Serialize)]
pub struct Backend {
    pub id: Uuid,
    pub name: String,
    pub kind: BackendKind,
    pub base_url: String,
    pub username: Option<String>,
    pub enabled: bool,
    pub capabilities: Vec<String>,
    pub created_at: DateTime<Utc>,
    pub updated_at: DateTime<Utc>,
}

#[derive(Clone, Debug)]
pub struct BackendRecord {
    pub backend: Backend,
    pub secret: Option<String>,
}

#[derive(Debug, Deserialize)]
pub struct BackendInput {
    pub name: String,
    pub kind: BackendKind,
    pub base_url: Option<String>,
    pub username: Option<String>,
    pub secret: Option<String>,
    pub enabled: Option<bool>,
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct MediaItem {
    pub id: Uuid,
    pub backend_id: Uuid,
    pub backend_item_id: String,
    pub kind: String,
    pub title: String,
    pub artists: Vec<String>,
    pub album: Option<String>,
    pub album_id: Option<String>,
    pub duration_seconds: Option<i32>,
    pub artwork_url: Option<String>,
    #[serde(skip)]
    pub source_artwork_url: Option<String>,
    pub stream_url: String,
    pub metadata: Value,
}

#[derive(Clone, Debug)]
pub struct ExternalMediaItem {
    pub backend_item_id: String,
    pub kind: String,
    pub title: String,
    pub artists: Vec<String>,
    pub album: Option<String>,
    pub album_id: Option<String>,
    pub duration_seconds: Option<i32>,
    pub artwork_url: Option<String>,
    pub metadata: Value,
}

#[derive(Debug, Serialize)]
pub struct Page<T> {
    pub items: Vec<T>,
    pub next_cursor: Option<String>,
}

#[derive(Debug, Serialize)]
pub struct SearchResults {
    pub songs: Page<MediaItem>,
    pub albums: Page<MediaItem>,
    pub artists: Page<MediaItem>,
}

#[derive(Debug, Deserialize)]
pub struct SetupRequest {
    pub username: String,
    pub password: String,
}

#[derive(Debug, Serialize)]
pub struct SetupStatus {
    pub required: bool,
}

#[derive(Debug, Serialize)]
pub struct UpdateCapability {
    pub capable: bool,
    pub rollback_available: bool,
    pub latest_version: Option<String>,
    pub update_available: bool,
}

#[derive(Debug, Serialize)]
pub struct MetaResponse {
    pub server_version: String,
    pub api_version: String,
    pub minimum_client_version: String,
    pub capabilities: Vec<String>,
    pub update: UpdateCapability,
    pub security_warnings: Vec<String>,
    pub setup_required: bool,
}

#[derive(Debug, Deserialize)]
pub struct FavoriteInput {
    pub media: ExternalMediaItemInput,
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct ExternalMediaItemInput {
    pub backend_id: Uuid,
    pub backend_item_id: String,
    pub kind: String,
    pub title: String,
    pub artists: Option<Vec<String>>,
    pub album: Option<String>,
    pub album_id: Option<String>,
    pub duration_seconds: Option<i32>,
    pub artwork_url: Option<String>,
    pub metadata: Option<Value>,
}

#[derive(Debug, Deserialize)]
pub struct UpstreamPlaylistInput {
    pub name: String,
    pub song_ids: Option<Vec<String>>,
}

#[derive(Debug, Serialize)]
pub struct UpstreamPlaylist {
    pub id: String,
}

#[derive(Debug, Deserialize)]
pub struct UpstreamPlaylistItemsInput {
    pub song_ids: Vec<String>,
}

#[derive(Debug, Deserialize)]
pub struct CreatePlaylistRequest {
    pub title: String,
    pub description: Option<String>,
}

#[derive(Debug, Serialize)]
pub struct Playlist {
    pub id: Uuid,
    pub owner_id: Uuid,
    pub title: String,
    pub description: Option<String>,
    pub item_count: i64,
    pub created_at: DateTime<Utc>,
    pub updated_at: DateTime<Utc>,
}

#[derive(Debug, Deserialize)]
pub struct PlaylistItemInput {
    pub media: ExternalMediaItemInput,
    pub position: Option<i32>,
}

#[derive(Debug, Deserialize)]
pub struct ProgressInput {
    pub media: ExternalMediaItemInput,
    pub position_ms: i64,
    pub duration_ms: Option<i64>,
    pub device_id: Option<String>,
}

#[derive(Debug, Deserialize)]
pub struct HistoryInput {
    pub media: ExternalMediaItemInput,
    pub played_at: Option<DateTime<Utc>>,
    pub position_ms: Option<i64>,
    pub device_id: Option<String>,
}

#[derive(Debug, Serialize)]
pub struct HistoryEntry {
    pub id: Uuid,
    pub media: MediaItem,
    pub played_at: DateTime<Utc>,
    pub position_ms: Option<i64>,
    pub device_id: Option<String>,
}

#[derive(Debug, Serialize)]
pub struct ProgressEntry {
    pub media: MediaItem,
    pub position_ms: i64,
    pub duration_ms: Option<i64>,
    pub device_id: Option<String>,
    pub updated_at: DateTime<Utc>,
}

#[derive(Debug, Deserialize)]
pub struct QueueInput {
    pub device_id: String,
    pub media: Vec<ExternalMediaItemInput>,
    pub current_index: i32,
    pub position_ms: i64,
}

#[derive(Debug, Serialize)]
pub struct QueueState {
    pub device_id: String,
    pub media: Vec<MediaItem>,
    pub current_index: i32,
    pub position_ms: i64,
    pub updated_at: DateTime<Utc>,
}

#[derive(Debug, Deserialize)]
pub struct DownloadInput {
    pub device_id: String,
    pub media: ExternalMediaItemInput,
    pub state: String,
    pub file_size: Option<i64>,
}

#[derive(Debug, Serialize)]
pub struct DownloadRecord {
    pub device_id: String,
    pub media: MediaItem,
    pub state: String,
    pub file_size: Option<i64>,
    pub updated_at: DateTime<Utc>,
}

#[derive(Debug, Serialize)]
pub struct DownloadSummary {
    pub device_id: Option<String>,
    pub total_records: i64,
    pub complete_records: i64,
    pub missing_records: i64,
    pub total_bytes: i64,
}

#[derive(Debug, Serialize)]
pub struct AuditEntry {
    pub id: Uuid,
    pub actor_id: Option<Uuid>,
    pub action: String,
    pub target: Option<String>,
    pub details: Value,
    pub created_at: DateTime<Utc>,
}

#[derive(Debug, Deserialize)]
pub struct ServerSettingsInput {
    pub settings: serde_json::Map<String, Value>,
}

#[derive(Debug, Serialize)]
pub struct ImportReport {
    pub imported: usize,
    pub skipped: usize,
    pub duplicates: usize,
    pub failed: usize,
    pub messages: Vec<String>,
}
