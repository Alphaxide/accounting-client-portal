use axum::{
    Json, Router,
    extract::{Path, Query, State},
    http::{HeaderMap, header},
    response::IntoResponse,
    routing::get,
};
use serde::Deserialize;
use serde_json::{Value, json};
use uuid::Uuid;

use crate::{
    Supabase, WorkspaceProvider, bearer,
    documents::{UploadError, rpc_response},
};

#[derive(Deserialize)]
struct Scope {
    workspace_id: Uuid,
    engagement_id: Option<Uuid>,
    conversation_id: Option<Uuid>,
}

#[derive(Deserialize)]
struct Page {
    #[serde(default)]
    page_offset: u32,
}

#[derive(Deserialize)]
struct Message {
    message_id: Uuid,
    message: String,
    attached_document: Option<Uuid>,
    attached_version: Option<Uuid>,
}

#[derive(Deserialize)]
struct Marker {
    last_message: Uuid,
}

pub(crate) fn router(supabase: Supabase) -> Router {
    Router::new()
        .route("/api/v1/workspaces/{workspace_id}/company-profile", get(read_profile).post(save_profile))
        .route("/api/v1/workspaces/{workspace_id}/engagements/{engagement_id}/company-profile", get(read_profile))
        .route("/api/v1/workspaces/{workspace_id}/conversations", get(list))
        .route("/api/v1/workspaces/{workspace_id}/conversations/{conversation_id}", get(read).post(send))
        .route("/api/v1/workspaces/{workspace_id}/engagements/{engagement_id}/conversations", get(list))
        .route("/api/v1/workspaces/{workspace_id}/engagements/{engagement_id}/conversations/{conversation_id}", get(read).post(send))
        .route("/api/v1/workspaces/{workspace_id}/conversations/{conversation_id}/read", axum::routing::post(mark_read))
        .route("/api/v1/workspaces/{workspace_id}/engagements/{engagement_id}/conversations/{conversation_id}/read", axum::routing::post(mark_read))
        .with_state(supabase)
}

async fn rpc(
    supabase: &Supabase,
    headers: &HeaderMap,
    name: &str,
    payload: Value,
) -> Result<impl IntoResponse + use<>, UploadError> {
    let token = bearer(headers)?;
    supabase.verify_user(token).await?;
    let url = supabase
        .base_url
        .join(&format!("/rest/v1/rpc/{name}"))
        .map_err(|_| UploadError::unavailable())?;
    let response = supabase
        .client
        .post(url)
        .header("apikey", &supabase.publishable_key)
        .bearer_auth(token)
        .json(&payload)
        .send()
        .await
        .map_err(|_| UploadError::unavailable())?;
    let data: Value = rpc_response(response).await?;
    Ok(([(header::CACHE_CONTROL, "no-store")], Json(data)))
}

async fn list(
    State(supabase): State<Supabase>,
    Path(scope): Path<Scope>,
    headers: HeaderMap,
) -> Result<impl IntoResponse, UploadError> {
    rpc(
        &supabase,
        &headers,
        "read_workspace_conversations",
        json!({
            "workspace_id": scope.workspace_id, "engagement_id": scope.engagement_id,
        }),
    )
    .await
}

async fn read(
    State(supabase): State<Supabase>,
    Path(scope): Path<Scope>,
    Query(page): Query<Page>,
    headers: HeaderMap,
) -> Result<impl IntoResponse, UploadError> {
    rpc(
        &supabase,
        &headers,
        "read_workspace_conversation_messages",
        json!({
            "workspace_id": scope.workspace_id, "engagement_id": scope.engagement_id,
            "conversation_id": scope.conversation_id, "page_offset": page.page_offset,
        }),
    )
    .await
}

async fn send(
    State(supabase): State<Supabase>,
    Path(scope): Path<Scope>,
    headers: HeaderMap,
    Json(message): Json<Message>,
) -> Result<impl IntoResponse, UploadError> {
    let mut payload = json!({
        "workspace_id": scope.workspace_id, "engagement_id": scope.engagement_id,
        "conversation_id": scope.conversation_id, "message_id": message.message_id,
        "message": message.message, "attached_document": message.attached_document,
    });
    let function = if let Some(version) = message.attached_version {
        payload["sent_version"] = json!(version);
        "send_workspace_message_version"
    } else {
        "send_workspace_message_with_attachment"
    };
    rpc(&supabase, &headers, function, payload).await
}

async fn mark_read(
    State(supabase): State<Supabase>,
    Path(scope): Path<Scope>,
    headers: HeaderMap,
    Json(marker): Json<Marker>,
) -> Result<impl IntoResponse, UploadError> {
    rpc(
        &supabase,
        &headers,
        "mark_workspace_conversation_read",
        json!({
            "workspace_id": scope.workspace_id, "engagement_id": scope.engagement_id,
            "conversation_id": scope.conversation_id, "last_message": marker.last_message,
        }),
    )
    .await
}

async fn read_profile(
    State(supabase): State<Supabase>,
    Path(scope): Path<Scope>,
    headers: HeaderMap,
) -> Result<impl IntoResponse, UploadError> {
    rpc(
        &supabase,
        &headers,
        "read_client_profile",
        json!({
            "workspace_id": scope.workspace_id, "engagement_id": scope.engagement_id,
        }),
    )
    .await
}

async fn save_profile(
    State(supabase): State<Supabase>,
    Path(scope): Path<Scope>,
    headers: HeaderMap,
    Json(profile): Json<Value>,
) -> Result<impl IntoResponse, UploadError> {
    rpc(
        &supabase,
        &headers,
        "save_client_profile",
        json!({
            "workspace_id": scope.workspace_id, "profile": profile,
        }),
    )
    .await
}
