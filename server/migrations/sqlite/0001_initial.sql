create table users (
    id blob primary key,
    username text not null,
    lower_username text not null unique,
    password_hash text not null,
    role text not null check (role in ('admin', 'user')),
    created_at text not null default (datetime('now')),
    updated_at text not null default (datetime('now')),
    disabled_at text
);

create table sessions (
    id blob primary key,
    user_id blob not null references users(id) on delete cascade,
    token_hash blob not null unique,
    device_name text,
    created_at text not null default (datetime('now')),
    expires_at text not null,
    revoked_at text,
    last_seen_at text,
    last_ip text
);
create index sessions_user_idx on sessions(user_id);
create index sessions_expiry_idx on sessions(expires_at);

create table backends (
    id blob primary key,
    name text not null,
    kind text not null check (kind in ('subsonic', 'jellyfin', 'plex', 'youtube_music')),
    base_url text not null default '',
    username text,
    secret text,
    enabled integer not null default true,
    capabilities text not null default '[]',
    created_by blob references users(id) on delete set null,
    created_at text not null default (datetime('now')),
    updated_at text not null default (datetime('now'))
);

create table media_items (
    id blob primary key,
    backend_id blob not null references backends(id) on delete cascade,
    backend_item_id text not null,
    kind text not null,
    title text not null,
    artists text not null default '[]',
    album text,
    album_id text,
    duration_seconds integer,
    artwork_url text,
    metadata text not null default '{}',
    created_at text not null default (datetime('now')),
    updated_at text not null default (datetime('now')),
    unique(backend_id, backend_item_id, kind)
);
create index media_items_backend_idx on media_items(backend_id, kind);

create table favorites (
    user_id blob not null references users(id) on delete cascade,
    media_id blob not null references media_items(id) on delete cascade,
    created_at text not null default (datetime('now')),
    primary key(user_id, media_id)
);

create table playlists (
    id blob primary key,
    owner_id blob not null references users(id) on delete cascade,
    title text not null,
    description text,
    created_at text not null default (datetime('now')),
    updated_at text not null default (datetime('now'))
);
create index playlists_owner_idx on playlists(owner_id);

create table playlist_items (
    playlist_id blob not null references playlists(id) on delete cascade,
    media_id blob not null references media_items(id) on delete cascade,
    position integer not null,
    added_by blob references users(id) on delete set null,
    added_at text not null default (datetime('now')),
    primary key(playlist_id, media_id)
);
create index playlist_items_order_idx on playlist_items(playlist_id, position);

create table history (
    id blob primary key,
    user_id blob not null references users(id) on delete cascade,
    media_id blob not null references media_items(id) on delete cascade,
    played_at text not null default (datetime('now')),
    position_ms bigint,
    device_id text
);
create index history_user_time_idx on history(user_id, played_at desc);

create table playback_progress (
    user_id blob not null references users(id) on delete cascade,
    media_id blob not null references media_items(id) on delete cascade,
    position_ms bigint not null,
    duration_ms bigint,
    device_id text,
    updated_at text not null default (datetime('now')),
    primary key(user_id, media_id)
);

create table queues (
    user_id blob not null references users(id) on delete cascade,
    device_id text not null,
    media_ids text not null default '[]',
    current_index integer not null default 0,
    position_ms bigint not null default 0,
    updated_at text not null default (datetime('now')),
    primary key(user_id, device_id)
);

create table download_records (
    user_id blob not null references users(id) on delete cascade,
    device_id text not null,
    media_id blob not null references media_items(id) on delete cascade,
    state text not null,
    file_size bigint,
    updated_at text not null default (datetime('now')),
    primary key(user_id, device_id, media_id)
);

create table events (
    id integer primary key,
    user_id blob references users(id) on delete cascade,
    aggregate text not null,
    aggregate_id text,
    payload text not null default '{}',
    created_at text not null default (datetime('now'))
);
create index events_id_idx on events(id);

create table audit_log (
    id blob primary key,
    actor_id blob references users(id) on delete set null,
    action text not null,
    target text,
    details text not null default '{}',
    created_at text not null default (datetime('now'))
);
create index audit_log_time_idx on audit_log(created_at desc);

create table server_settings (
    key text primary key,
    value text not null,
    updated_by blob references users(id) on delete set null,
    updated_at text not null default (datetime('now'))
);

create table import_reports (
    id blob primary key,
    actor_id blob references users(id) on delete set null,
    source_format text not null,
    report text not null,
    created_at text not null default (datetime('now'))
);
