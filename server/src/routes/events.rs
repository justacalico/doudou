use std::convert::Infallible;
use std::time::Duration;

use axum::extract::{Query, State};
use axum::response::sse::{Event, KeepAlive, Sse};
use futures_util::StreamExt;
use serde::Deserialize;
use sqlx::Row;

use crate::auth::AuthUser;
use crate::error::{ApiError, ApiResult};
use crate::events::EventMessage;
use crate::state::AppState;

#[derive(Debug, Deserialize)]
pub struct EventsQuery {
    since: Option<i64>,
}

pub async fn events(
    State(state): State<AppState>,
    auth: AuthUser,
    Query(query): Query<EventsQuery>,
) -> ApiResult<Sse<impl futures_util::Stream<Item = Result<Event, Infallible>>>> {
    let receiver = state.events.subscribe();
    let since = query.since.unwrap_or(0).max(0);
    let user_id = auth.user.id;
    let (backlog, latest) = crate::dbx!(&state.pool, "select id, user_id, aggregate, aggregate_id, payload, created_at from events where id > $1 and (user_id is null or user_id = $2) order by id asc", (sql, db) => async move {
        let rows = sqlx::query(sql)
            .bind(since)
            .bind(user_id)
            .fetch_all(db)
            .await?;
        let latest_row = sqlx::query("select coalesce(max(id), 0) as id from events")
            .fetch_one(db)
            .await?;
        let latest: i64 = latest_row.get("id");
        let mut backlog = Vec::new();
        for row in rows {
            backlog.push(EventMessage {
                revision: row.get("id"),
                user_id: row.get("user_id"),
                aggregate: row.get("aggregate"),
                aggregate_id: row.get("aggregate_id"),
                payload: row.get("payload"),
                created_at: row.get("created_at"),
            });
        }
        Ok::<_, ApiError>((backlog, latest))
    })?;

    fn sse_event(message: EventMessage) -> Result<Event, Infallible> {
        let data = serde_json::to_string(&message).unwrap_or_else(|_| "{}".into());
        Ok(Event::default()
            .event(message.aggregate)
            .id(message.revision.to_string())
            .data(data))
    }

    let stream = futures_util::stream::once(async move {
        Ok(Event::default()
            .event("ready")
            .data(serde_json::json!({"revision": latest}).to_string()))
    })
    .chain(futures_util::stream::iter(
        backlog.into_iter().map(sse_event),
    ))
    .chain(futures_util::stream::unfold(
        (receiver, auth.user.id),
        |(mut receiver, user_id)| async move {
            loop {
                match receiver.recv().await {
                    Ok(message) => {
                        if message.user_id.is_none_or(|owner| owner == user_id) {
                            return Some((sse_event(message), (receiver, user_id)));
                        }
                    }
                    Err(tokio::sync::broadcast::error::RecvError::Lagged(_)) => {
                        return Some((
                            Ok(Event::default().event("resync").data("{}")),
                            (receiver, user_id),
                        ));
                    }
                    Err(tokio::sync::broadcast::error::RecvError::Closed) => return None,
                }
            }
        },
    ));
    Ok(Sse::new(stream).keep_alive(
        KeepAlive::new()
            .interval(Duration::from_secs(20))
            .text("ping"),
    ))
}
