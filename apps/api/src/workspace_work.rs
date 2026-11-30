use axum::{
    Json, Router,
    extract::{Path, Query, State},
    http::{HeaderMap, StatusCode, header},
    response::IntoResponse,
    routing::get,
};
use serde::{Deserialize, Serialize};
use serde_json::Value;
use uuid::Uuid;

use crate::{ApiError, Supabase, WorkspaceProvider, bearer};

#[derive(Deserialize, Serialize)]
struct WorkFilters {
    #[serde(skip_serializing_if = "Option::is_none")]
    engagement_id: Option<Uuid>,
    view_name: Option<String>,
    task_state: Option<String>,
    task_kind: Option<String>,
    month_start: Option<String>,
    selected_day: Option<String>,
    page_offset: Option<u32>,
}

pub(crate) fn router(supabase: Supabase) -> Router {
    Router::new()
        .route("/api/v1/workspaces/{id}/work", get(read))
        .with_state(supabase)
}

async fn read(
    State(supabase): State<Supabase>,
    Path(workspace_id): Path<Uuid>,
    Query(filters): Query<WorkFilters>,
    headers: HeaderMap,
) -> Result<impl IntoResponse, ApiError> {
    let token = bearer(&headers)?;
    supabase.verify_user(token).await?;
    let rpc = if filters.engagement_id.is_some() {
        "/rest/v1/rpc/read_engagement_work"
    } else {
        "/rest/v1/rpc/read_workspace_work"
    };
    let response = supabase
        .get(rpc, token)?
        .query(&[("workspace_id", workspace_id)])
        .query(&filters)
        .send()
        .await
        .map_err(|_| ApiError::Unavailable)?;

    let data: Value = match response.status() {
        StatusCode::OK => response.json().await.map_err(|_| ApiError::Unavailable)?,
        StatusCode::UNAUTHORIZED => return Err(ApiError::Unauthenticated),
        StatusCode::FORBIDDEN | StatusCode::NOT_FOUND => return Err(ApiError::WorkspaceNotFound),
        StatusCode::BAD_REQUEST => return Err(ApiError::InvalidWorkspaceFilters),
        _ => return Err(ApiError::Unavailable),
    };
    Ok(([(header::CACHE_CONTROL, "no-store")], Json(data)))
}
