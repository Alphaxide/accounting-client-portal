mod providers;

use std::{env, fs, time::Duration};

use axum::{
    Json, Router,
    extract::{Path, State},
    http::{HeaderMap, StatusCode, header},
    response::{IntoResponse, Response},
    routing::get,
};
use serde::{Deserialize, Serialize};
use serde_json::{Value, json};
use uuid::Uuid;

use crate::{
    Supabase, WorkspaceProvider, bearer,
    documents::{EVIDENCE_BUCKET, MAX_FILE_BYTES, UploadError, service_rpc, upload_secret},
};

use providers::Destination;

impl From<reqwest::Error> for UploadError {
    fn from(_: reqwest::Error) -> Self {
        Self::unavailable()
    }
}

#[derive(Clone, Copy, Deserialize, PartialEq)]
#[serde(rename_all = "snake_case")]
enum Provider {
    GoogleDrive,
    GoogleCloudStorage,
    Onedrive,
}

#[derive(Deserialize)]
struct Connection {
    id: Uuid,
    organisation_id: Uuid,
    #[serde(flatten)]
    destination: Destination,
}

#[derive(Deserialize)]
struct Transfer {
    version_id: Uuid,
    organisation_id: Uuid,
    connection_id: Uuid,
    provider: Provider,
    destination_ref: String,
    pending_remote_id: Option<String>,
    object_key: String,
    size_bytes: u64,
    scan_sha256: String,
    lease: Uuid,
}

#[derive(Deserialize)]
pub(crate) struct StorageCopy {
    connection_id: Uuid,
    provider: Provider,
    destination_ref: String,
    remote_id: String,
    remote_version: String,
    sha256: String,
    size_bytes: u64,
}

#[derive(Serialize, Deserialize)]
struct Selection {
    selected_connection: Option<Uuid>,
}

pub(crate) fn router(supabase: Supabase) -> Router {
    Router::new()
        .route(
            "/api/v1/workspaces/{id}/document-storage",
            get(read).put(select),
        )
        .with_state(supabase)
}

async fn read(
    State(supabase): State<Supabase>,
    Path(id): Path<Uuid>,
    headers: HeaderMap,
) -> Result<impl IntoResponse, UploadError> {
    let token = bearer(&headers)?;
    supabase.verify_user(token).await?;
    let response = supabase
        .get("/rest/v1/rpc/read_document_storage", token)?
        .query(&[("workspace_id", id)])
        .send()
        .await
        .map_err(|_| UploadError::unavailable())?;
    let data: Value = crate::documents::rpc_response(response).await?;
    Ok(([(header::CACHE_CONTROL, "no-store")], Json(data)))
}

async fn select(
    State(supabase): State<Supabase>,
    Path(id): Path<Uuid>,
    headers: HeaderMap,
    Json(selection): Json<Selection>,
) -> Result<impl IntoResponse, UploadError> {
    let token = bearer(&headers)?;
    supabase.verify_user(token).await?;
    let url = supabase
        .base_url
        .join("/rest/v1/rpc/select_document_storage")
        .map_err(|_| UploadError::unavailable())?;
    let response = supabase
        .client
        .post(url)
        .header("apikey", &supabase.publishable_key)
        .bearer_auth(token)
        .json(&json!({"workspace_id": id, "selected_connection": selection.selected_connection}))
        .send()
        .await
        .map_err(|_| UploadError::unavailable())?;
    if !response.status().is_success() {
        return Err(UploadError::from_status(response.status()));
    }
    Ok((
        StatusCode::NO_CONTENT,
        [(header::CACHE_CONTROL, "no-store")],
    ))
}

fn connection(
    id: Uuid,
    organisation: Uuid,
    provider: Provider,
    destination_ref: &str,
) -> Result<Destination, UploadError> {
    let path =
        env::var_os("LEDGERLY_STORAGE_CONNECTIONS_FILE").ok_or_else(UploadError::unavailable)?;
    let config = fs::read_to_string(path).map_err(|_| UploadError::unavailable())?;
    let connections: Vec<Connection> =
        serde_json::from_str(&config).map_err(|_| UploadError::unavailable())?;
    let mut matches = connections.into_iter().filter(|entry| entry.id == id);
    let entry = matches
        .next()
        .filter(|entry| {
            entry.organisation_id == organisation
                && entry.destination.provider() == provider
                && entry.destination.target() == destination_ref
        })
        .ok_or_else(UploadError::unavailable)?;
    if matches.next().is_some() {
        return Err(UploadError::unavailable());
    }
    Ok(entry.destination)
}

pub(crate) async fn process_next(supabase: &Supabase) -> Result<bool, UploadError> {
    let Some(job): Option<Transfer> =
        service_rpc(supabase, "claim_document_storage_transfer", &json!({})).await?
    else {
        return Ok(false);
    };
    let copied =
        match tokio::time::timeout(Duration::from_secs(150), transfer(supabase, &job)).await {
            Ok(Ok(copy)) => Some(copy),
            _ => {
                eprintln!(
                    "Document storage transfer failed for version {}. Retry scheduled.",
                    job.version_id
                );
                None
            }
        };
    let applied: bool = service_rpc(
        supabase,
        "finish_document_storage_transfer",
        &json!({
            "target_version": job.version_id,
            "transfer_lease": job.lease,
            "destination_id": copied.as_ref().map(|item| &item.id),
            "destination_version": copied.as_ref().map(|item| &item.version),
            "checksum": copied.as_ref().map(|_| &job.scan_sha256),
        }),
    )
    .await?;
    if !applied {
        eprintln!(
            "Document storage transfer lease or scan state changed for version {}.",
            job.version_id
        );
    }
    Ok(true)
}

async fn transfer(
    supabase: &Supabase,
    job: &Transfer,
) -> Result<providers::RemoteFile, UploadError> {
    let key: Vec<_> = job.object_key.split('/').collect();
    if key.len() != 3
        || key[0].parse::<Uuid>() != Ok(job.organisation_id)
        || key[1].parse::<Uuid>().is_err()
        || key[2].parse::<Uuid>() != Ok(job.version_id)
    {
        return Err(UploadError::unavailable());
    }
    let destination = connection(
        job.connection_id,
        job.organisation_id,
        job.provider,
        &job.destination_ref,
    )?;
    let url = supabase
        .base_url
        .join(&format!(
            "/storage/v1/object/authenticated/{EVIDENCE_BUCKET}/{}",
            job.object_key
        ))
        .map_err(|_| UploadError::unavailable())?;
    let source = supabase
        .client
        .get(url)
        .timeout(Duration::from_secs(45))
        .header("apikey", upload_secret(supabase)?);
    let bytes = verified_bytes(source, job.size_bytes, &job.scan_sha256).await?;
    let token = destination.token(&supabase.client).await?;
    destination
        .validate_target(&supabase.client, &token)
        .await?;
    let pending_id = match (&destination, &job.pending_remote_id) {
        (Destination::GoogleDrive { .. }, None) => {
            let id = destination
                .generate_drive_id(&supabase.client, &token)
                .await?;
            let reserved: Option<String> = service_rpc(supabase, "reserve_document_storage_remote_id", &json!({
                "target_version": job.version_id, "transfer_lease": job.lease, "proposed_id": id,
            })).await?;
            Some(reserved.ok_or_else(UploadError::unavailable)?)
        }
        (_, id) => id.clone(),
    };
    let client = &supabase.client;
    let file = destination
        .upload(client, &token, job.version_id, pending_id.as_deref(), bytes)
        .await?;
    destination
        .read_verified(client, &token, &file, job.size_bytes, &job.scan_sha256)
        .await?;
    Ok(file)
}

pub(crate) async fn download_copy(
    supabase: &Supabase,
    organisation: Uuid,
    copy: StorageCopy,
    filename: &str,
) -> Result<Response, UploadError> {
    static DOWNLOADS: tokio::sync::Semaphore = tokio::sync::Semaphore::const_new(3);
    let _limit = DOWNLOADS
        .try_acquire()
        .map_err(|_| UploadError::unavailable())?;
    let destination = connection(
        copy.connection_id,
        organisation,
        copy.provider,
        &copy.destination_ref,
    )?;
    let token = destination.token(&supabase.client).await?;
    let file = providers::RemoteFile {
        id: copy.remote_id,
        version: copy.remote_version,
    };
    let bytes = destination
        .read_verified(
            &supabase.client,
            &token,
            &file,
            copy.size_bytes,
            &copy.sha256,
        )
        .await?;
    let mut disposition = String::from("attachment; filename*=UTF-8''");
    use std::fmt::Write;
    for byte in filename.bytes() {
        if byte.is_ascii_alphanumeric() || b"-._~".contains(&byte) {
            disposition.push(char::from(byte));
        } else {
            write!(disposition, "%{byte:02X}").expect("write to String");
        }
    }
    Ok((
        [
            (header::CACHE_CONTROL, "no-store"),
            (header::CONTENT_TYPE, "application/octet-stream"),
            (header::CONTENT_DISPOSITION, &disposition),
            (header::X_CONTENT_TYPE_OPTIONS, "nosniff"),
        ],
        bytes,
    )
        .into_response())
}

async fn verified_bytes(
    request: reqwest::RequestBuilder,
    size: u64,
    checksum: &str,
) -> Result<Vec<u8>, UploadError> {
    let response = request
        .header("Accept-Encoding", "identity")
        .send()
        .await
        .and_then(reqwest::Response::error_for_status)
        .map_err(|_| UploadError::unavailable())?;
    verify_response(response, size, checksum).await
}

async fn verify_response(
    mut response: reqwest::Response,
    size: u64,
    checksum: &str,
) -> Result<Vec<u8>, UploadError> {
    if !response.status().is_success() || size == 0 || size > MAX_FILE_BYTES {
        return Err(UploadError::unavailable());
    }
    let mut bytes = Vec::with_capacity(size as usize);
    while let Some(chunk) = response
        .chunk()
        .await
        .map_err(|_| UploadError::unavailable())?
    {
        if bytes.len() + chunk.len() > size as usize {
            return Err(UploadError::unavailable());
        }
        bytes.extend_from_slice(&chunk);
    }
    let digest = aws_lc_rs::digest::digest(&aws_lc_rs::digest::SHA256, &bytes);
    if bytes.len() != size as usize || digest_hex(digest.as_ref()) != checksum {
        return Err(UploadError::unavailable());
    }
    Ok(bytes)
}

pub(crate) fn digest_hex(bytes: &[u8]) -> String {
    const HEX: &[u8] = b"0123456789abcdef";
    let mut output = String::with_capacity(bytes.len() * 2);
    for byte in bytes {
        output.push(char::from(HEX[(byte >> 4) as usize]));
        output.push(char::from(HEX[(byte & 15) as usize]));
    }
    output
}

#[cfg(test)]
mod tests {
    use super::*;

    #[tokio::test]
    async fn external_bytes_must_match_the_scanned_size_and_checksum() {
        let csv = b"total\n12\n";
        let checksum =
            digest_hex(aws_lc_rs::digest::digest(&aws_lc_rs::digest::SHA256, csv).as_ref());
        let response = |body: &[u8]| axum::http::Response::new(body.to_vec()).into();
        assert_eq!(
            verify_response(response(csv), csv.len() as u64, &checksum)
                .await
                .unwrap(),
            csv
        );
        for changed in [b"total\n13\n".as_slice(), b"total\n1\n", b"total\n012\n"] {
            assert!(
                verify_response(response(changed), csv.len() as u64, &checksum)
                    .await
                    .is_err()
            );
        }
    }
}
