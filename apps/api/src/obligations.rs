mod delivery;
mod paye;

use axum::{
    Json, Router,
    extract::{Path, State},
    http::{HeaderMap, Method, StatusCode, header},
    response::{IntoResponse, Response},
    routing::{get, post},
};
use serde::Deserialize;
use serde_json::{Value, json};
use uuid::Uuid;

use crate::{ApiError, ErrorBody, Supabase, WorkspaceProvider, bearer};

enum CatalogueError {
    Session(ApiError),
    Denied,
    Conflict,
    Invalid,
    NotFound,
}

impl From<ApiError> for CatalogueError {
    fn from(error: ApiError) -> Self {
        Self::Session(error)
    }
}

impl IntoResponse for CatalogueError {
    fn into_response(self) -> Response {
        let (status, error) = match self {
            Self::Session(ApiError::Unauthenticated) => {
                (StatusCode::UNAUTHORIZED, "unauthenticated")
            }
            Self::Session(_) => (StatusCode::BAD_GATEWAY, "catalogue_unavailable"),
            Self::Denied => (StatusCode::FORBIDDEN, "catalogue_access_denied"),
            Self::Conflict => (StatusCode::CONFLICT, "catalogue_conflict"),
            Self::Invalid => (StatusCode::BAD_REQUEST, "invalid_catalogue_change"),
            Self::NotFound => (StatusCode::NOT_FOUND, "rule_not_found"),
        };
        (
            status,
            [(header::CACHE_CONTROL, "no-store")],
            Json(ErrorBody { error }),
        )
            .into_response()
    }
}

pub(crate) fn router(supabase: Supabase) -> Router {
    Router::new()
        .route("/api/v1/obligations", get(list))
        .route("/api/v1/obligations/paye-pilot/import", post(import_pilot))
        .route(
            "/api/v1/obligations/versions/{id}/change",
            post(change_rule),
        )
        .merge(paye::routes())
        .merge(delivery::routes())
        .with_state(supabase)
}

async fn list(
    State(supabase): State<Supabase>,
    headers: HeaderMap,
) -> Result<impl IntoResponse, CatalogueError> {
    let rules = catalogue_rpc(
        &supabase,
        &headers,
        Method::GET,
        "list_obligation_catalogue",
        None,
    )
    .await?;
    Ok(([(header::CACHE_CONTROL, "no-store")], Json(rules)))
}

async fn import_pilot(
    State(supabase): State<Supabase>,
    headers: HeaderMap,
) -> Result<impl IntoResponse, CatalogueError> {
    let draft = catalogue_rpc(
        &supabase,
        &headers,
        Method::POST,
        "import_paye_pilot_draft",
        Some(json!({})),
    )
    .await?;
    let version_id: Uuid = serde_json::from_value(draft).map_err(|_| ApiError::Unavailable)?;
    Ok((
        [(header::CACHE_CONTROL, "no-store")],
        Json(json!({ "version_id": version_id })),
    ))
}

#[derive(Deserialize)]
struct RuleChange {
    expected_updated_at: String,
    operation: String,
    configuration: Option<Value>,
    review_note: Option<String>,
}

async fn change_rule(
    State(supabase): State<Supabase>,
    Path(id): Path<Uuid>,
    headers: HeaderMap,
    Json(change): Json<RuleChange>,
) -> Result<impl IntoResponse, CatalogueError> {
    let request = json!({
        "version_id": id,
        "expected_updated_at": change.expected_updated_at,
        "operation": change.operation,
        "configuration": change.configuration,
        "review_note": change.review_note,
    });
    catalogue_rpc(
        &supabase,
        &headers,
        Method::POST,
        "change_obligation_rule",
        Some(request),
    )
    .await?;
    Ok((
        StatusCode::NO_CONTENT,
        [(header::CACHE_CONTROL, "no-store")],
    ))
}

async fn catalogue_rpc(
    supabase: &Supabase,
    headers: &HeaderMap,
    method: Method,
    function: &str,
    body: Option<Value>,
) -> Result<Value, CatalogueError> {
    let token = bearer(headers)?;
    supabase.verify_user(token).await?;
    let url = supabase
        .base_url
        .join(&format!("/rest/v1/rpc/{function}"))
        .map_err(|_| ApiError::Unavailable)?;
    let mut request = supabase
        .client
        .request(method, url)
        .header("apikey", &supabase.publishable_key)
        .bearer_auth(token);
    if let Some(body) = body {
        request = request.json(&body);
    }

    let response = request.send().await.map_err(|_| ApiError::Unavailable)?;
    match response.status() {
        StatusCode::OK => response
            .json()
            .await
            .map_err(|_| ApiError::Unavailable.into()),
        StatusCode::UNAUTHORIZED => Err(ApiError::Unauthenticated.into()),
        StatusCode::FORBIDDEN => Err(CatalogueError::Denied),
        StatusCode::CONFLICT => Err(CatalogueError::Conflict),
        StatusCode::BAD_REQUEST => Err(CatalogueError::Invalid),
        StatusCode::NOT_FOUND => Err(CatalogueError::NotFound),
        _ => Err(ApiError::Unavailable.into()),
    }
}
