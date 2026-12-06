use axum::{
    Json, Router,
    extract::{Path, State},
    http::{HeaderMap, StatusCode, header},
    response::IntoResponse,
    routing::{get, put},
};
use serde::{Deserialize, Serialize};
use uuid::Uuid;

use super::{UploadError, service_rpc};
use crate::{Supabase, WorkspaceProvider, bearer};

#[derive(Deserialize)]
struct RequestPath {
    workspace_id: Uuid,
    engagement_id: Option<Uuid>,
    request_id: Option<Uuid>,
}

#[derive(Serialize)]
struct Scope {
    actor_id: Uuid,
    workspace_id: Uuid,
    engagement_id: Option<Uuid>,
}

impl RequestPath {
    async fn scope(&self, supabase: &Supabase, headers: &HeaderMap) -> Result<Scope, UploadError> {
        let actor_id = supabase.verify_user(bearer(headers)?).await?.id;
        Ok(Scope {
            actor_id,
            workspace_id: self.workspace_id,
            engagement_id: self.engagement_id,
        })
    }
}

#[derive(Deserialize, Serialize)]
struct NewRequest {
    entity_id: Uuid,
    request_id: Uuid,
    instructions: String,
    deadline: Option<String>,
    title: Option<String>,
    category: Option<String>,
    priority: Option<Priority>,
    repeat_monthly: Option<bool>,
    selected_type: Option<Uuid>,
    #[serde(skip_serializing_if = "Option::is_none")]
    file_format: Option<String>,
}

#[derive(Deserialize, Serialize)]
#[serde(rename_all = "snake_case")]
enum Priority {
    Low,
    Medium,
    High,
}

#[derive(Deserialize, Serialize)]
struct EditRequest {
    title: String,
    instructions: String,
    deadline: Option<String>,
    priority: Priority,
    expected_version: u32,
}

#[derive(Serialize)]
struct RequestEdit {
    request_id: Uuid,
    #[serde(flatten)]
    edit: EditRequest,
}

#[derive(Deserialize, Serialize)]
struct Comment {
    comment_id: Uuid,
    message: String,
}

#[derive(Serialize)]
struct WithScope<T> {
    #[serde(flatten)]
    scope: Scope,
    #[serde(flatten)]
    body: T,
}

#[derive(Serialize)]
struct RequestTarget {
    request_id: Uuid,
}

#[derive(Serialize)]
struct RequestRepeat {
    request_id: Uuid,
    enabled: bool,
}

#[derive(Serialize)]
struct RequestComment {
    request_id: Uuid,
    #[serde(flatten)]
    comment: Comment,
}

pub(super) fn routes() -> Router<Supabase> {
    Router::new()
        .route(
            "/api/v1/workspaces/{workspace_id}/documents/requests",
            get(list),
        )
        .route(
            "/api/v1/workspaces/{workspace_id}/documents/requests/{request_id}/comments",
            axum::routing::post(comment),
        )
        .route(
            "/api/v1/workspaces/{workspace_id}/engagements/{engagement_id}/documents/requests",
            get(list).post(create),
        )
        .route(
            "/api/v1/workspaces/{workspace_id}/engagements/{engagement_id}/documents/requests/{request_id}",
            put(edit),
        )
        .route(
            "/api/v1/workspaces/{workspace_id}/engagements/{engagement_id}/documents/requests/{request_id}/comments",
            axum::routing::post(comment),
        )
        .route(
            "/api/v1/workspaces/{workspace_id}/engagements/{engagement_id}/documents/requests/{request_id}/repeat",
            axum::routing::post(repeat),
        )
        .route(
            "/api/v1/workspaces/{workspace_id}/engagements/{engagement_id}/documents/requests/{request_id}/complete",
            axum::routing::post(complete),
        )
}

async fn list(
    State(supabase): State<Supabase>,
    Path(path): Path<RequestPath>,
    headers: HeaderMap,
) -> Result<impl IntoResponse, UploadError> {
    let scope = path.scope(&supabase, &headers).await?;
    let requests: serde_json::Value =
        service_rpc(&supabase, "list_document_requests", &scope).await?;
    Ok(([(header::CACHE_CONTROL, "no-store")], Json(requests)))
}

async fn create(
    State(supabase): State<Supabase>,
    Path(path): Path<RequestPath>,
    headers: HeaderMap,
    Json(body): Json<NewRequest>,
) -> Result<impl IntoResponse, UploadError> {
    let scope = path.scope(&supabase, &headers).await?;
    let _: bool = service_rpc(
        &supabase,
        "create_typed_document_request",
        &WithScope { scope, body },
    )
    .await?;
    Ok((StatusCode::CREATED, [(header::CACHE_CONTROL, "no-store")]))
}

async fn comment(
    State(supabase): State<Supabase>,
    Path(path): Path<RequestPath>,
    headers: HeaderMap,
    Json(comment): Json<Comment>,
) -> Result<impl IntoResponse, UploadError> {
    let scope = path.scope(&supabase, &headers).await?;
    let request_id = path
        .request_id
        .ok_or(UploadError::from_status(StatusCode::NOT_FOUND))?;
    let body = RequestComment {
        request_id,
        comment,
    };
    let _: bool = service_rpc(
        &supabase,
        "comment_on_document_request",
        &WithScope { scope, body },
    )
    .await?;
    Ok((StatusCode::CREATED, [(header::CACHE_CONTROL, "no-store")]))
}

async fn edit(
    State(supabase): State<Supabase>,
    Path(path): Path<RequestPath>,
    headers: HeaderMap,
    Json(edit): Json<EditRequest>,
) -> Result<impl IntoResponse, UploadError> {
    let scope = path.scope(&supabase, &headers).await?;
    let request_id = path
        .request_id
        .ok_or(UploadError::from_status(StatusCode::NOT_FOUND))?;
    let updated: serde_json::Value = service_rpc(
        &supabase,
        "edit_document_request",
        &WithScope {
            scope,
            body: RequestEdit { request_id, edit },
        },
    )
    .await?;
    Ok(([(header::CACHE_CONTROL, "no-store")], Json(updated)))
}

async fn complete(
    State(supabase): State<Supabase>,
    Path(path): Path<RequestPath>,
    headers: HeaderMap,
) -> Result<impl IntoResponse, UploadError> {
    let scope = path.scope(&supabase, &headers).await?;
    let request_id = path
        .request_id
        .ok_or(UploadError::from_status(StatusCode::NOT_FOUND))?;
    let body = RequestTarget { request_id };
    let _: bool = service_rpc(
        &supabase,
        "complete_document_request",
        &WithScope { scope, body },
    )
    .await?;
    Ok((
        StatusCode::NO_CONTENT,
        [(header::CACHE_CONTROL, "no-store")],
    ))
}

#[derive(Deserialize)]
struct RepeatForm {
    enabled: bool,
}

async fn repeat(
    State(supabase): State<Supabase>,
    Path(path): Path<RequestPath>,
    headers: HeaderMap,
    Json(form): Json<RepeatForm>,
) -> Result<impl IntoResponse, UploadError> {
    let scope = path.scope(&supabase, &headers).await?;
    let request_id = path
        .request_id
        .ok_or(UploadError::from_status(StatusCode::NOT_FOUND))?;
    let body = RequestRepeat {
        request_id,
        enabled: form.enabled,
    };
    let _: bool = service_rpc(
        &supabase,
        "change_document_request_repeat",
        &WithScope { scope, body },
    )
    .await?;
    Ok((
        StatusCode::NO_CONTENT,
        [(header::CACHE_CONTROL, "no-store")],
    ))
}
