use std::time::Duration;

use axum::http::StatusCode;
use reqwest::{Client, Response, Url};
use serde::Deserialize;
use serde_json::{Value, json};
use uuid::Uuid;

use crate::documents::UploadError;

use super::{Provider, verified_bytes, verify_response};

const DRIVE_API: &str = "https://www.googleapis.com/drive/v3/";
const DRIVE_UPLOAD: &str = "https://www.googleapis.com/upload/drive/v3/files";
const GCS_API: &str = "https://storage.googleapis.com/storage/v1/";
const GCS_UPLOAD: &str = "https://storage.googleapis.com/upload/storage/v1/";
const GRAPH_API: &str = "https://graph.microsoft.com/v1.0/";
const FILE_TIMEOUT: Duration = Duration::from_secs(45);

#[derive(Deserialize)]
pub(super) struct GoogleCredentials {
    client_id: String,
    client_secret: String,
    refresh_token: String,
}

#[derive(Deserialize)]
#[serde(tag = "provider", rename_all = "snake_case")]
pub(super) enum Destination {
    GoogleDrive {
        drive_id: String,
        folder_id: String,
        credentials: GoogleCredentials,
    },
    GoogleCloudStorage {
        bucket: String,
        credentials: GoogleCredentials,
    },
    Onedrive {
        drive_id: String,
        folder_id: String,
        tenant_id: Uuid,
        client_id: String,
        client_secret: String,
    },
}

pub(super) struct RemoteFile {
    pub id: String,
    pub version: String,
}

#[derive(Deserialize)]
struct AccessToken {
    access_token: String,
}

impl Destination {
    pub fn provider(&self) -> Provider {
        match self {
            Self::GoogleDrive { .. } => Provider::GoogleDrive,
            Self::GoogleCloudStorage { .. } => Provider::GoogleCloudStorage,
            Self::Onedrive { .. } => Provider::Onedrive,
        }
    }

    pub fn target(&self) -> String {
        match self {
            Self::GoogleCloudStorage { bucket, .. } => bucket.clone(),
            Self::GoogleDrive {
                drive_id,
                folder_id,
                ..
            }
            | Self::Onedrive {
                drive_id,
                folder_id,
                ..
            } => format!("{drive_id}/{folder_id}"),
        }
    }

    pub async fn token(&self, client: &Client) -> Result<String, UploadError> {
        let request = match self {
            Self::GoogleDrive { credentials, .. }
            | Self::GoogleCloudStorage { credentials, .. } => {
                client.post("https://oauth2.googleapis.com/token").form(&[
                    ("grant_type", "refresh_token"),
                    ("client_id", credentials.client_id.as_str()),
                    ("client_secret", credentials.client_secret.as_str()),
                    ("refresh_token", credentials.refresh_token.as_str()),
                ])
            }
            Self::Onedrive {
                tenant_id,
                client_id,
                client_secret,
                ..
            } => client
                .post(format!(
                    "https://login.microsoftonline.com/{tenant_id}/oauth2/v2.0/token"
                ))
                .form(&[
                    ("grant_type", "client_credentials"),
                    ("client_id", client_id.as_str()),
                    ("client_secret", client_secret.as_str()),
                    ("scope", "https://graph.microsoft.com/.default"),
                ]),
        };
        let token: AccessToken = read_json(request.send().await?).await?;
        if token.access_token.is_empty() {
            return Err(UploadError::unavailable());
        }
        Ok(token.access_token)
    }

    pub async fn generate_drive_id(
        &self,
        client: &Client,
        token: &str,
    ) -> Result<String, UploadError> {
        let data: Value = read_json(
            client
                .get(format!("{DRIVE_API}files/generateIds"))
                .bearer_auth(token)
                .query(&[("count", "1"), ("space", "drive")])
                .send()
                .await?,
        )
        .await?;
        value_string(&data["ids"][0])
    }

    pub async fn validate_target(&self, client: &Client, token: &str) -> Result<(), UploadError> {
        let valid = match self {
            Self::GoogleDrive {
                drive_id,
                folder_id,
                ..
            } => {
                let folder: Value = read_json(
                    client
                        .get(path(DRIVE_API, &["files", folder_id])?)
                        .bearer_auth(token)
                        .query(&[
                            ("supportsAllDrives", "true"),
                            (
                                "fields",
                                "mimeType,driveId,trashed,capabilities(canAddChildren)",
                            ),
                        ])
                        .send()
                        .await?,
                )
                .await?;
                folder["mimeType"] == "application/vnd.google-apps.folder"
                    && folder["trashed"] == false
                    && folder["capabilities"]["canAddChildren"] == true
                    && folder["driveId"] == *drive_id
            }
            Self::GoogleCloudStorage { bucket, .. } => {
                let target: Value = read_json(
                    client
                        .get(path(GCS_API, &["b", bucket])?)
                        .bearer_auth(token)
                        .query(&[("fields", "iamConfiguration")])
                        .send()
                        .await?,
                )
                .await?;
                target["iamConfiguration"]["uniformBucketLevelAccess"]["enabled"] == true
                    && target["iamConfiguration"]["publicAccessPrevention"] == "enforced"
            }
            Self::Onedrive {
                drive_id,
                folder_id,
                ..
            } => {
                let folder: Value = read_json(
                    client
                        .get(path(GRAPH_API, &["drives", drive_id, "items", folder_id])?)
                        .bearer_auth(token)
                        .send()
                        .await?,
                )
                .await?;
                folder["folder"].is_object()
                    && folder["id"] == *folder_id
                    && folder["parentReference"]["driveId"] == *drive_id
            }
        };
        valid.then_some(()).ok_or_else(UploadError::unavailable)
    }

    pub async fn upload(
        &self,
        client: &Client,
        token: &str,
        version: Uuid,
        pending_id: Option<&str>,
        bytes: Vec<u8>,
    ) -> Result<RemoteFile, UploadError> {
        let name = version.to_string();
        match self {
            Self::GoogleDrive { folder_id, .. } => {
                let id = pending_id.ok_or_else(UploadError::unavailable)?;
                let metadata = json!({"id": id, "name": name, "parents": [folder_id]});
                let response = client
                    .post(DRIVE_UPLOAD)
                    .bearer_auth(token)
                    .query(&[("uploadType", "resumable"), ("supportsAllDrives", "true")])
                    .header("X-Upload-Content-Type", "application/octet-stream")
                    .header("X-Upload-Content-Length", bytes.len())
                    .json(&metadata)
                    .send()
                    .await?;
                if response.status() != StatusCode::CONFLICT {
                    let session = redirect_location(&response)?;
                    if !response.status().is_success()
                        || session.origin()
                            != Url::parse(DRIVE_UPLOAD)
                                .map_err(|_| UploadError::unavailable())?
                                .origin()
                        || !session.username().is_empty()
                        || session.password().is_some()
                        || !session.path().starts_with("/upload/drive/v3/files")
                    {
                        return Err(UploadError::unavailable());
                    }
                    let upload = client
                        .put(session)
                        .bearer_auth(token)
                        .timeout(FILE_TIMEOUT)
                        .header("Content-Type", "application/octet-stream")
                        .body(bytes)
                        .send()
                        .await?;
                    accept_write(upload, StatusCode::CONFLICT)?;
                }
                self.metadata(client, token, id).await
            }
            Self::GoogleCloudStorage { bucket, .. } => {
                let url = path(GCS_UPLOAD, &["b", bucket, "o"])?;
                let response = client
                    .post(url)
                    .bearer_auth(token)
                    .query(&[
                        ("uploadType", "media"),
                        ("name", &name),
                        ("ifGenerationMatch", "0"),
                    ])
                    .header("Content-Type", "application/octet-stream")
                    .timeout(FILE_TIMEOUT)
                    .body(bytes)
                    .send()
                    .await?;
                accept_write(response, StatusCode::PRECONDITION_FAILED)?;
                self.metadata(client, token, &name).await
            }
            Self::Onedrive {
                drive_id,
                folder_id,
                ..
            } => {
                let folder = format!("{}:", graph_id(folder_id)?);
                let item = format!("{name}:");
                let upload = path(
                    GRAPH_API,
                    &["drives", drive_id, "items", &folder, &item, "content"],
                )?;
                let response = client
                    .put(upload)
                    .bearer_auth(token)
                    .query(&[("@microsoft.graph.conflictBehavior", "fail")])
                    .header("Content-Type", "application/octet-stream")
                    .timeout(FILE_TIMEOUT)
                    .body(bytes)
                    .send()
                    .await?;
                accept_write(response, StatusCode::CONFLICT)?;
                let lookup = path(GRAPH_API, &["drives", drive_id, "items", &folder, &name])?;
                let item: Value =
                    read_json(client.get(lookup).bearer_auth(token).send().await?).await?;
                self.graph_file(&item)
            }
        }
    }

    async fn metadata(
        &self,
        client: &Client,
        token: &str,
        id: &str,
    ) -> Result<RemoteFile, UploadError> {
        let request = match self {
            Self::GoogleDrive { .. } => client.get(path(DRIVE_API, &["files", id])?).query(&[
                ("supportsAllDrives", "true"),
                ("fields", "id,version,parents,driveId,trashed"),
            ]),
            Self::GoogleCloudStorage { bucket, .. } => {
                client.get(path(GCS_API, &["b", bucket, "o", id])?)
            }
            Self::Onedrive { drive_id, .. } => {
                client.get(path(GRAPH_API, &["drives", drive_id, "items", id])?)
            }
        };
        let item: Value = read_json(request.bearer_auth(token).send().await?).await?;
        match self {
            Self::GoogleDrive {
                drive_id,
                folder_id,
                ..
            } => {
                if item["driveId"] != *drive_id
                    || item["trashed"] != false
                    || !item["parents"]
                        .as_array()
                        .is_some_and(|parents| parents.iter().any(|parent| parent == folder_id))
                {
                    return Err(UploadError::unavailable());
                }
                Ok(RemoteFile {
                    id: value_string(&item["id"])?,
                    version: value_string(&item["version"])?,
                })
            }
            Self::GoogleCloudStorage { .. } => Ok(RemoteFile {
                id: value_string(&item["name"])?,
                version: value_string(&item["generation"])?,
            }),
            Self::Onedrive { .. } => self.graph_file(&item),
        }
    }

    fn graph_file(&self, item: &Value) -> Result<RemoteFile, UploadError> {
        let Self::Onedrive {
            drive_id,
            folder_id,
            ..
        } = self
        else {
            return Err(UploadError::unavailable());
        };
        if !item["file"].is_object()
            || item["parentReference"]["id"] != *folder_id
            || item["parentReference"]["driveId"] != *drive_id
        {
            return Err(UploadError::unavailable());
        }
        Ok(RemoteFile {
            id: value_string(&item["id"])?,
            version: value_string(&item["eTag"])?,
        })
    }

    pub async fn read_verified(
        &self,
        client: &Client,
        token: &str,
        file: &RemoteFile,
        size: u64,
        checksum: &str,
    ) -> Result<Vec<u8>, UploadError> {
        match self {
            Self::GoogleCloudStorage { bucket, .. } => {
                let url = path(GCS_API, &["b", bucket, "o", &file.id])?;
                verified_bytes(
                    client
                        .get(url)
                        .bearer_auth(token)
                        .timeout(FILE_TIMEOUT)
                        .query(&[("alt", "media"), ("generation", &file.version)]),
                    size,
                    checksum,
                )
                .await
            }
            Self::GoogleDrive { .. } => {
                let url = path(DRIVE_API, &["files", &file.id])?;
                let bytes = verified_bytes(
                    client
                        .get(url)
                        .bearer_auth(token)
                        .timeout(FILE_TIMEOUT)
                        .query(&[("alt", "media"), ("supportsAllDrives", "true")]),
                    size,
                    checksum,
                )
                .await?;
                self.verify_metadata(client, token, file).await?;
                Ok(bytes)
            }
            Self::Onedrive { drive_id, .. } => {
                let url = path(
                    GRAPH_API,
                    &["drives", drive_id, "items", &file.id, "content"],
                )?;
                let reply = client
                    .get(url)
                    .bearer_auth(token)
                    .timeout(FILE_TIMEOUT)
                    .send()
                    .await?;
                let response = if reply.status() == StatusCode::FOUND {
                    let url = redirect_location(&reply)?;
                    if !graph_download_host(&url) {
                        return Err(UploadError::unavailable());
                    }
                    client
                        .get(url)
                        .timeout(FILE_TIMEOUT)
                        .header("Accept-Encoding", "identity")
                        .send()
                        .await?
                } else {
                    reply
                };
                let bytes = verify_response(response.error_for_status()?, size, checksum).await?;
                self.verify_metadata(client, token, file).await?;
                Ok(bytes)
            }
        }
    }

    async fn verify_metadata(
        &self,
        client: &Client,
        token: &str,
        file: &RemoteFile,
    ) -> Result<(), UploadError> {
        let current = self.metadata(client, token, &file.id).await?;
        if current.id != file.id || current.version != file.version {
            return Err(UploadError::unavailable());
        }
        Ok(())
    }
}

fn path(base: &str, parts: &[&str]) -> Result<Url, UploadError> {
    let mut url = Url::parse(base).map_err(|_| UploadError::unavailable())?;
    let mut segments = url
        .path_segments_mut()
        .map_err(|_| UploadError::unavailable())?;
    segments.pop_if_empty();
    for part in parts {
        if part.is_empty() || *part == "." || *part == ".." {
            return Err(UploadError::unavailable());
        }
        segments.push(part);
    }
    drop(segments);
    Ok(url)
}

fn graph_id(value: &str) -> Result<&str, UploadError> {
    if value.is_empty()
        || !value
            .bytes()
            .all(|byte| byte.is_ascii_alphanumeric() || b"-_.!".contains(&byte))
    {
        return Err(UploadError::unavailable());
    }
    Ok(value)
}

fn graph_download_host(url: &Url) -> bool {
    url.scheme() == "https"
        && url.port_or_known_default() == Some(443)
        && url.username().is_empty()
        && url.password().is_none()
        && url.host_str().is_some_and(|host| {
            [".sharepoint.com", ".files.1drv.com"]
                .iter()
                .any(|suffix| host.ends_with(suffix))
        })
}

fn redirect_location(response: &Response) -> Result<Url, UploadError> {
    response
        .headers()
        .get("Location")
        .and_then(|value| value.to_str().ok())
        .and_then(|value| Url::parse(value).ok())
        .ok_or_else(UploadError::unavailable)
}

fn accept_write(response: Response, retry_status: StatusCode) -> Result<(), UploadError> {
    if response.status().is_success() || response.status() == retry_status {
        return Ok(());
    }
    Err(UploadError::unavailable())
}

async fn read_json<T: serde::de::DeserializeOwned>(response: Response) -> Result<T, UploadError> {
    Ok(response.error_for_status()?.json().await?)
}

fn value_string(value: &Value) -> Result<String, UploadError> {
    value
        .as_str()
        .filter(|value| !value.is_empty() && value.len() <= 300)
        .map(str::to_owned)
        .ok_or_else(UploadError::unavailable)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn providers_preserve_scoped_paths_and_reject_untrusted_download_hosts() {
        let graph = path(
            GRAPH_API,
            &["drives", "b!drive", "items", "folder:", "file:", "content"],
        )
        .unwrap();
        assert_eq!(
            graph.path(),
            "/v1.0/drives/b!drive/items/folder:/file:/content"
        );
        let gcs = path(GCS_API, &["b", "private", "o", "folder/object"]).unwrap();
        assert!(gcs.path().ends_with("/folder%2Fobject"));
        for url in [
            "http://example.sharepoint.com/download",
            "https://example.sharepoint.com.evil.test/download",
            "https://example.sharepoint.com:8443/download",
            "https://user@example.sharepoint.com/download",
        ] {
            assert!(!graph_download_host(&Url::parse(url).unwrap()));
        }
        assert!(graph_download_host(
            &Url::parse("https://tenant.sharepoint.com/download").unwrap()
        ));
    }
}
