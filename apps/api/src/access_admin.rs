use axum::{
    Json, Router,
    extract::State,
    http::{HeaderMap, StatusCode, header},
    response::{IntoResponse, Response},
    routing::get,
};
use serde::Deserialize;
use serde_json::{Value, json};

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

pub(crate) fn router(supabase: Supabase) -> Router {
    Router::new()
        .route("/api/v1/access-admin", get(read).post(change))
        .route("/api/v1/access-admin/status", get(status))
        .with_state(supabase)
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
) -> Result<impl IntoResponse, AdminError> {
    let token = bearer(&headers)?;
    supabase.verify_user(token).await?;
    let url = supabase
        .base_url
        .join("/rest/v1/rpc/change_access_admin")
        .map_err(|_| AdminError::unavailable())?;
    let request = supabase
        .client
        .post(url)
        .header("apikey", &supabase.publishable_key)
        .bearer_auth(token)
        .json(&json!({ "operation": change.operation, "input": change.input }));
    let result = read_rpc(request).await?;
    if change.operation == "invite" && result["send_invite"] == true {
        let email = result["email"]
            .as_str()
            .ok_or_else(AdminError::unavailable)?;
        send_invitation(&supabase, email).await?;
    }
    Ok(([(header::CACHE_CONTROL, "no-store")], Json(result)))
}

async fn read_rpc(request: reqwest::RequestBuilder) -> Result<Value, AdminError> {
    let response = request
        .send()
        .await
        .map_err(|_| AdminError::unavailable())?;
    if !response.status().is_success() {
        return Err(AdminError::from_status(response.status()));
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
