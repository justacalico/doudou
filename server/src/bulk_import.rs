use std::collections::HashMap;

use uuid::Uuid;

use crate::error::{ApiError, ApiResult};
use crate::models::ExternalMediaItemInput;
use crate::state::AppState;

pub struct PlaylistImport {
    pub title: String,
    pub items: Vec<ExternalMediaItemInput>,
}

pub struct ImportBundle {
    pub favorites: Vec<ExternalMediaItemInput>,
    pub history: Vec<ExternalMediaItemInput>,
    pub playlists: Vec<PlaylistImport>,
}

pub struct WriteOutcome {
    pub imported: usize,
    pub failed: usize,
}

fn values_placeholders(rows: usize, cols: usize) -> String {
    let mut out = String::new();
    let mut index = 1;
    for row in 0..rows {
        if row > 0 {
            out.push(',');
        }
        out.push('(');
        for col in 0..cols {
            if col > 0 {
                out.push(',');
            }
            out.push('$');
            out.push_str(&index.to_string());
            index += 1;
        }
        out.push(')');
    }
    out
}

pub async fn write_import(
    state: &AppState,
    target_user: Uuid,
    bundle: ImportBundle,
) -> ApiResult<WriteOutcome> {
    crate::dbx!(&state.pool, "", (_sql, db, tr, _begin) => async move {
        let mut tx = db.begin().await?;
        let mut imported = 0usize;
        let mut failed = 0usize;

        let mut unique: HashMap<(Uuid, String, String), &ExternalMediaItemInput> = HashMap::new();
        for item in bundle
            .favorites
            .iter()
            .chain(bundle.history.iter())
            .chain(bundle.playlists.iter().flat_map(|playlist| playlist.items.iter()))
        {
            unique.insert(
                (item.backend_id, item.backend_item_id.clone(), item.kind.clone()),
                item,
            );
        }
        let unique: Vec<&ExternalMediaItemInput> = unique.into_values().collect();

        for chunk in unique.chunks(50) {
            let raw = format!(
                "insert into media_items (id, backend_id, backend_item_id, kind, title, artists, album, album_id, duration_seconds, artwork_url, metadata) values {} on conflict (backend_id, backend_item_id, kind) do nothing",
                values_placeholders(chunk.len(), 11)
            );
            let text = tr(&raw).into_owned();
            let mut query = sqlx::query(&text);
            for item in chunk {
                let artists_json = serde_json::to_value(item.artists.clone().unwrap_or_default())
                    .unwrap_or_else(|_| serde_json::json!([]));
                query = query
                    .bind(Uuid::new_v4())
                    .bind(item.backend_id)
                    .bind(&item.backend_item_id)
                    .bind(&item.kind)
                    .bind(&item.title)
                    .bind(artists_json)
                    .bind(&item.album)
                    .bind(&item.album_id)
                    .bind(item.duration_seconds)
                    .bind(&item.artwork_url)
                    .bind(item.metadata.clone().unwrap_or_else(|| serde_json::json!({})));
            }
            if query.execute(&mut *tx).await.is_err() {
                failed += chunk.len();
            }
        }

        let mut media_ids: HashMap<(Uuid, String, String), Uuid> = HashMap::new();
        let mut by_backend: HashMap<(Uuid, String), Vec<String>> = HashMap::new();
        for item in &unique {
            by_backend
                .entry((item.backend_id, item.kind.clone()))
                .or_default()
                .push(item.backend_item_id.clone());
        }
        for ((backend_id, kind), item_ids) in &by_backend {
            for chunk in item_ids.chunks(200) {
                let raw = format!(
                    "select id, backend_item_id from media_items where backend_id = $1 and kind = $2 and backend_item_id in ({})",
                    (0..chunk.len())
                        .map(|i| format!("${}", i + 3))
                        .collect::<Vec<_>>()
                        .join(",")
                );
                let text = tr(&raw).into_owned();
                let mut query = sqlx::query(&text).bind(backend_id).bind(kind);
                for id in chunk {
                    query = query.bind(id);
                }
                let rows = query.fetch_all(&mut *tx).await?;
                for row in rows {
                    use sqlx::Row;
                    let id: Uuid = row.get("id");
                    let item_id: String = row.get("backend_item_id");
                    media_ids.insert((*backend_id, item_id, kind.clone()), id);
                }
            }
        }

        let resolve = |item: &ExternalMediaItemInput| {
            media_ids
                .get(&(item.backend_id, item.backend_item_id.clone(), item.kind.clone()))
                .copied()
        };

        let favorite_rows: Vec<Uuid> = bundle
            .favorites
            .iter()
            .filter_map(|item| resolve(item))
            .collect();
        failed += bundle.favorites.len() - favorite_rows.len();
        imported += favorite_rows.len();
        for chunk in favorite_rows.chunks(200) {
            let raw = format!(
                "insert into favorites (user_id, media_id) values {} on conflict do nothing",
                values_placeholders(chunk.len(), 2)
            );
            let text = tr(&raw).into_owned();
            let mut query = sqlx::query(&text);
            for media_id in chunk {
                query = query.bind(target_user).bind(media_id);
            }
            query.execute(&mut *tx).await?;
        }

        let history_rows: Vec<Uuid> = bundle
            .history
            .iter()
            .filter_map(|item| resolve(item))
            .collect();
        failed += bundle.history.len() - history_rows.len();
        imported += history_rows.len();
        for chunk in history_rows.chunks(100) {
            let raw = format!(
                "insert into history (id, user_id, media_id, device_id) values {}",
                values_placeholders(chunk.len(), 4)
            );
            let text = tr(&raw).into_owned();
            let mut query = sqlx::query(&text);
            for media_id in chunk {
                query = query
                    .bind(Uuid::new_v4())
                    .bind(target_user)
                    .bind(media_id)
                    .bind("legacy-import");
            }
            query.execute(&mut *tx).await?;
        }

        for playlist in &bundle.playlists {
            let playlist_id = Uuid::new_v4();
            let text = tr("insert into playlists (id, owner_id, title, description) values ($1,$2,$3,$4)").into_owned();
            sqlx::query(&text)
                .bind(playlist_id)
                .bind(target_user)
                .bind(&playlist.title)
                .bind("Imported from a legacy Doudou backup")
                .execute(&mut *tx)
                .await?;

            let rows: Vec<(Uuid, i32)> = playlist
                .items
                .iter()
                .enumerate()
                .filter_map(|(position, item)| resolve(item).map(|id| (id, position as i32)))
                .collect();
            failed += playlist.items.len() - rows.len();
            imported += rows.len();
            for chunk in rows.chunks(100) {
                let raw = format!(
                    "insert into playlist_items (playlist_id, media_id, position, added_by) values {} on conflict do nothing",
                    values_placeholders(chunk.len(), 4)
                );
                let text = tr(&raw).into_owned();
                let mut query = sqlx::query(&text);
                for (media_id, position) in chunk {
                    query = query
                        .bind(playlist_id)
                        .bind(media_id)
                        .bind(position)
                        .bind(target_user);
                }
                query.execute(&mut *tx).await?;
            }
        }

        tx.commit().await?;
        Ok::<_, ApiError>(WriteOutcome { imported, failed })
    })
}
