use axum::{
    Json, Router,
    extract::{Path, State},
    http::{HeaderMap, Method, StatusCode, header},
    response::IntoResponse,
    routing::get,
};
use serde::Deserialize;
use serde_json::{Value, json};
use uuid::Uuid;

use super::{CatalogueError, catalogue_rpc};
use crate::Supabase;

pub(super) fn routes() -> Router<Supabase> {
    Router::new()
        .route(
            "/api/v1/workspaces/{workspace}/paye",
            get(list).post(create),
        )
        .route(
            "/api/v1/workspaces/{workspace}/paye/{period}",
            get(read).post(change),
        )
}

async fn list(
    State(supabase): State<Supabase>,
    Path(workspace): Path<Uuid>,
    headers: HeaderMap,
) -> Result<impl IntoResponse, CatalogueError> {
    let periods = catalogue_rpc(
        &supabase,
        &headers,
        Method::POST,
        "list_paye_periods",
        Some(json!({ "workspace_id": workspace })),
    )
    .await?;
    Ok(([(header::CACHE_CONTROL, "no-store")], Json(periods)))
}

#[derive(Deserialize)]
struct CreatePeriod {
    entity_id: Uuid,
    reporting_month: String,
    applicability_confirmed: bool,
}

async fn create(
    State(supabase): State<Supabase>,
    Path(workspace): Path<Uuid>,
    headers: HeaderMap,
    Json(period): Json<CreatePeriod>,
) -> Result<impl IntoResponse, CatalogueError> {
    let id = catalogue_rpc(
        &supabase, &headers, Method::POST, "create_paye_period",
        Some(json!({
            "workspace_id": workspace, "entity_id": period.entity_id,
            "reporting_month": period.reporting_month, "applicability_confirmed": period.applicability_confirmed,
        })),
    ).await?;
    Ok((
        StatusCode::CREATED,
        [(header::CACHE_CONTROL, "no-store")],
        Json(id),
    ))
}

async fn read(
    State(supabase): State<Supabase>,
    Path((workspace, period)): Path<(Uuid, Uuid)>,
    headers: HeaderMap,
) -> Result<impl IntoResponse, CatalogueError> {
    let item = catalogue_rpc(
        &supabase,
        &headers,
        Method::POST,
        "read_paye_period",
        Some(json!({ "workspace_id": workspace, "instance_id": period })),
    )
    .await?;
    Ok(([(header::CACHE_CONTROL, "no-store")], Json(item)))
}

#[derive(Deserialize)]
struct ChangePeriod {
    operation: String,
    input: Value,
}

async fn change(
    State(supabase): State<Supabase>,
    Path((workspace, period)): Path<(Uuid, Uuid)>,
    headers: HeaderMap,
    Json(change): Json<ChangePeriod>,
) -> Result<impl IntoResponse, CatalogueError> {
    catalogue_rpc(
        &supabase,
        &headers,
        Method::POST,
        "change_paye_period",
        Some(json!({
            "workspace_id": workspace, "instance_id": period,
            "operation": change.operation, "input": change.input,
        })),
    )
    .await?;
    Ok((
        StatusCode::NO_CONTENT,
        [(header::CACHE_CONTROL, "no-store")],
    ))
}
