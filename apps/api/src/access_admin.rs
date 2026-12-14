use axum::{
    Json, Router,
    extract::{Path, Query, State},
    http::{HeaderMap, StatusCode, header},
    response::{IntoResponse, Response},
    routing::get,
};
use serde::Deserialize;
use serde_json::{Value, json};
use uuid::Uuid;

use crate::{ApiError, ErrorBody, Supabase, WorkspaceProvider, bearer};

struct AdminError(StatusCode, &'static str);

impl IntoResponse for AdminError {
    fn into_response(self) -> Response {
        (
            self.0,
            [(header::CACHE_CONTROL, "no-store")],
            Json(ErrorBody { error: self.1 }),
        )
            .into_response()
    }
}

impl From<ApiError> for AdminError {
    fn from(value: ApiError) -> Self {
        match value {
            ApiError::Unauthenticated => Self(StatusCode::UNAUTHORIZED, "unauthenticated"),
            _ => Self::unavailable(),
        }
    }
}

impl AdminError {
    fn unavailable() -> Self {
        Self(StatusCode::BAD_GATEWAY, "access_admin_unavailable")
    }

    fn from_status(status: StatusCode) -> Self {
        let error = match status {
            StatusCode::BAD_REQUEST => "invalid_access_change",
            StatusCode::FORBIDDEN => "access_admin_denied",
            StatusCode::NOT_FOUND => "access_target_not_found",
            StatusCode::CONFLICT => "access_change_conflict",
            _ => return Self::unavailable(),
        };
        Self(status, error)
    }
}

#[derive(Deserialize)]
struct AccessChange {
    operation: String,
    input: Value,
}

#[derive(Deserialize)]
struct DocumentTypeScope {
    workspace_id: Option<Uuid>,
}

#[derive(Deserialize)]
struct DocumentTypeStatus {
    type_id: Uuid,
    enabled: bool,
}

pub(crate) fn router(supabase: Supabase) -> Router {
    Router::new()
        .route("/api/v1/access-admin", get(read).post(change))
        .route("/api/v1/access-admin/status", get(status))
        .route("/api/v1/access-admin/onboard", axum::routing::post(onboard))
        .route(
            "/api/v1/platform-branding",
            get(read_branding).put(save_branding),
        )
        .route(
            "/api/v1/document-type-settings",
            get(read_document_type_settings).post(change_document_type_status),
        )
        .route(
            "/api/v1/workspaces/{workspace}/objectives",
            get(read_objectives).post(change_objectives),
        )
        .route(
            "/api/v1/workspaces/{workspace}/document-operations",
            get(read_document_operations).post(change_document_operations),
        )
        .route(
            "/api/v1/workspaces/{workspace}/team",
            get(read_team).post(change_team),
        )
        .with_state(supabase)
}

async fn read_branding(State(supabase): State<Supabase>) -> Result<impl IntoResponse, AdminError> {
    let url = supabase
        .base_url
        .join("/rest/v1/rpc/read_platform_branding")
        .map_err(|_| AdminError::unavailable())?;
    let request = supabase
        .client
        .get(url)
        .header("apikey", &supabase.publishable_key);
    let data = read_rpc(request).await?;
    Ok(([(header::CACHE_CONTROL, "no-store")], Json(data)))
}

async fn save_branding(
    State(supabase): State<Supabase>,
    headers: HeaderMap,
    Json(branding): Json<Value>,
) -> Result<impl IntoResponse, AdminError> {
    let token = bearer(&headers)?;
    supabase.verify_user(token).await?;
    let input = json!({ "settings": branding });
    let data = read_rpc(rpc(&supabase, token, "save_platform_branding", &input)?).await?;
    Ok(([(header::CACHE_CONTROL, "no-store")], Json(data)))
}

async fn status(
    State(supabase): State<Supabase>,
    headers: HeaderMap,
) -> Result<impl IntoResponse, AdminError> {
    let token = bearer(&headers)?;
    supabase.verify_user(token).await?;
    let request = supabase.get("/rest/v1/rpc/can_access_admin", token)?;
    let data = read_rpc(request).await?;
    Ok(([(header::CACHE_CONTROL, "no-store")], Json(data)))
}

async fn read(
    State(supabase): State<Supabase>,
    headers: HeaderMap,
) -> Result<impl IntoResponse, AdminError> {
    let token = bearer(&headers)?;
    supabase.verify_user(token).await?;
    let request = supabase.get("/rest/v1/rpc/read_access_admin", token)?;
    let data = read_rpc(request).await?;
    Ok(([(header::CACHE_CONTROL, "no-store")], Json(data)))
}

async fn change(
    State(supabase): State<Supabase>,
    headers: HeaderMap,
    Json(change): Json<AccessChange>,
) -> Result<Response, AdminError> {
    let token = bearer(&headers)?;
    supabase.verify_user(token).await?;
    if change.operation == "create_partner" {
        return create_partner(&supabase, token, change.input)
            .await
            .map(IntoResponse::into_response);
    }
    apply_change(&supabase, token, "change_access_admin", None, change)
        .await
        .map(IntoResponse::into_response)
}

async fn create_partner(
    supabase: &Supabase,
    token: &str,
    input: Value,
) -> Result<impl IntoResponse + use<>, AdminError> {
    let firm = input["organisation_id"]
        .as_str()
        .and_then(|value| Uuid::parse_str(value).ok())
        .ok_or_else(|| AdminError::from_status(StatusCode::BAD_REQUEST))?
        .to_string();
    let administration = read_rpc(supabase.get("/rest/v1/rpc/read_access_admin", token)?).await?;
    let organisations = administration["organisations"]
        .as_array()
        .ok_or_else(AdminError::unavailable)?;
    if !organisations
        .iter()
        .any(|organisation| organisation["id"] == firm.as_str() && organisation["kind"] == "firm")
    {
        return Err(AdminError::from_status(StatusCode::NOT_FOUND));
    }

    let invitation = json!({
        "operation": "invite",
        "input": { "email": input["email"] }
    });
    let invitation_sent =
        invite_if_needed(supabase, token, "change_access_admin", &invitation).await?;
    let grant = json!({
        "operation": "grant_membership",
        "input": {
            "email": input["email"],
            "organisation_id": firm,
            "role": "firm_partner_owner"
        }
    });
    read_rpc(rpc(supabase, token, "change_access_admin", &grant)?).await?;
    Ok((
        [(header::CACHE_CONTROL, "no-store")],
        Json(json!({ "send_invite": invitation_sent })),
    ))
}

async fn onboard(
    State(supabase): State<Supabase>,
    headers: HeaderMap,
    Json(input): Json<Value>,
) -> Result<impl IntoResponse, AdminError> {
    let token = bearer(&headers)?;
    supabase.verify_user(token).await?;
    invite_if_needed(
        &supabase,
        token,
        "check_client_onboarding",
        &json!({ "input": input }),
    )
    .await?;
    let result = read_rpc(rpc(
        &supabase,
        token,
        "onboard_portal_client",
        &json!({ "input": input }),
    )?)
    .await?;
    Ok(([(header::CACHE_CONTROL, "no-store")], Json(result)))
}

async fn invite_if_needed(
    supabase: &Supabase,
    token: &str,
    check: &str,
    input: &Value,
) -> Result<bool, AdminError> {
    let validation = read_rpc(rpc(supabase, token, check, input)?).await?;
    if validation["send_invite"] != true {
        return Ok(false);
    }
    let email = validation["email"]
        .as_str()
        .ok_or_else(AdminError::unavailable)?;
    if let Err(error) = send_invitation(supabase, email).await {
        // A competing request can create the account after validation.
        let latest = read_rpc(rpc(supabase, token, check, input)?).await?;
        if latest["send_invite"] != false {
            return Err(error);
        }
        return Ok(false);
    }
    Ok(true)
}

async fn read_objectives(
    State(supabase): State<Supabase>,
    Path(workspace): Path<Uuid>,
    headers: HeaderMap,
) -> Result<impl IntoResponse, AdminError> {
    let token = bearer(&headers)?;
    supabase.verify_user(token).await?;
    let request = supabase
        .get("/rest/v1/rpc/read_objective_workspaces", token)?
        .query(&[("workspace_id", workspace)]);
    let data = read_rpc(request).await?;
    Ok(([(header::CACHE_CONTROL, "no-store")], Json(data)))
}

async fn change_objectives(
    State(supabase): State<Supabase>,
    Path(workspace): Path<Uuid>,
    headers: HeaderMap,
    Json(change): Json<AccessChange>,
) -> Result<impl IntoResponse, AdminError> {
    let token = bearer(&headers)?;
    supabase.verify_user(token).await?;
    let data =
        json!({ "workspace_id": workspace, "operation": change.operation, "input": change.input });
    let result = read_rpc(rpc(&supabase, token, "change_objective_workspaces", &data)?).await?;
    Ok(([(header::CACHE_CONTROL, "no-store")], Json(result)))
}

async fn read_document_operations(
    State(supabase): State<Supabase>,
    Path(workspace): Path<Uuid>,
    headers: HeaderMap,
) -> Result<impl IntoResponse, AdminError> {
    let token = bearer(&headers)?;
    supabase.verify_user(token).await?;
    let request = supabase
        .get("/rest/v1/rpc/read_firm_document_operations", token)?
        .query(&[("workspace_id", workspace)]);
    let data = read_rpc(request).await?;
    Ok(([(header::CACHE_CONTROL, "no-store")], Json(data)))
}

async fn read_document_type_settings(
    State(supabase): State<Supabase>,
    Query(scope): Query<DocumentTypeScope>,
    headers: HeaderMap,
) -> Result<impl IntoResponse, AdminError> {
    let token = bearer(&headers)?;
    supabase.verify_user(token).await?;
    let input = json!({ "workspace_id": scope.workspace_id });
    let data = read_rpc(rpc(&supabase, token, "read_document_type_settings", &input)?).await?;
    Ok(([(header::CACHE_CONTROL, "no-store")], Json(data)))
}

async fn change_document_type_status(
    State(supabase): State<Supabase>,
    Query(scope): Query<DocumentTypeScope>,
    headers: HeaderMap,
    Json(status): Json<DocumentTypeStatus>,
) -> Result<impl IntoResponse, AdminError> {
    let token = bearer(&headers)?;
    supabase.verify_user(token).await?;
    let input = json!({
        "workspace_id": scope.workspace_id, "type_id": status.type_id, "enabled": status.enabled
    });
    let data = read_rpc(rpc(&supabase, token, "change_document_type_status", &input)?).await?;
    Ok(([(header::CACHE_CONTROL, "no-store")], Json(data)))
}

async fn change_document_operations(
    State(supabase): State<Supabase>,
    Path(workspace): Path<Uuid>,
    headers: HeaderMap,
    Json(change): Json<AccessChange>,
) -> Result<impl IntoResponse, AdminError> {
    let token = bearer(&headers)?;
    supabase.verify_user(token).await?;
    let data =
        json!({ "workspace_id": workspace, "operation": change.operation, "input": change.input });
    let result = read_rpc(rpc(&supabase, token, "change_firm_document_operations", &data)?).await?;
    Ok(([(header::CACHE_CONTROL, "no-store")], Json(result)))
}

async fn read_team(
    State(supabase): State<Supabase>,
    Path(workspace): Path<Uuid>,
    headers: HeaderMap,
) -> Result<impl IntoResponse, AdminError> {
    let token = bearer(&headers)?;
    supabase.verify_user(token).await?;
    let request = supabase
        .get("/rest/v1/rpc/read_workspace_team", token)?
        .query(&[("workspace_id", workspace)]);
    let data = read_rpc(request).await?;
    Ok(([(header::CACHE_CONTROL, "no-store")], Json(data)))
}

async fn change_team(
    State(supabase): State<Supabase>,
    Path(workspace): Path<Uuid>,
    headers: HeaderMap,
    Json(change): Json<AccessChange>,
) -> Result<impl IntoResponse, AdminError> {
    let token = bearer(&headers)?;
    supabase.verify_user(token).await?;
    apply_change(
        &supabase,
        token,
        "change_workspace_team",
        Some(workspace),
        change,
    )
    .await
}

async fn apply_change(
    supabase: &Supabase,
    token: &str,
    rpc: &str,
    workspace: Option<Uuid>,
    change: AccessChange,
) -> Result<impl IntoResponse + use<>, AdminError> {
    let invite = change.operation == "invite";
    let mut data = json!({ "operation": change.operation, "input": change.input });
    if let Some(workspace) = workspace {
        data["workspace_id"] = json!(workspace);
    }
    let result = read_rpc(self::rpc(supabase, token, rpc, &data)?).await?;
    if invite && result["send_invite"] == true {
        let email = result["email"]
            .as_str()
            .ok_or_else(AdminError::unavailable)?;
        send_invitation(supabase, email).await?;
    }
    Ok(([(header::CACHE_CONTROL, "no-store")], Json(result)))
}

fn rpc(
    supabase: &Supabase,
    token: &str,
    name: &str,
    data: &Value,
) -> Result<reqwest::RequestBuilder, AdminError> {
    let url = supabase
        .base_url
        .join(&format!("/rest/v1/rpc/{name}"))
        .map_err(|_| AdminError::unavailable())?;
    Ok(supabase
        .client
        .post(url)
        .header("apikey", &supabase.publishable_key)
        .bearer_auth(token)
        .json(data))
}

async fn read_rpc(request: reqwest::RequestBuilder) -> Result<Value, AdminError> {
    let response = request
        .send()
        .await
        .map_err(|_| AdminError::unavailable())?;
    if !response.status().is_success() {
        let status = response.status();
        let body = response.json::<Value>().await.unwrap_or_default();
        let code = match body["message"].as_str() {
            Some(
                "Invite this user before granting access"
                | "An account is required before granting a role",
            ) => "invite_before_grant",
            Some("Approval requires a scope and an engagement that has not expired") => {
                "engagement_approval_requirements"
            }
            Some("The partner needs an active membership in this firm") => {
                "partner_membership_required"
            }
            Some("Ended engagements are read-only") => "engagement_ended",
            Some("Enter valid engagement dates and a service scope") => "invalid_engagement_dates",
            Some("Invalid platform logo") => "invalid_platform_logo",
            Some("Invalid platform branding") => "invalid_platform_branding",
            Some("Platform branding changed") => "platform_branding_changed",
            _ => return Err(AdminError::from_status(status)),
        };
        return Err(AdminError(status, code));
    }
    response.json().await.map_err(|_| AdminError::unavailable())
}

async fn send_invitation(supabase: &Supabase, email: &str) -> Result<(), AdminError> {
    let secret = supabase
        .upload_secret
        .as_deref()
        .ok_or_else(AdminError::unavailable)?;
    let url = supabase
        .base_url
        .join("/auth/v1/invite")
        .map_err(|_| AdminError::unavailable())?;
    let response = supabase
        .client
        .post(url)
        .header("apikey", secret)
        .json(&json!({ "email": email }))
        .send()
        .await
        .map_err(|_| AdminError::unavailable())?;
    if !response.status().is_success() {
        return Err(AdminError::unavailable());
    }
    Ok(())
}
