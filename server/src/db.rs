use std::borrow::Cow;
use std::str::FromStr;

use anyhow::{anyhow, Context};
use sqlx::migrate::{Migrate, Migrator};
use sqlx::postgres::PgPoolOptions;
use sqlx::sqlite::{SqliteConnectOptions, SqliteJournalMode, SqlitePoolOptions};
use sqlx::{Database, PgPool, Pool, SqlitePool};

#[derive(Clone, Debug)]
pub enum DbPool {
    Postgres(PgPool),
    Sqlite(SqlitePool),
}

impl DbPool {
    pub fn is_sqlite(&self) -> bool {
        matches!(self, DbPool::Sqlite(_))
    }
}

/// Rewrites the shared Postgres-flavoured SQL into the SQLite dialect.
/// Parameter markers `$N` become `?N`, `now()` becomes SQLite's UTC clock,
/// and the Postgres-only helpers are replaced with SQLite equivalents.
pub fn translate_sql(sql: &str) -> Cow<'_, str> {
    if !sql.contains('$')
        && !sql.contains("now()")
        && !sql.contains("host(")
        && !sql.contains("pg_advisory_xact_lock")
    {
        return Cow::Borrowed(sql);
    }
    let mut out = String::with_capacity(sql.len() + 8);
    let mut chars = sql.chars().peekable();
    let mut in_quote = false;
    while let Some(c) = chars.next() {
        if c == '\'' {
            in_quote = !in_quote;
            out.push(c);
            continue;
        }
        if !in_quote && c == '$' {
            if let Some(d) = chars.peek().copied().filter(|d| d.is_ascii_digit()) {
                out.push('?');
                out.push(d);
                chars.next();
                while let Some(d) = chars.peek().copied().filter(|d| d.is_ascii_digit()) {
                    out.push(d);
                    chars.next();
                }
                continue;
            }
        }
        out.push(c);
    }
    let translated = out;
    let translated = translated.replace("now()", "datetime('now')");
    let translated = translated.replace("host(last_ip)", "last_ip");
    let translated = translated.replace("select pg_advisory_xact_lock(8461)", "select 8461");
    Cow::Owned(translated)
}

/// Identity passthrough used as the translation helper on Postgres.
pub fn identity_sql(sql: &str) -> Cow<'_, str> {
    Cow::Borrowed(sql)
}

/// Owned SQLite translation used as the translation helper on SQLite.
pub fn translate_sql_owned(sql: &str) -> Cow<'_, str> {
    Cow::Owned(translate_sql(sql).into_owned())
}

/// Converts one row into a JSON object for backup exports, decoding each
/// column by trial in a fixed order. UUID blobs become hyphenated strings and
/// byte strings hex, so both backends produce the same shape.
pub fn row_to_json<R>(row: &R) -> serde_json::Value
where
    for<'c> &'c str: sqlx::ColumnIndex<R>,
    R: sqlx::Row,
    for<'d> bool: sqlx::Decode<'d, R::Database> + sqlx::Type<R::Database>,
    for<'d> i64: sqlx::Decode<'d, R::Database> + sqlx::Type<R::Database>,
    for<'d> f64: sqlx::Decode<'d, R::Database> + sqlx::Type<R::Database>,
    for<'d> uuid::Uuid: sqlx::Decode<'d, R::Database> + sqlx::Type<R::Database>,
    for<'d> String: sqlx::Decode<'d, R::Database> + sqlx::Type<R::Database>,
    for<'d> Vec<u8>: sqlx::Decode<'d, R::Database> + sqlx::Type<R::Database>,
    for<'d> serde_json::Value: sqlx::Decode<'d, R::Database> + sqlx::Type<R::Database>,
    for<'d> chrono::DateTime<chrono::Utc>: sqlx::Decode<'d, R::Database> + sqlx::Type<R::Database>,
{
    use sqlx::{Column as _, ValueRef as _};
    let mut out = serde_json::Map::new();
    for column in row.columns() {
        let name = column.name();
        if row.try_get_raw(name).map(|v| v.is_null()).unwrap_or(true) {
            out.insert(name.to_string(), serde_json::Value::Null);
            continue;
        }
        let value = if let Ok(v) = row.try_get::<uuid::Uuid, _>(name) {
            serde_json::json!(v.to_string())
        } else if let Ok(v) = row.try_get::<i64, _>(name) {
            serde_json::json!(v)
        } else if let Ok(v) = row.try_get::<f64, _>(name) {
            serde_json::json!(v)
        } else if let Ok(v) = row.try_get::<bool, _>(name) {
            serde_json::json!(v)
        } else if let Ok(v) = row.try_get::<chrono::DateTime<chrono::Utc>, _>(name) {
            serde_json::json!(v)
        } else if let Ok(v) = row.try_get::<serde_json::Value, _>(name) {
            v
        } else if let Ok(v) = row.try_get::<String, _>(name) {
            serde_json::json!(v)
        } else if let Ok(v) = row.try_get::<Vec<u8>, _>(name) {
            serde_json::json!(hex::encode(v))
        } else {
            serde_json::Value::Null
        };
        out.insert(name.to_string(), value);
    }
    serde_json::Value::Object(out)
}

/// Runs a query builder against whichever backend the pool holds. The builder
/// expression is instantiated once per backend, so each arm compiles against
/// its concrete pool type while sharing a single SQL source. The `$tr` ident
/// binds a translation helper for extra statements inside the body: identity
/// on Postgres, the SQLite rewrite on SQLite.
#[macro_export]
macro_rules! dbx {
    ($pool:expr, $sqltext:expr, ($sql:ident, $db:ident) => $body:expr) => {
        $crate::dbx!($pool, $sqltext, ($sql, $db, _tr, _begin) => $body)
    };
    ($pool:expr, $sqltext:expr, ($sql:ident, $db:ident, $tr:ident) => $body:expr) => {
        $crate::dbx!($pool, $sqltext, ($sql, $db, $tr, _begin) => $body)
    };
    ($pool:expr, $sqltext:expr, ($sql:ident, $db:ident, $tr:ident, $begin:ident) => $body:expr) => {{
        match $pool {
            $crate::db::DbPool::Postgres(ref $db) => {
                let sql_text = $sqltext;
                let $sql: &str = sql_text.as_ref();
                #[allow(unused)]
                let $tr: for<'a> fn(&'a str) -> std::borrow::Cow<'a, str> = $crate::db::identity_sql;
                #[allow(unused)]
                let $begin: &'static str = "begin";
                $body.await
            }
            $crate::db::DbPool::Sqlite(ref $db) => {
                let sql_text = $sqltext;
                let translated = $crate::db::translate_sql(sql_text.as_ref());
                let $sql: &str = translated.as_ref();
                #[allow(unused)]
                let $tr: for<'a> fn(&'a str) -> std::borrow::Cow<'a, str> = $crate::db::translate_sql_owned;
                #[allow(unused)]
                let $begin: &'static str = "begin immediate";
                $body.await
            }
        }
    }};
}

async fn migrations_dirty<DB>(pool: &Pool<DB>, migrator: &Migrator) -> anyhow::Result<bool>
where
    DB: Database,
    DB::Connection: Migrate,
{
    let mut conn = pool.acquire().await?;
    conn.ensure_migrations_table().await?;
    if conn.dirty_version().await?.is_some() {
        return Ok(true);
    }
    let applied = conn.list_applied_migrations().await?;
    if applied
        .iter()
        .any(|entry| !migrator.version_exists(entry.version))
    {
        return Ok(true);
    }
    for migration in migrator.iter() {
        if migration.migration_type.is_down_migration() {
            continue;
        }
        let Some(applied_migration) = applied
            .iter()
            .find(|entry| entry.version == migration.version)
        else {
            return Ok(true);
        };
        if applied_migration.checksum != migration.checksum {
            return Ok(true);
        }
    }
    Ok(false)
}

async fn run_migration_backup(command: &str) -> anyhow::Result<()> {
    let mut parts = command.split_whitespace();
    let program = parts
        .next()
        .ok_or_else(|| anyhow!("migration backup command is empty"))?;
    let output = tokio::process::Command::new(program)
        .args(parts)
        .stdin(std::process::Stdio::null())
        .output()
        .await
        .context("failed to start migration backup command")?;
    if !output.status.success() {
        return Err(anyhow!(
            "migration backup command exited with {}",
            output.status
        ));
    }
    Ok(())
}

pub async fn connect(database_url: &str) -> anyhow::Result<DbPool> {
    connect_with_options(database_url, None).await
}

pub async fn connect_with_options(
    database_url: &str,
    migration_backup_command: Option<&str>,
) -> anyhow::Result<DbPool> {
    if database_url.starts_with("sqlite:") {
        let options = SqliteConnectOptions::from_str(database_url)
            .context("invalid sqlite database url")?
            .create_if_missing(true)
            .foreign_keys(true)
            .journal_mode(SqliteJournalMode::Wal);
        let pool = SqlitePoolOptions::new()
            .max_connections(4)
            .connect_with(options)
            .await?;
        if let Some(command) = migration_backup_command {
            if migrations_dirty(&pool, &sqlx::migrate!("./migrations/sqlite")).await? {
                run_migration_backup(command).await?;
            }
        }
        sqlx::migrate!("./migrations/sqlite")
            .run(&pool)
            .await
            .context(
                "database migration failed; restore the pre-migration backup before rolling back",
            )?;
        return Ok(DbPool::Sqlite(pool));
    }
    let pool = PgPoolOptions::new()
        .max_connections(12)
        .connect(database_url)
        .await?;
    if let Some(command) = migration_backup_command {
        if migrations_dirty(&pool, &sqlx::migrate!("./migrations/postgres")).await? {
            run_migration_backup(command).await?;
        }
    }
    sqlx::migrate!("./migrations/postgres")
        .run(&pool)
        .await
        .context(
            "database migration failed; restore the pre-migration backup before rolling back",
        )?;
    Ok(DbPool::Postgres(pool))
}

#[cfg(test)]
mod tests {
    use super::translate_sql;

    #[test]
    fn translates_parameter_markers() {
        assert_eq!(
            translate_sql("select * from users where id = $1 and x = $21"),
            "select * from users where id = ?1 and x = ?21"
        );
    }

    #[test]
    fn keeps_dollar_inside_string_literals() {
        assert_eq!(
            translate_sql("select '$1' where id = $1"),
            "select '$1' where id = ?1"
        );
    }

    #[test]
    fn translates_clock_and_inet_helpers() {
        assert_eq!(
            translate_sql("update sessions set revoked_at = now() where id = $1"),
            "update sessions set revoked_at = datetime('now') where id = ?1"
        );
        assert_eq!(
            translate_sql("select host(last_ip) as last_ip from sessions"),
            "select last_ip as last_ip from sessions"
        );
        assert_eq!(
            translate_sql("select pg_advisory_xact_lock(8461)"),
            "select 8461"
        );
    }

    #[test]
    fn leaves_plain_sql_untouched() {
        let sql = "select id from users";
        assert!(matches!(translate_sql(sql), std::borrow::Cow::Borrowed(_)));
    }

    #[test]
    fn migration_sets_stay_in_lockstep() {
        let root = env!("CARGO_MANIFEST_DIR");
        let mut postgres: Vec<_> = std::fs::read_dir(format!("{root}/migrations/postgres"))
            .unwrap()
            .map(|entry| entry.unwrap().file_name().into_string().unwrap())
            .collect();
        let mut sqlite: Vec<_> = std::fs::read_dir(format!("{root}/migrations/sqlite"))
            .unwrap()
            .map(|entry| entry.unwrap().file_name().into_string().unwrap())
            .collect();
        postgres.sort();
        sqlite.sort();
        assert_eq!(
            postgres, sqlite,
            "every migration must exist in both dialects under the same name"
        );
    }
}
