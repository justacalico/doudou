create extension if not exists pgcrypto;

create table users (
    id uuid primary key default gen_random_uuid(),
    username text not null,
    lower_username text not null unique,
    password_hash text not null,
    role text not null check (role in ('admin', 'user')),
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now(),
    disabled_at timestamptz
);

create table sessions (
    id uuid primary key default gen_random_uuid(),
    user_id uuid not null references users(id) on delete cascade,
    token_hash bytea not null unique,
    device_name text,
    created_at timestamptz not null default now(),
    expires_at timestamptz not null,
    revoked_at timestamptz,
    last_seen_at timestamptz,
    last_ip inet
);
create index sessions_user_idx on sessions(user_id);
create index sessions_expiry_idx on sessions(expires_at);

create table backends (
    id uuid primary key default gen_random_uuid(),
    name text not null,
    kind text not null check (kind in ('subsonic', 'jellyfin', 'plex', 'youtube_music')),
    base_url text not null default '',
    username text,
    secret text,
    enabled boolean not null default true,
    capabilities jsonb not null default '[]'::jsonb,
    created_by uuid references users(id) on delete set null,
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now()
);

create table media_items (
    id uuid primary key default gen_random_uuid(),
    backend_id uuid not null references backends(id) on delete cascade,
    backend_item_id text not null,
    kind text not null,
    title text not null,
    artists jsonb not null default '[]'::jsonb,
    album text,
    album_id text,
    duration_seconds integer,
    artwork_url text,
    metadata jsonb not null default '{}'::jsonb,
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now(),
    unique(backend_id, backend_item_id, kind)
);
create index media_items_backend_idx on media_items(backend_id, kind);

create table favorites (
    user_id uuid not null references users(id) on delete cascade,
    media_id uuid not null references media_items(id) on delete cascade,
    created_at timestamptz not null default now(),
    primary key(user_id, media_id)
);

create table playlists (
    id uuid primary key default gen_random_uuid(),
    owner_id uuid not null references users(id) on delete cascade,
    title text not null,
    description text,
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now()
);
create index playlists_owner_idx on playlists(owner_id);

create table playlist_items (
    playlist_id uuid not null references playlists(id) on delete cascade,
    media_id uuid not null references media_items(id) on delete cascade,
    position integer not null,
    added_by uuid references users(id) on delete set null,
    added_at timestamptz not null default now(),
    primary key(playlist_id, media_id)
);
create index playlist_items_order_idx on playlist_items(playlist_id, position);

create table history (
    id uuid primary key default gen_random_uuid(),
    user_id uuid not null references users(id) on delete cascade,
    media_id uuid not null references media_items(id) on delete cascade,
    played_at timestamptz not null default now(),
    position_ms bigint,
    device_id text
);
create index history_user_time_idx on history(user_id, played_at desc);

create table playback_progress (
    user_id uuid not null references users(id) on delete cascade,
    media_id uuid not null references media_items(id) on delete cascade,
    position_ms bigint not null,
    duration_ms bigint,
    device_id text,
    updated_at timestamptz not null default now(),
    primary key(user_id, media_id)
);

create table queues (
    user_id uuid not null references users(id) on delete cascade,
    device_id text not null,
    media_ids jsonb not null default '[]'::jsonb,
    current_index integer not null default 0,
    position_ms bigint not null default 0,
    updated_at timestamptz not null default now(),
    primary key(user_id, device_id)
);

create table download_records (
    user_id uuid not null references users(id) on delete cascade,
    device_id text not null,
    media_id uuid not null references media_items(id) on delete cascade,
    state text not null,
    file_size bigint,
    updated_at timestamptz not null default now(),
    primary key(user_id, device_id, media_id)
);

create table events (
    id bigserial primary key,
    user_id uuid references users(id) on delete cascade,
    aggregate text not null,
    aggregate_id text,
    payload jsonb not null default '{}'::jsonb,
    created_at timestamptz not null default now()
);
create index events_id_idx on events(id);

create table audit_log (
    id uuid primary key default gen_random_uuid(),
    actor_id uuid references users(id) on delete set null,
    action text not null,
    target text,
    details jsonb not null default '{}'::jsonb,
    created_at timestamptz not null default now()
);
create index audit_log_time_idx on audit_log(created_at desc);

create table server_settings (
    key text primary key,
    value jsonb not null,
    updated_by uuid references users(id) on delete set null,
    updated_at timestamptz not null default now()
);

create table import_reports (
    id uuid primary key default gen_random_uuid(),
    actor_id uuid references users(id) on delete set null,
    source_format text not null,
    report jsonb not null,
    created_at timestamptz not null default now()
);
