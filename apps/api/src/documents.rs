mod portal;
mod requests;

use axum::{
    Json, Router,
    extract::{Path, Query, State},
    http::{HeaderMap, StatusCode, header},
    response::{IntoResponse, Response},
    routing::{get, post},
};
use serde::{Deserialize, Serialize, de::DeserializeOwned};
use serde_json::json;
use uuid::Uuid;

use crate::{ApiError, ErrorBody, Supabase, WorkspaceProvider, bearer};

pub(crate) const EVIDENCE_BUCKET: &str = "compliance-evidence";
pub(crate) const MAX_FILE_BYTES: u64 = 50 * 1024 * 1024;

#[derive(Debug)]
pub(crate) struct UploadError(StatusCode, &'static str);

impl IntoResponse for UploadError {
    fn into_response(self) -> Response {
        (
            self.0,
            [(header::CACHE_CONTROL, "no-store")],
            Json(ErrorBody { error: self.1 }),
        )
            .into_response()
    }
}

impl From<ApiError> for UploadError {
    fn from(error: ApiError) -> Self {
        match error {
            ApiError::Unauthenticated => Self(StatusCode::UNAUTHORIZED, "unauthenticated"),
            _ => Self::unavailable(),
        }
    }
}

impl UploadError {
    pub(crate) fn unavailable() -> Self {
        Self(StatusCode::BAD_GATEWAY, "document_service_unavailable")
    }

    pub(crate) fn from_status(status: StatusCode) -> Self {
        match status {
            StatusCode::BAD_REQUEST => Self(status, "invalid_upload"),
            StatusCode::FORBIDDEN => Self(status, "scope_denied"),
            StatusCode::NOT_FOUND => Self(status, "upload_not_found"),
            StatusCode::CONFLICT => Self(status, "upload_conflict"),
            StatusCode::UNSUPPORTED_MEDIA_TYPE => Self(status, "request_file_format_mismatch"),
            _ => Self::unavailable(),
        }
    }
}

#[derive(Serialize, Deserialize)]
struct UploadIds {
    document_id: Uuid,
    version_id: Uuid,
}

#[derive(Deserialize)]
struct RegisteredUpload {
    #[serde(flatten)]
    ids: UploadIds,
    object_key: String,
    ready_to_complete: bool,
}

#[derive(Serialize)]
struct UploadGrant {
    #[serde(flatten)]
    ids: UploadIds,
    upload_url: Option<String>,
}

#[derive(Deserialize, Serialize)]
struct UploadFile {
    request_id: Uuid,
    filename: String,
    mime_type: String,
    file_size: u64,
}

#[derive(Deserialize, Serialize)]
struct UploadForm {
    entity_id: Uuid,
    reporting_start: String,
    reporting_end: String,
    category: Option<String>,
    description: Option<String>,
    linked_request_id: Option<Uuid>,
    selected_type: Option<Uuid>,
    expiry: Option<String>,
    #[serde(flatten)]
    file: UploadFile,
}

#[derive(Serialize)]
struct PrepareRequest {
    actor_id: Uuid,
    workspace_id: Uuid,
    #[serde(flatten)]
    upload: UploadForm,
}

#[derive(Serialize)]
struct ReplacementRequest {
    actor_id: Uuid,
    workspace_id: Uuid,
    previous_version_id: Uuid,
    #[serde(flatten)]
    file: UploadFile,
}

#[derive(Serialize)]
struct CompleteRequest {
    actor_id: Uuid,
    workspace_id: Uuid,
    version_id: Uuid,
}

#[derive(Deserialize, Serialize)]
struct UploadEntity {
    id: Uuid,
    name: String,
}

#[derive(Deserialize, Serialize)]
struct DocumentVersion {
    document_id: Uuid,
    version_id: Uuid,
    version_number: u32,
    #[serde(default)]
    is_current: bool,
    entity_name: String,
    entity_id: Option<Uuid>,
    category: Option<String>,
    description: Option<String>,
    size_bytes: Option<u64>,
    period_start: String,
    period_end: String,
    filename: String,
    uploaded_at: String,
    scan_status: String,
    decision: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    firm_accepted: Option<bool>,
    reason: Option<String>,
    reviewed_at: Option<String>,
    can_review: bool,
    can_approve: Option<bool>,
    document_type_id: Option<Uuid>,
    type_metadata: Option<String>,
    expires_on: Option<String>,
    type_locked: Option<bool>,
}

#[derive(Deserialize, Serialize)]
struct DocumentFilters {
    search: Option<String>,
    period_start: Option<String>,
    period_end: Option<String>,
    #[serde(default)]
    page_offset: i32,
}

#[derive(Serialize)]
struct ListRequest {
    actor_id: Uuid,
    workspace_id: Uuid,
    #[serde(flatten)]
    filters: DocumentFilters,
}

#[derive(Serialize)]
struct DocumentPage {
    items: Vec<DocumentVersion>,
    has_more: bool,
}

#[derive(Deserialize, Serialize)]
struct Decision {
    decision: String,
    reason: Option<String>,
}

#[derive(Serialize)]
struct ReviewRequest {
    #[serde(flatten)]
    target: CompleteRequest,
    #[serde(flatten)]
    review: Decision,
}

#[derive(Serialize)]
struct EngagementRequest<T> {
    engagement_id: Uuid,
    #[serde(flatten)]
    request: T,
}

#[derive(Deserialize)]
struct DownloadTarget {
    document_id: Uuid,
    filename: String,
    storage_copy: Option<crate::document_storage::StorageCopy>,
}

#[derive(Deserialize)]
struct FirmDownloadTarget {
    organisation_id: Uuid,
    #[serde(flatten)]
    document: DownloadTarget,
}

#[derive(Serialize)]
struct DownloadGrant {
    url: String,
}

#[derive(Serialize)]
struct DownloadExpiry {
    #[serde(rename = "expiresIn")]
    expires_in: u32,
}

#[derive(Deserialize)]
struct SignedUpload {
    url: String,
}

#[derive(Deserialize)]
struct SignedDownload {
    #[serde(rename = "signedURL")]
    url: String,
}

pub(crate) fn router(supabase: Supabase) -> Router {
    Router::new()
        .route(
            "/api/v1/workspaces/{id}/audit-archive/{audit_id}/{version_id}/download",
            get(download_archive),
        )
        .route("/api/v1/workspaces/{id}/documents", get(list))
        .route(
            "/api/v1/workspaces/{id}/documents/{version_id}/review",
            post(review),
        )
        .route(
            "/api/v1/workspaces/{id}/documents/{version_id}/download",
            get(download),
        )
        .route(
            "/api/v1/workspaces/{id}/documents/upload-entities",
            get(entities),
        )
        .route("/api/v1/workspaces/{id}/documents/uploads", post(prepare))
        .route(
            "/api/v1/workspaces/{id}/documents/{version_id}/replacements",
            post(prepare_replacement),
        )
        .route(
            "/api/v1/workspaces/{id}/documents/uploads/{version_id}/complete",
            post(complete),
        )
        .route(
            "/api/v1/workspaces/{id}/engagements/{engagement_id}/documents",
            get(list_firm),
        )
        .route(
            "/api/v1/workspaces/{id}/engagements/{engagement_id}/documents/{version_id}/review",
            post(review_firm),
        )
        .route(
            "/api/v1/workspaces/{id}/engagements/{engagement_id}/documents/{version_id}/download",
            get(download_firm),
        )
        .merge(requests::routes())
        .merge(portal::routes())
        .with_state(supabase)
}

async fn list(
    State(supabase): State<Supabase>,
    Path(workspace_id): Path<Uuid>,
    Query(filters): Query<DocumentFilters>,
    headers: HeaderMap,
) -> Result<impl IntoResponse, UploadError> {
    let actor_id = supabase.verify_user(bearer(&headers)?).await?.id;
    let request = ListRequest {
        actor_id,
        workspace_id,
        filters,
    };
    let items = service_rpc(&supabase, "list_client_documents", &request).await?;
    Ok(document_page(items))
}

async fn list_firm(
    State(supabase): State<Supabase>,
    Path((workspace_id, engagement_id)): Path<(Uuid, Uuid)>,
    Query(filters): Query<DocumentFilters>,
    headers: HeaderMap,
) -> Result<impl IntoResponse, UploadError> {
    let actor_id = supabase.verify_user(bearer(&headers)?).await?.id;
    let request = EngagementRequest {
        engagement_id,
        request: ListRequest {
            actor_id,
            workspace_id,
            filters,
        },
    };
    let items = service_rpc(&supabase, "list_firm_documents", &request).await?;
    Ok(document_page(items))
}

fn document_page(mut items: Vec<DocumentVersion>) -> impl IntoResponse {
    let has_more = items.len() > 30;
    items.truncate(30);
    (
        [(header::CACHE_CONTROL, "no-store")],
        Json(DocumentPage { items, has_more }),
    )
}

async fn review(
    State(supabase): State<Supabase>,
    Path((workspace_id, version_id)): Path<(Uuid, Uuid)>,
    headers: HeaderMap,
    Json(review): Json<Decision>,
) -> Result<impl IntoResponse, UploadError> {
    let actor_id = supabase.verify_user(bearer(&headers)?).await?.id;
    let request = ReviewRequest {
        target: CompleteRequest {
            actor_id,
            workspace_id,
            version_id,
        },
        review,
    };
    let _: bool = service_rpc(&supabase, "review_client_document", &request).await?;
    Ok((
        StatusCode::NO_CONTENT,
        [(header::CACHE_CONTROL, "no-store")],
    ))
}

async fn review_firm(
    State(supabase): State<Supabase>,
    Path((workspace_id, engagement_id, version_id)): Path<(Uuid, Uuid, Uuid)>,
    headers: HeaderMap,
    Json(review): Json<Decision>,
) -> Result<impl IntoResponse, UploadError> {
    let actor_id = supabase.verify_user(bearer(&headers)?).await?.id;
    let request = EngagementRequest {
        engagement_id,
        request: ReviewRequest {
            target: CompleteRequest {
                actor_id,
                workspace_id,
                version_id,
            },
            review,
        },
    };
    let _: bool = service_rpc(&supabase, "review_firm_document", &request).await?;
    Ok((
        StatusCode::NO_CONTENT,
        [(header::CACHE_CONTROL, "no-store")],
    ))
}

async fn download(
    State(supabase): State<Supabase>,
    Path((workspace_id, version_id)): Path<(Uuid, Uuid)>,
    headers: HeaderMap,
) -> Result<impl IntoResponse, UploadError> {
    let actor_id = supabase.verify_user(bearer(&headers)?).await?.id;
    let request = CompleteRequest {
        actor_id,
        workspace_id,
        version_id,
    };
    let target: DownloadTarget =
        service_rpc(&supabase, "client_document_storage_download", &request).await?;
    download_grant(&supabase, workspace_id, version_id, target).await
}

async fn download_firm(
    State(supabase): State<Supabase>,
    Path((workspace_id, engagement_id, version_id)): Path<(Uuid, Uuid, Uuid)>,
    headers: HeaderMap,
) -> Result<impl IntoResponse, UploadError> {
    let actor_id = supabase.verify_user(bearer(&headers)?).await?.id;
    let request = EngagementRequest {
        engagement_id,
        request: CompleteRequest {
            actor_id,
            workspace_id,
            version_id,
        },
    };
    let target: FirmDownloadTarget =
        service_rpc(&supabase, "firm_document_storage_download", &request).await?;
    download_grant(
        &supabase,
        target.organisation_id,
        version_id,
        target.document,
    )
    .await
}

async fn download_archive(
    State(supabase): State<Supabase>,
    Path((workspace_id, audit_id, version_id)): Path<(Uuid, Uuid, Uuid)>,
    headers: HeaderMap,
) -> Result<impl IntoResponse, UploadError> {
    let actor_id = supabase.verify_user(bearer(&headers)?).await?.id;
    let request = json!({"actor_id": actor_id, "workspace_id": workspace_id,
        "audit_id": audit_id, "version_id": version_id});
    let target: FirmDownloadTarget =
        service_rpc(&supabase, "delivery_archive_download", &request).await?;
    download_grant(&supabase, target.organisation_id, version_id, target.document).await
}

async fn download_grant(
    supabase: &Supabase,
    organisation_id: Uuid,
    version_id: Uuid,
    target: DownloadTarget,
) -> Result<Response, UploadError> {
    if let Some(copy) = target.storage_copy {
        match tokio::time::timeout(
            std::time::Duration::from_secs(55),
            crate::document_storage::download_copy(
                supabase,
                organisation_id,
                copy,
                &target.filename,
            ),
        )
        .await
        {
            Ok(Ok(response)) => return Ok(response),
            _ => eprintln!(
                "Verified external copy unavailable for version {version_id}; using private storage."
            ),
        }
    }
    let relative_path = format!(
        "/object/sign/{EVIDENCE_BUCKET}/{organisation_id}/{}/{version_id}",
        target.document_id
    );
    let url = supabase
        .base_url
        .join(&format!("/storage/v1{relative_path}"))
        .map_err(|_| UploadError::unavailable())?;
    let response = supabase
        .client
        .post(url.clone())
        .header("apikey", upload_secret(supabase)?)
        .json(&DownloadExpiry { expires_in: 60 })
        .send()
        .await
        .map_err(|_| UploadError::unavailable())?
        .error_for_status()
        .map_err(|_| UploadError::unavailable())?;
    let signed: SignedDownload = response
        .json()
        .await
        .map_err(|_| UploadError::unavailable())?;
    let mut url = validated_storage_grant(supabase, url, &relative_path, &signed.url)?;
    url.query_pairs_mut()
        .append_pair("download", &target.filename);
    Ok((
        [(header::CACHE_CONTROL, "no-store")],
        Json(DownloadGrant {
            url: url.to_string(),
        }),
    )
        .into_response())
}

async fn entities(
    State(supabase): State<Supabase>,
    Path(id): Path<Uuid>,
    headers: HeaderMap,
) -> Result<impl IntoResponse, UploadError> {
    let token = bearer(&headers)?;
    supabase.verify_user(token).await?;
    let response = supabase
        .get("/rest/v1/rpc/list_client_document_upload_entities", token)?
        .query(&[("workspace_id", id.to_string())])
        .send()
        .await
        .map_err(|_| UploadError::unavailable())?;
    if response.status() == StatusCode::UNAUTHORIZED {
        return Err(ApiError::Unauthenticated.into());
    }
    let entities: Vec<UploadEntity> = rpc_response(response).await?;
    Ok(([(header::CACHE_CONTROL, "no-store")], Json(entities)))
}

async fn prepare(
    State(supabase): State<Supabase>,
    Path(workspace_id): Path<Uuid>,
    headers: HeaderMap,
    Json(upload): Json<UploadForm>,
) -> Result<impl IntoResponse, UploadError> {
    let actor_id = supabase.verify_user(bearer(&headers)?).await?.id;
    validate_upload_size(&upload.file)?;
    let request = PrepareRequest {
        actor_id,
        workspace_id,
        upload,
    };
    let registered: RegisteredUpload =
        service_rpc(&supabase, "prepare_typed_document_upload", &request).await?;
    upload_grant(&supabase, workspace_id, registered).await
}

async fn prepare_replacement(
    State(supabase): State<Supabase>,
    Path((workspace_id, previous_version_id)): Path<(Uuid, Uuid)>,
    headers: HeaderMap,
    Json(file): Json<UploadFile>,
) -> Result<impl IntoResponse, UploadError> {
    let actor_id = supabase.verify_user(bearer(&headers)?).await?.id;
    validate_upload_size(&file)?;
    let request = ReplacementRequest {
        actor_id,
        workspace_id,
        previous_version_id,
        file,
    };
    let registered: RegisteredUpload =
        service_rpc(&supabase, "prepare_client_document_replacement", &request).await?;
    upload_grant(&supabase, workspace_id, registered).await
}

fn validate_upload_size(file: &UploadFile) -> Result<(), UploadError> {
    if !(1..=MAX_FILE_BYTES).contains(&file.file_size) {
        return Err(UploadError::from_status(StatusCode::BAD_REQUEST));
    }
    Ok(())
}

async fn upload_grant(
    supabase: &Supabase,
    workspace_id: Uuid,
    registered: RegisteredUpload,
) -> Result<impl IntoResponse + use<>, UploadError> {
    let upload_url = if registered.ready_to_complete {
        None
    } else {
        Some(sign_upload(supabase, workspace_id, &registered).await?)
    };
    Ok((
        [(header::CACHE_CONTROL, "no-store")],
        Json(UploadGrant {
            ids: registered.ids,
            upload_url,
        }),
    ))
}

async fn complete(
    State(supabase): State<Supabase>,
    Path((workspace_id, version_id)): Path<(Uuid, Uuid)>,
    headers: HeaderMap,
) -> Result<impl IntoResponse, UploadError> {
    let actor_id = supabase.verify_user(bearer(&headers)?).await?.id;
    let request = CompleteRequest {
        actor_id,
        workspace_id,
        version_id,
    };
    let result: UploadIds =
        service_rpc(&supabase, "complete_client_document_upload", &request).await?;
    Ok(([(header::CACHE_CONTROL, "no-store")], Json(result)))
}

pub(crate) fn upload_secret(supabase: &Supabase) -> Result<&str, UploadError> {
    supabase.upload_secret.as_deref().ok_or(UploadError(
        StatusCode::SERVICE_UNAVAILABLE,
        "document_uploads_unavailable",
    ))
}

pub(crate) async fn service_rpc<T: DeserializeOwned>(
    supabase: &Supabase,
    name: &str,
    body: &impl Serialize,
) -> Result<T, UploadError> {
    let url = supabase
        .base_url
        .join(&format!("/rest/v1/rpc/{name}"))
        .map_err(|_| UploadError::unavailable())?;
    let response = supabase
        .client
        .post(url)
        .header("apikey", upload_secret(supabase)?)
        .json(body)
        .send()
        .await
        .map_err(|_| UploadError::unavailable())?;
    rpc_response(response).await
}

pub(crate) async fn rpc_response<T: DeserializeOwned>(
    response: reqwest::Response,
) -> Result<T, UploadError> {
    if !response.status().is_success() {
        return Err(UploadError::from_status(response.status()));
    }
    response
        .json()
        .await
        .map_err(|_| UploadError::unavailable())
}

async fn sign_upload(
    supabase: &Supabase,
    workspace: Uuid,
    registered: &RegisteredUpload,
) -> Result<String, UploadError> {
    let expected_key = format!(
        "{}/{}/{}",
        workspace, registered.ids.document_id, registered.ids.version_id
    );
    if registered.object_key != expected_key {
        return Err(UploadError::unavailable());
    }
    let relative_path = format!("/object/upload/sign/{EVIDENCE_BUCKET}/{expected_key}");
    let upload_url = supabase
        .base_url
        .join(&format!("/storage/v1{relative_path}"))
        .map_err(|_| UploadError::unavailable())?;

    let response = supabase
        .client
        .post(upload_url.clone())
        .header("apikey", upload_secret(supabase)?)
        .header("x-upsert", "false")
        .header(header::CONTENT_TYPE, "application/json")
        .body("{}")
        .send()
        .await
        .map_err(|_| UploadError::unavailable())?
        .error_for_status()
        .map_err(|_| UploadError::unavailable())?;
    let signed: SignedUpload = response
        .json()
        .await
        .map_err(|_| UploadError::unavailable())?;
    Ok(validated_storage_grant(supabase, upload_url, &relative_path, &signed.url)?.to_string())
}

fn validated_storage_grant(
    supabase: &Supabase,
    mut storage_url: reqwest::Url,
    relative_path: &str,
    signed_url: &str,
) -> Result<reqwest::Url, UploadError> {
    let signed_url = supabase
        .base_url
        .join(signed_url)
        .map_err(|_| UploadError::unavailable())?;
    if signed_url.origin() != storage_url.origin()
        || (signed_url.path() != relative_path && signed_url.path() != storage_url.path())
    {
        return Err(UploadError::unavailable());
    }
    let (_, token) = signed_url
        .query_pairs()
        .find(|(key, value)| key == "token" && !value.is_empty())
        .ok_or_else(UploadError::unavailable)?;
    storage_url
        .query_pairs_mut()
        .append_pair("token", token.as_ref());
    Ok(storage_url)
}
