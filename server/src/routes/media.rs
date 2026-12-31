use axum::body::Body;
use axum::extract::{Path, State};
use axum::http::{header, HeaderMap, HeaderValue, StatusCode};
use axum::response::Response;
use uuid::Uuid;

use crate::adapters::adapter_for;
use crate::auth::AuthUser;
use crate::backend_store::get_backend_record;
use crate::error::{ApiError, ApiResult};
use crate::library_store::get_media;
use crate::state::AppState;

fn copy_upstream_headers(upstream: &HeaderMap, response_headers: &mut HeaderMap) {
    for name in [
        header::CONTENT_TYPE,
        header::CONTENT_LENGTH,
        header::ACCEPT_RANGES,
        header::CONTENT_RANGE,
        header::CACHE_CONTROL,
        header::ETAG,
        header::LAST_MODIFIED,
    ] {
        if let Some(value) = upstream.get(&name) {
            response_headers.insert(&name, value.clone());
        }
    }
}

async fn proxy(
    state: &AppState,
    target: crate::adapters::StreamTarget,
    request_headers: HeaderMap,
) -> ApiResult<Response> {
    let mut request = state.http.get(&target.url);
    for (name, value) in target.headers {
        if let Ok(value) = HeaderValue::from_str(&value) {
            if let Ok(name) = name.parse::<header::HeaderName>() {
                request = request.header(name, value);
            }
        }
    }
    if let Some(range) = request_headers.get(header::RANGE) {
        request = request.header(header::RANGE, range.clone());
    }
    let upstream = request.send().await.map_err(|_| {
        ApiError::new(
            StatusCode::BAD_GATEWAY,
            "backend_unavailable",
            "Backend media request failed",
        )
    })?;
    if upstream.status().is_client_error() || upstream.status().is_server_error() {
        return Err(ApiError::new(
            StatusCode::BAD_GATEWAY,
            "backend_media_error",
            format!("Backend media request returned {}", upstream.status()),
        ));
    }
    let mut response = Response::builder().status(upstream.status());
    if let Some(headers) = response.headers_mut() {
        copy_upstream_headers(upstream.headers(), headers);
    }
    response
        .body(Body::from_stream(upstream.bytes_stream()))
        .map_err(|err| ApiError::internal(err.to_string()))
}

pub async fn stream(
    State(state): State<AppState>,
    _auth: AuthUser,
    Path(id): Path<Uuid>,
    headers: HeaderMap,
) -> ApiResult<Response> {
    let media = get_media(&state, id).await?;
    let backend = get_backend_record(&state, media.backend_id).await?;
    let adapter = adapter_for(backend.backend.kind);
    let target = adapter
        .stream_target(
            &state.http,
            &backend,
            &media.backend_item_id,
            &media.metadata,
        )
        .await
        .map_err(|_| {
            ApiError::new(
                StatusCode::BAD_GATEWAY,
                "backend_stream_unavailable",
                "Backend media request failed",
            )
        })?;
    proxy(&state, target, headers).await
}

pub async fn artwork(
    State(state): State<AppState>,
    _auth: AuthUser,
    Path(id): Path<Uuid>,
    headers: HeaderMap,
) -> ApiResult<Response> {
    let media = get_media(&state, id).await?;
    let artwork_url = media
        .source_artwork_url
        .clone()
        .ok_or_else(|| ApiError::not_found("Artwork"))?;
    let backend = get_backend_record(&state, media.backend_id).await?;
    let adapter = adapter_for(backend.backend.kind);
    let target = adapter
        .artwork_target(&state.http, &backend, &artwork_url)
        .await
        .map_err(|_| {
            ApiError::new(
                StatusCode::BAD_GATEWAY,
                "backend_artwork_unavailable",
                "Backend media request failed",
            )
        })?;
    proxy(&state, target, headers).await
}
