# Selectable document storage

Client Owners and Client Admin / IT can choose an approved option under **Document storage** in a client workspace. Private Supabase Storage is the default. A change applies when a new upload or replacement is confirmed. Previously confirmed versions retain their original destination.

Uploads enter private Supabase Storage for ClamAV scanning. For a selected external destination, the worker copies the exact scanned bytes, reads them back, compares the SHA-256 checksum, and records the provider's file ID and version marker. Interrupted copies reuse their reserved ID or create-only object name. The settings page shows transfers waiting for a scan or copy, failed attempts awaiting retry, blocked scans, and verified copies.

Client and firm downloads still go through the existing workspace, engagement, and scan checks. After a copy is verified, Ledgerly tries the external copy first and verifies its bytes before returning them. Private Supabase Storage remains the fallback if the provider is slow, unavailable, or returns changed bytes.

## Provision an isolated connection

1. Apply the selectable storage and unique destination migrations through `20261128002100_unique_document_storage_destination.sql`. Deploy the API, web app, and scan worker together before enabling any external connection.
2. Set `LEDGERLY_STORAGE_CONNECTIONS_FILE` in the API and worker environment to a JSON file readable by the Ledgerly API service account. Restrict access to the file because it contains OAuth secrets. The web app only receives the connection label, provider and ID.
3. Use a dedicated folder or bucket for the organisation and credentials scoped to that destination. Review inherited permissions with the provider administrator before any client document is copied. Use a separate connection ID when changing a destination. Rotate credentials in place for the same approved destination.
4. Register a connection with an operator database account. The database stores the provider and destination identifiers and defaults the connection to disabled.

```sql
insert into compliance_work.storage_connections
  (id, organisation_id, provider, destination_ref, name)
values
  ('11111111-0000-4000-8000-000000000001', '<client-workspace-uuid>',
   'google_drive', '<shared-drive-id>/<shared-drive-folder-id>', 'Client document archive');
```

The connection file is a JSON array. These entries are illustrative.

```json
[
  {
    "id": "11111111-0000-4000-8000-000000000001",
    "organisation_id": "<client-workspace-uuid>",
    "provider": "google_drive",
    "drive_id": "<shared-drive-id>",
    "folder_id": "<shared-drive-folder-id>",
    "credentials": {
      "client_id": "<google-oauth-client-id>",
      "client_secret": "<google-oauth-client-secret>",
      "refresh_token": "<google-refresh-token>"
    }
  },
  {
    "id": "11111111-0000-4000-8000-000000000002",
    "organisation_id": "<client-workspace-uuid>",
    "provider": "google_cloud_storage",
    "bucket": "<private-bucket-name>",
    "credentials": {
      "client_id": "<google-oauth-client-id>",
      "client_secret": "<google-oauth-client-secret>",
      "refresh_token": "<google-refresh-token>"
    }
  },
  {
    "id": "11111111-0000-4000-8000-000000000003",
    "organisation_id": "<client-workspace-uuid>",
    "provider": "onedrive",
    "drive_id": "<drive-id>",
    "folder_id": "<folder-item-id>",
    "tenant_id": "<entra-tenant-uuid>",
    "client_id": "<entra-application-id>",
    "client_secret": "<entra-application-secret>"
  }
]
```

| Provider | Database destination reference | Provider setup |
| --- | --- | --- |
| Google Drive | Shared drive ID followed by `/` and the folder ID | Grant the dedicated Google identity permission to add children. Verify shared drive membership and external sharing settings. [Drive shared drives](https://developers.google.com/workspace/drive/api/guides/enable-shareddrives) |
| Google Cloud Storage | Bucket name | Enable uniform bucket-level access and explicitly enforce public access prevention. Grant the dedicated identity bucket metadata read and object create/read permissions. Enable object versioning for recovery. [Cloud Storage preconditions](https://cloud.google.com/storage/docs/request-preconditions) |
| OneDrive | Drive ID followed by `/` and the folder item ID | Use OneDrive for Business and an Entra app authorised to the approved SharePoint site or library. Verify the app grant, inherited access and external sharing. [Microsoft Graph selected permissions](https://learn.microsoft.com/en-us/graph/permissions-selected-overview) |

## Verify before enabling for client use

Run the first acceptance check in a synthetic development workspace with a private test destination. Enable the connection there using the operator's database account, select it in the portal, and upload a synthetic CSV. Confirm the transfer reaches **Verified copies** and that the stored provider object and the Ledgerly download match the original bytes. Repeat after interrupting a copy and confirm there is one remote object for the upload version.

Sign in as an unrelated tenant and verify the connection and the file are inaccessible. Verify the object's provider-side access with an unrelated identity and an anonymous request. Interrupt provider access and verify Ledgerly can still serve the authorised private copy. Keep client connections disabled until these checks pass for that provider and destination.

Monitor `ledgerly-scan-worker.service` for transfer failures. A failed transfer retries after five minutes. Disabling a connection stops new transfers and prevents new uploads from being assigned to it. A worker that has already claimed a transfer can finish its current attempt.
