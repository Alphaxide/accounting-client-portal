use axum::{
    Json, Router,
    extract::{Path, State},
    http::{HeaderMap, StatusCode, header},
    response::IntoResponse,
    routing::{get, post},
};
use serde::Deserialize;
use serde_json::{Value, json};
use uuid::Uuid;

use crate::{Supabase, WorkspaceProvider, bearer};

use super::{UploadError, service_rpc};

#[derive(Deserialize)]
struct Target {
    workspace_id: Uuid,
    engagement_id: Option<Uuid>,
    document_id: Uuid,
}

impl Target {
    async fn scope(&self, supabase: &Supabase, headers: &HeaderMap) -> Result<Value, UploadError> {
        let actor = supabase.verify_user(bearer(headers)?).await?;
        Ok(json!({
            "actor_id": actor.id,
            "workspace_id": self.workspace_id,
            "engagement_id": self.engagement_id,
            "target_document": self.document_id,
        }))
    }
}

#[derive(Deserialize)]
struct Metadata {
    category: Option<String>,
    description: Option<String>,
    reporting_start: String,
    reporting_end: String,
    selected_type: Option<Uuid>,
    expiry: Option<String>,
    #[serde(default)]
    change_type: bool,
}

#[derive(Deserialize)]
struct Comment {
    comment_id: Uuid,
    message: String,
}

pub(super) fn routes() -> Router<Supabase> {
    Router::new()
        .route("/api/v1/workspaces/{workspace_id}/documents/types", get(document_types))
        .route("/api/v1/workspaces/{workspace_id}/documents/{document_id}/timeline", get(timeline))
        .route("/api/v1/workspaces/{workspace_id}/documents/{document_id}/comments", post(comment))
        .route("/api/v1/workspaces/{workspace_id}/documents/{document_id}/metadata", post(edit))
        .route("/api/v1/workspaces/{workspace_id}/engagements/{engagement_id}/documents/{document_id}/timeline", get(timeline))
        .route("/api/v1/workspaces/{workspace_id}/engagements/{engagement_id}/documents/{document_id}/comments", post(comment))
}

async fn document_types(
    State(supabase): State<Supabase>,
    Path(workspace_id): Path<Uuid>,
    headers: HeaderMap,
) -> Result<impl IntoResponse, UploadError> {
    let token = bearer(&headers)?;
    supabase.verify_user(token).await?;
    let response = supabase
        .get("/rest/v1/rpc/list_portal_document_types", token)?
        .query(&[("workspace_id", workspace_id)])
        .send()
        .await
        .map_err(|_| UploadError::unavailable())?;
    let data: Value = super::rpc_response(response).await?;
    Ok(([(header::CACHE_CONTROL, "no-store")], Json(data)))
}

async fn timeline(
    State(supabase): State<Supabase>,
    Path(target): Path<Target>,
    headers: HeaderMap,
) -> Result<impl IntoResponse, UploadError> {
    let scope = target.scope(&supabase, &headers).await?;
    let data: Value = service_rpc(&supabase, "read_portal_document_timeline", &scope).await?;
    Ok(([(header::CACHE_CONTROL, "no-store")], Json(data)))
}

async fn comment(
    State(supabase): State<Supabase>,
    Path(target): Path<Target>,
    headers: HeaderMap,
    Json(comment): Json<Comment>,
) -> Result<impl IntoResponse, UploadError> {
    let mut request = target.scope(&supabase, &headers).await?;
    request["comment_id"] = json!(comment.comment_id);
    request["message"] = json!(comment.message);
    let _: bool = service_rpc(&supabase, "add_portal_document_comment", &request).await?;
    Ok((StatusCode::CREATED, [(header::CACHE_CONTROL, "no-store")]))
}

async fn edit(
    State(supabase): State<Supabase>,
    Path(target): Path<Target>,
    headers: HeaderMap,
    Json(metadata): Json<Metadata>,
) -> Result<impl IntoResponse, UploadError> {
    let actor = supabase.verify_user(bearer(&headers)?).await?;
    let request = json!({
        "actor_id": actor.id,
        "workspace_id": target.workspace_id,
        "target_document": target.document_id,
        "category": metadata.category,
        "description": metadata.description,
        "reporting_start": metadata.reporting_start,
        "reporting_end": metadata.reporting_end,
        "selected_type": metadata.selected_type,
        "expiry": metadata.expiry,
        "change_type": metadata.change_type,
    });
    let _: bool = service_rpc(&supabase, "edit_typed_document", &request).await?;
    Ok((
        StatusCode::NO_CONTENT,
        [(header::CACHE_CONTROL, "no-store")],
    ))
}
