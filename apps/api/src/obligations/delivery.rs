use axum::{
    Json, Router,
    extract::{Path, Query, State},
    http::{HeaderMap, Method, header},
    response::IntoResponse,
    routing::get,
};
use serde::Deserialize;
use serde_json::{Value, json};
use uuid::Uuid;

use super::{CatalogueError, catalogue_rpc};
use crate::Supabase;

#[derive(Deserialize)]
struct Scope {
    engagement_id: Option<Uuid>,
}

#[derive(Deserialize)]
struct Change {
    operation: String,
    input: Value,
}

#[derive(Deserialize)]
struct ArchiveQuery {
    audit_id: Option<Uuid>,
}

pub(super) fn routes() -> Router<Supabase> {
    Router::new()
        .route("/api/v1/workspaces/{workspace}/audit-archive", get(read_archive))
        .route(
            "/api/v1/workspaces/{workspace}/delivery",
            get(read).post(change),
        )
        .route(
            "/api/v1/workspaces/{workspace}/objective-delivery",
            get(read_evidence).post(change_evidence),
        )
}

async fn read_archive(
    State(supabase): State<Supabase>,
    Path(workspace): Path<Uuid>,
    Query(query): Query<ArchiveQuery>,
    headers: HeaderMap,
) -> Result<impl IntoResponse, CatalogueError> {
    let data = catalogue_rpc(&supabase, &headers, Method::POST, "read_delivery_archive",
        Some(json!({"workspace_id": workspace, "audit_id": query.audit_id}))).await?;
    Ok(([(header::CACHE_CONTROL, "no-store")], Json(data)))
}

async fn read(
    State(supabase): State<Supabase>,
    Path(workspace): Path<Uuid>,
    Query(scope): Query<Scope>,
    headers: HeaderMap,
) -> Result<impl IntoResponse, CatalogueError> {
    let data = catalogue_rpc(
        &supabase,
        &headers,
        Method::POST,
        "read_engagement_delivery",
        Some(json!({"workspace_id": workspace, "engagement_id": scope.engagement_id})),
    )
    .await?;
    Ok(([(header::CACHE_CONTROL, "no-store")], Json(data)))
}

async fn change(
    State(supabase): State<Supabase>,
    Path(workspace): Path<Uuid>,
    headers: HeaderMap,
    Json(change): Json<Change>,
) -> Result<impl IntoResponse, CatalogueError> {
    mutate(
        &supabase,
        &headers,
        workspace,
        "change_engagement_delivery",
        change,
    )
    .await
}

async fn read_evidence(
    State(supabase): State<Supabase>,
    Path(workspace): Path<Uuid>,
    headers: HeaderMap,
) -> Result<impl IntoResponse, CatalogueError> {
    let data = catalogue_rpc(
        &supabase,
        &headers,
        Method::POST,
        "read_objective_delivery",
        Some(json!({"workspace_id": workspace})),
    )
    .await?;
    Ok(([(header::CACHE_CONTROL, "no-store")], Json(data)))
}

async fn change_evidence(
    State(supabase): State<Supabase>,
    Path(workspace): Path<Uuid>,
    headers: HeaderMap,
    Json(change): Json<Change>,
) -> Result<impl IntoResponse, CatalogueError> {
    mutate(
        &supabase,
        &headers,
        workspace,
        "change_objective_delivery",
        change,
    )
    .await
}

async fn mutate(
    supabase: &Supabase,
    headers: &HeaderMap,
    workspace: Uuid,
    function: &str,
    change: Change,
) -> Result<impl IntoResponse + use<>, CatalogueError> {
    let data = catalogue_rpc(supabase, headers, Method::POST, function,
        Some(json!({"workspace_id": workspace, "operation": change.operation, "input": change.input}))).await?;
    Ok(([(header::CACHE_CONTROL, "no-store")], Json(data)))
}
