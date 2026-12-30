use anyhow::{anyhow, Context};
use sqlx::migrate::Migrate;
use sqlx::postgres::PgPoolOptions;
use sqlx::PgPool;

async fn pending_or_inconsistent_migrations(pool: &PgPool) -> anyhow::Result<bool> {
    let migrator = sqlx::migrate!("./migrations");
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

pub async fn connect(database_url: &str) -> anyhow::Result<PgPool> {
    connect_with_options(database_url, None).await
}

pub async fn connect_with_options(
    database_url: &str,
    migration_backup_command: Option<&str>,
) -> anyhow::Result<PgPool> {
    let pool = PgPoolOptions::new()
        .max_connections(12)
        .connect(database_url)
        .await?;
    if let Some(command) = migration_backup_command {
        if pending_or_inconsistent_migrations(&pool).await? {
            run_migration_backup(command).await?;
        }
    }
    sqlx::migrate!("./migrations").run(&pool).await.context(
        "database migration failed; restore the pre-migration backup before rolling back",
    )?;
    Ok(pool)
}
