use std::{collections::BTreeMap, env, net::SocketAddr, time::Duration};

use axum::{
    Json, Router,
    extract::{Path, State},
    http::{HeaderMap, StatusCode, header},
    response::{IntoResponse, Response},
    routing::get,
};
use reqwest::{Client, Url, redirect};
use serde::{Deserialize, Serialize};
use uuid::Uuid;

mod access_admin;
mod conversations;
mod document_storage;
mod documents;
mod obligations;
mod request_email;
mod workspace_work;

#[derive(Clone)]
struct Supabase {
    client: Client,
    base_url: Url,
    publishable_key: String,
    upload_secret: Option<String>,
}

#[derive(Deserialize)]
struct User {
    id: Uuid,
}

#[derive(Deserialize)]
struct AuthUser {
    #[serde(flatten)]
    user: User,
    #[serde(default)]
    app_metadata: serde_json::Value,
}

fn signed_in_with_password(token: &str) -> bool {
    use base64::{Engine, engine::general_purpose::URL_SAFE_NO_PAD};

    token
        .split('.')
        .nth(1)
        .and_then(|payload| URL_SAFE_NO_PAD.decode(payload).ok())
        .and_then(|payload| serde_json::from_slice::<serde_json::Value>(&payload).ok())
        .and_then(|claims| {
            claims["amr"]
                .as_array()
                .map(|methods| methods.iter().any(|method| method["method"] == "password"))
        })
        .unwrap_or(false)
}

#[derive(Deserialize)]
struct Membership {
    organisation_id: Uuid,
    organisation_kind: WorkspaceKind,
    role: Role,
    organisations: Organisation,
}

#[derive(Deserialize)]
struct Organisation {
    name: String,
}

#[derive(Clone, Copy, Deserialize, Serialize)]
#[serde(rename_all = "snake_case")]
enum WorkspaceKind {
    Client,
    Firm,
}

#[derive(Deserialize, Serialize)]
#[serde(rename_all = "snake_case")]
enum Role {
    ClientOwner,
    ClientAccountant,
    ClientAdminIt,
    FirmPartnerOwner,
    FirmAdminIt,
}

#[derive(Deserialize, Serialize)]
struct Workspace {
    id: Uuid,
    name: String,
    kind: WorkspaceKind,
    roles: Vec<Role>,
}

#[derive(Serialize)]
struct Workspaces {
    workspaces: Vec<Workspace>,
}

#[derive(Deserialize, Serialize)]
struct WorkspaceNavigation {
    #[serde(flatten)]
    workspace: Workspace,
    entities: Vec<Entity>,
    engagements: Vec<Engagement>,
}

#[derive(Deserialize, Serialize)]
struct Entity {
    id: Uuid,
    name: String,
    sites: Vec<Site>,
}

#[derive(Deserialize, Serialize)]
struct Site {
    id: Uuid,
    name: String,
}

#[derive(Deserialize, Serialize)]
struct Engagement {
    id: Uuid,
    client_id: Uuid,
    client_name: String,
    service_scope: String,
    #[serde(default)]
    can_review_documents: bool,
    entities: Vec<Entity>,
}

#[derive(Serialize)]
struct ErrorBody {
    error: &'static str,
}

enum ApiError {
    Unauthenticated,
    WorkspaceNotFound,
    InvalidWorkspaceFilters,
    Unavailable,
}

impl IntoResponse for ApiError {
    fn into_response(self) -> Response {
        let (status, error) = match self {
            Self::Unauthenticated => (StatusCode::UNAUTHORIZED, "unauthenticated"),
            Self::WorkspaceNotFound => (StatusCode::NOT_FOUND, "workspace_not_found"),
            Self::InvalidWorkspaceFilters => (StatusCode::BAD_REQUEST, "invalid_workspace_filters"),
            Self::Unavailable => (StatusCode::BAD_GATEWAY, "workspace_service_unavailable"),
        };

        (
            status,
            [(header::CACHE_CONTROL, "no-store")],
            Json(ErrorBody { error }),
        )
            .into_response()
    }
}

fn bearer(headers: &HeaderMap) -> Result<&str, ApiError> {
    headers
        .get(header::AUTHORIZATION)
        .and_then(|value| value.to_str().ok())
        .and_then(|value| value.split_once(' '))
        .filter(|(scheme, token)| {
            scheme.eq_ignore_ascii_case("bearer")
                && !token.is_empty()
                && !token.contains(char::is_whitespace)
        })
        .map(|(_, token)| token)
        .ok_or(ApiError::Unauthenticated)
}

trait WorkspaceProvider: Clone + Send + Sync + 'static {
    fn verify_user(&self, token: &str) -> impl Future<Output = Result<User, ApiError>> + Send;
    fn active_memberships(
        &self,
        token: &str,
        user: User,
    ) -> impl Future<Output = Result<Vec<Membership>, ApiError>> + Send;
    fn workspace_navigation(
        &self,
        token: &str,
        id: Uuid,
    ) -> impl Future<Output = Result<Option<WorkspaceNavigation>, ApiError>> + Send;
}

impl Supabase {
    fn new(base_url: &str, publishable_key: String) -> Result<Self, &'static str> {
        let base_url = Url::parse(base_url).map_err(|_| "Invalid SUPABASE_URL")?;
        let loopback = matches!(
            base_url.host_str(),
            Some("localhost" | "127.0.0.1" | "[::1]")
        );
        let supported_scheme =
            base_url.scheme() == "https" || (loopback && base_url.scheme() == "http");

        if !supported_scheme
            || base_url.host_str().is_none()
            || base_url.path() != "/"
            || !base_url.username().is_empty()
            || base_url.password().is_some()
            || base_url.query().is_some()
            || base_url.fragment().is_some()
        {
            return Err("SUPABASE_URL must be an HTTPS origin or a loopback HTTP origin");
        }

        if !publishable_key.starts_with("sb_publishable_") {
            return Err("SUPABASE_PUBLISHABLE_KEY must be a Supabase publishable key");
        }

        let client = Client::builder()
            .redirect(redirect::Policy::none())
            .timeout(Duration::from_secs(8))
            .build()
            .map_err(|_| "Could not initialize the Supabase HTTP client")?;

        Ok(Self {
            client,
            base_url,
            publishable_key,
            upload_secret: None,
        })
    }

    fn get(&self, path: &str, token: &str) -> Result<reqwest::RequestBuilder, ApiError> {
        let url = self
            .base_url
            .join(path)
            .map_err(|_| ApiError::Unavailable)?;
        Ok(self
            .client
            .get(url)
            .header("apikey", &self.publishable_key)
            .bearer_auth(token))
    }
}

impl WorkspaceProvider for Supabase {
    async fn verify_user(&self, token: &str) -> Result<User, ApiError> {
        let response = self
            .get("/auth/v1/user", token)?
            .send()
            .await
            .map_err(|_| ApiError::Unavailable)?;

        match response.status() {
            StatusCode::OK => {
                let account: AuthUser = response.json().await.map_err(|_| ApiError::Unavailable)?;
                // Supabase verified the token above. An email-link session can set a
                // password, but only a subsequent password sign-in can use the API.
                if account.app_metadata["ledgerly_password_sign_in"] == true
                    && !signed_in_with_password(token)
                {
                    return Err(ApiError::Unauthenticated);
                }
                Ok(account.user)
            }
            StatusCode::UNAUTHORIZED | StatusCode::FORBIDDEN => Err(ApiError::Unauthenticated),
            _ => Err(ApiError::Unavailable),
        }
    }

    async fn active_memberships(
        &self,
        token: &str,
        user: User,
    ) -> Result<Vec<Membership>, ApiError> {
        // Filter for the verified caller and use their access token so PostgreSQL
        // also applies membership and organisation row-level security.
        let user_filter = format!("eq.{}", user.id);
        let mut memberships = Vec::new();

        loop {
            let page = self
                .get("/rest/v1/memberships", token)?
                .query(&[
                    (
                        "select",
                        "organisation_id,organisation_kind,role,organisations!inner(name)",
                    ),
                    ("user_id", user_filter.as_str()),
                    ("revoked_at", "is.null"),
                    ("order", "organisation_id.asc,role.asc"),
                    ("limit", "200"),
                    ("offset", &memberships.len().to_string()),
                ])
                .send()
                .await
                .map_err(|_| ApiError::Unavailable)?;

            if page.status() == StatusCode::UNAUTHORIZED {
                return Err(ApiError::Unauthenticated);
            }
            let rows: Vec<Membership> = page
                .error_for_status()
                .map_err(|_| ApiError::Unavailable)?
                .json()
                .await
                .map_err(|_| ApiError::Unavailable)?;

            if rows.is_empty() {
                break;
            }

            memberships.extend(rows);
        }
        Ok(memberships)
    }

    async fn workspace_navigation(
        &self,
        token: &str,
        id: Uuid,
    ) -> Result<Option<WorkspaceNavigation>, ApiError> {
        let response = self
            .get("/rest/v1/rpc/read_workspace_navigation", token)?
            .query(&[("workspace_id", id.to_string())])
            .send()
            .await
            .map_err(|_| ApiError::Unavailable)?;

        match response.status() {
            StatusCode::OK => response.json().await.map_err(|_| ApiError::Unavailable),
            StatusCode::UNAUTHORIZED => Err(ApiError::Unauthenticated),
            _ => Err(ApiError::Unavailable),
        }
    }
}

fn group_workspaces(memberships: Vec<Membership>) -> Vec<Workspace> {
    let mut workspaces = BTreeMap::<Uuid, Workspace>::new();
    for row in memberships {
        workspaces
            .entry(row.organisation_id)
            .or_insert_with(|| Workspace {
                id: row.organisation_id,
                name: row.organisations.name,
                kind: row.organisation_kind,
                roles: Vec::new(),
            })
            .roles
            .push(row.role);
    }
    let mut workspaces: Vec<_> = workspaces.into_values().collect();
    workspaces.sort_by(|left, right| left.name.cmp(&right.name));
    workspaces
}

fn router<P: WorkspaceProvider>(supabase: P) -> Router {
    Router::new()
        .route("/healthz", get(|| async { StatusCode::NO_CONTENT }))
        .route("/api/v1/workspaces", get(list_workspaces::<P>))
        .route("/api/v1/workspaces/{id}", get(read_workspace::<P>))
        .with_state(supabase)
}

async fn read_workspace<P: WorkspaceProvider>(
    State(supabase): State<P>,
    Path(id): Path<String>,
    headers: HeaderMap,
) -> Result<impl IntoResponse, ApiError> {
    let token = bearer(&headers)?;
    supabase.verify_user(token).await?;
    let id = Uuid::parse_str(&id).map_err(|_| ApiError::WorkspaceNotFound)?;
    let workspace = supabase
        .workspace_navigation(token, id)
        .await?
        .ok_or(ApiError::WorkspaceNotFound)?;

    Ok(([(header::CACHE_CONTROL, "no-store")], Json(workspace)))
}

async fn list_workspaces<P: WorkspaceProvider>(
    State(supabase): State<P>,
    headers: HeaderMap,
) -> Result<impl IntoResponse, ApiError> {
    let token = bearer(&headers)?;
    let user = supabase.verify_user(token).await?;
    let workspaces = group_workspaces(supabase.active_memberships(token, user).await?);
    Ok((
        [(header::CACHE_CONTROL, "no-store")],
        Json(Workspaces { workspaces }),
    ))
}

#[tokio::main]
async fn main() -> Result<(), Box<dyn std::error::Error>> {
    let mut supabase = Supabase::new(
        &env::var("SUPABASE_URL")?,
        env::var("SUPABASE_PUBLISHABLE_KEY")?,
    )?;
    if let Ok(secret) = env::var("SUPABASE_UPLOAD_SECRET_KEY") {
        if !secret.starts_with("sb_secret_") {
            return Err(
                "SUPABASE_UPLOAD_SECRET_KEY must be a server-only Supabase secret key".into(),
            );
        }
        supabase.upload_secret = Some(secret);
    }
    let address: SocketAddr = env::var("API_BIND_ADDRESS")
        .unwrap_or_else(|_| "127.0.0.1:8080".to_owned())
        .parse()?;
    let listener = tokio::net::TcpListener::bind(address).await?;
    eprintln!("Ledgerly API listening on {}", listener.local_addr()?);
    request_email::start(supabase.clone());
    axum::serve(
        listener,
        router(supabase.clone())
            .merge(documents::router(supabase.clone()))
            .merge(document_storage::router(supabase.clone()))
            .merge(obligations::router(supabase.clone()))
            .merge(workspace_work::router(supabase.clone()))
            .merge(access_admin::router(supabase.clone()))
            .merge(conversations::router(supabase)),
    )
    .await?;
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    use axum::{
        body::{Body, to_bytes},
        http::Request,
    };
    use serde_json::{Value, json};
    use tower::ServiceExt;

    const USER: &str = "10000000-0000-4000-8000-000000000001";
    const CLIENT_WORKSPACE: &str = "20000000-0000-4000-8000-000000000001";
    const FIRM_WORKSPACE: &str = "20000000-0000-4000-8000-000000000002";

    #[derive(Clone)]
    struct TestProvider;

    impl WorkspaceProvider for TestProvider {
        async fn verify_user(&self, token: &str) -> Result<User, ApiError> {
            match token {
                "valid" | "no-memberships" => Ok(User {
                    id: USER.parse().unwrap(),
                }),
                "unavailable" => Err(ApiError::Unavailable),
                _ => Err(ApiError::Unauthenticated),
            }
        }

        async fn active_memberships(
            &self,
            token: &str,
            user: User,
        ) -> Result<Vec<Membership>, ApiError> {
            assert_eq!(user.id, USER.parse::<Uuid>().unwrap());
            if token == "no-memberships" {
                return Ok(Vec::new());
            }
            assert_eq!(token, "valid");
            let membership = |id, kind, role, name| {
                json!({
                    "organisation_id": id, "organisation_kind": kind, "role": role,
                    "organisations": { "name": name }
                })
            };
            Ok(serde_json::from_value(json!([
                membership(
                    CLIENT_WORKSPACE,
                    "client",
                    "client_accountant",
                    "Maji Trading"
                ),
                membership(CLIENT_WORKSPACE, "client", "client_owner", "Maji Trading"),
                membership(
                    FIRM_WORKSPACE,
                    "firm",
                    "firm_partner_owner",
                    "Acacia Accounting"
                )
            ]))
            .unwrap())
        }

        async fn workspace_navigation(
            &self,
            token: &str,
            id: Uuid,
        ) -> Result<Option<WorkspaceNavigation>, ApiError> {
            if token == "no-memberships" || id.to_string() != FIRM_WORKSPACE {
                return Ok(None);
            }
            assert_eq!(token, "valid");
            Ok(Some(serde_json::from_value(navigation_fixture()).unwrap()))
        }
    }

    async fn workspaces(token: Option<&str>) -> Response {
        get_route("/api/v1/workspaces", token).await
    }

    async fn get_route(path: &str, token: Option<&str>) -> Response {
        let mut request = Request::builder().uri(path);
        if let Some(token) = token {
            request = request.header(header::AUTHORIZATION, format!("Bearer {token}"));
        }
        router(TestProvider)
            .oneshot(request.body(Body::empty()).unwrap())
            .await
            .unwrap()
    }

    async fn body(response: Response) -> Value {
        let bytes = to_bytes(response.into_body(), 65_536).await.unwrap();
        serde_json::from_slice(&bytes).unwrap()
    }

    fn navigation_fixture() -> Value {
        json!({
            "id": FIRM_WORKSPACE, "name": "Acacia Accounting", "kind": "firm",
            "roles": ["firm_partner_owner"], "entities": [],
            "engagements": [{
                "id": "30000000-0000-4000-8000-000000000001",
                "client_id": "20000000-0000-4000-8000-000000000001",
                "client_name": "Maji Trading", "service_scope": "VAT review",
                "can_review_documents": true,
                "entities": [{
                    "id": "40000000-0000-4000-8000-000000000001", "name": "Maji Trading Ltd",
                    "sites": [{"id": "50000000-0000-4000-8000-000000000001", "name": "Head office"}]
                }]
            }]
        })
    }

    #[tokio::test]
    async fn workspace_navigation_requires_access_to_the_selected_workspace() {
        let path = format!("/api/v1/workspaces/{FIRM_WORKSPACE}");
        let response = get_route(&path, Some("valid")).await;
        assert_eq!(response.status(), StatusCode::OK);
        assert_eq!(response.headers()[header::CACHE_CONTROL], "no-store");
        assert_eq!(body(response).await, navigation_fixture());

        for (path, token, status) in [
            (path.as_str(), None, StatusCode::UNAUTHORIZED),
            (path.as_str(), Some("no-memberships"), StatusCode::NOT_FOUND),
            (
                "/api/v1/workspaces/invalid",
                Some("valid"),
                StatusCode::NOT_FOUND,
            ),
        ] {
            let response = get_route(path, token).await;
            assert_eq!(response.status(), status);
            assert_eq!(response.headers()[header::CACHE_CONTROL], "no-store");
        }
    }

    #[tokio::test]
    async fn workspace_list_groups_only_active_memberships_for_verified_user() {
        let response = workspaces(Some("valid")).await;
        assert_eq!(response.status(), StatusCode::OK);
        assert_eq!(response.headers()[header::CACHE_CONTROL], "no-store");
        assert_eq!(
            body(response).await,
            json!({ "workspaces": [
                {"id": FIRM_WORKSPACE, "name": "Acacia Accounting", "kind": "firm", "roles": ["firm_partner_owner"]},
                {"id": CLIENT_WORKSPACE, "name": "Maji Trading", "kind": "client", "roles": ["client_accountant", "client_owner"]}
            ] })
        );
    }

    #[tokio::test]
    async fn workspace_list_distinguishes_no_access_invalid_session_and_provider_failure() {
        for (token, status, expected) in [
            (
                None,
                StatusCode::UNAUTHORIZED,
                json!({"error": "unauthenticated"}),
            ),
            (
                Some("invalid extra"),
                StatusCode::UNAUTHORIZED,
                json!({"error": "unauthenticated"}),
            ),
            (
                Some("invalid"),
                StatusCode::UNAUTHORIZED,
                json!({"error": "unauthenticated"}),
            ),
            (
                Some("unavailable"),
                StatusCode::BAD_GATEWAY,
                json!({"error": "workspace_service_unavailable"}),
            ),
            (
                Some("no-memberships"),
                StatusCode::OK,
                json!({"workspaces": []}),
            ),
        ] {
            let response = workspaces(token).await;
            assert_eq!(response.status(), status);
            assert_eq!(response.headers()[header::CACHE_CONTROL], "no-store");
            assert_eq!(body(response).await, expected);
        }
    }

    #[test]
    fn provider_uses_the_caller_token_and_publishable_key() {
        let provider =
            Supabase::new("https://project.supabase.co", "sb_publishable_test".into()).unwrap();
        let request = provider
            .get("/auth/v1/user", "user-token")
            .ok()
            .unwrap()
            .build()
            .unwrap();
        assert_eq!(
            request.url().as_str(),
            "https://project.supabase.co/auth/v1/user"
        );
        assert_eq!(request.headers()["apikey"], "sb_publishable_test");
        assert_eq!(
            request.headers()[header::AUTHORIZATION],
            "Bearer user-token"
        );
        assert!(Supabase::new("http://project.supabase.co", "sb_publishable_test".into()).is_err());
        assert!(Supabase::new("https://project.supabase.co", "sb_secret_test".into()).is_err());
    }
}
