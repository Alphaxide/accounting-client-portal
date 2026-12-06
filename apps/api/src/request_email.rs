use std::{env, time::Duration};

use reqwest::{StatusCode, Url};
use serde::Deserialize;
use serde_json::{Value, json};
use tokio::time::{Instant, MissedTickBehavior, interval};
use uuid::Uuid;

use crate::{Supabase, documents::service_rpc};

const TEST_SENDER: &str = "Ledgerly <onboarding@resend.dev>";

struct EmailWorker {
    api_key: String,
    from: String,
    test_recipient: Option<String>,
    portal_url: Url,
}

#[derive(Deserialize)]
struct Notification {
    id: Uuid,
    lease_id: Uuid,
    email: String,
    kind: Event,
    workspace_id: Uuid,
    engagement_id: Option<Uuid>,
}

#[derive(Deserialize)]
#[serde(rename_all = "snake_case")]
enum Event {
    Created,
    Due,
    Uploaded,
    Reply,
    ChangesRequested,
    Completed,
}

impl Event {
    fn copy(&self) -> (&'static str, &'static str) {
        match self {
            Self::Created => (
                "New document request",
                "Your accounting team has requested documents.",
            ),
            Self::Due => (
                "Document request due tomorrow",
                "A document request is due tomorrow and is still waiting for files.",
            ),
            Self::Uploaded => (
                "Files received for a document request",
                "A client uploaded a file for a document request you created.",
            ),
            Self::Reply => (
                "New reply to a document request",
                "There is a new reply on a document request.",
            ),
            Self::ChangesRequested => (
                "Changes requested for an uploaded file",
                "Your accounting team requested changes to a file you uploaded.",
            ),
            Self::Completed => (
                "Document request completed",
                "Your accounting team marked a document request as complete.",
            ),
        }
    }
}

pub(crate) fn start(supabase: Supabase) {
    let setting = |name| {
        env::var(name)
            .ok()
            .map(|value| value.trim().to_owned())
            .filter(|value| !value.is_empty())
    };
    let Some(api_key) = setting("RESEND_API_KEY") else {
        return;
    };
    let from = setting("RESEND_FROM_EMAIL").unwrap_or_else(|| TEST_SENDER.to_owned());
    let address = from
        .rsplit('<')
        .next()
        .unwrap_or(&from)
        .trim_end_matches('>')
        .trim();
    let test_recipient = if address.to_ascii_lowercase().ends_with("@resend.dev") {
        let Some(recipient) = setting("RESEND_EMAIL") else {
            eprintln!(
                "Request emails disabled: set RESEND_EMAIL to the Resend account address for testing"
            );
            return;
        };
        Some(recipient)
    } else {
        None
    };
    let portal_url = setting("PORTAL_PUBLIC_URL")
        .and_then(|value| Url::parse(&value).ok())
        .filter(|url| {
            let local = matches!(url.host_str(), Some("localhost" | "127.0.0.1" | "[::1]"));
            (url.scheme() == "https" || (local && url.scheme() == "http"))
                && url.has_host()
                && url.username().is_empty()
                && url.password().is_none()
                && url.path() == "/"
                && url.query().is_none()
                && url.fragment().is_none()
        });
    let Some(portal_url) = portal_url else {
        eprintln!("Request emails disabled: set PORTAL_PUBLIC_URL to the portal origin");
        return;
    };
    if supabase.upload_secret.is_none() {
        eprintln!("Request emails disabled: SUPABASE_UPLOAD_SECRET_KEY is required");
        return;
    }

    let worker = EmailWorker {
        api_key,
        from,
        test_recipient,
        portal_url,
    };
    tokio::spawn(worker.run(supabase));
}

impl EmailWorker {
    async fn run(self, supabase: Supabase) {
        let mut poll = interval(Duration::from_secs(15));
        poll.set_missed_tick_behavior(MissedTickBehavior::Skip);
        let mut next_reminders = Instant::now();
        let claim = json!({ "test_recipient": self.test_recipient });

        loop {
            poll.tick().await;
            if Instant::now() >= next_reminders {
                let result =
                    service_rpc::<bool>(&supabase, "queue_request_email_reminders", &json!({}))
                        .await;
                let delay = if result.is_ok() {
                    Duration::from_secs(600)
                } else {
                    eprintln!("Could not queue document request reminders");
                    Duration::from_secs(60)
                };
                next_reminders = Instant::now() + delay;
            }

            for _ in 0..8 {
                let notification = match service_rpc::<Option<Notification>>(
                    &supabase,
                    "claim_request_email",
                    &claim,
                )
                .await
                {
                    Ok(Some(notification)) => notification,
                    Ok(None) => break,
                    Err(_) => {
                        eprintln!("Could not claim a document request email");
                        break;
                    }
                };
                if self
                    .test_recipient
                    .as_ref()
                    .is_some_and(|email| !notification.email.eq_ignore_ascii_case(email))
                {
                    eprintln!("Blocked a request email outside the Resend test recipient");
                    break;
                }
                let result = self.send(&supabase, &notification).await;
                let saved = service_rpc::<bool>(
                    &supabase,
                    "finish_request_email",
                    &json!({ "job_id": notification.id, "claim_id": notification.lease_id, "result": result }),
                )
                .await;
                if !matches!(saved, Ok(true)) {
                    eprintln!(
                        "Could not record request email outcome for job {}",
                        notification.id
                    );
                    break;
                }
                if result == "retry" {
                    break;
                }
            }
        }
    }

    async fn send(&self, supabase: &Supabase, notification: &Notification) -> &'static str {
        let mut link = self.portal_url.clone();
        link.query_pairs_mut()
            .append_pair("view", "requests")
            .append_pair("workspace", &notification.workspace_id.to_string());
        if let Some(engagement) = notification.engagement_id {
            link.query_pairs_mut()
                .append_pair("engagement", &engagement.to_string());
        }
        let (subject, summary) = notification.kind.copy();
        let response = supabase
            .client
            .post("https://api.resend.com/emails")
            .bearer_auth(&self.api_key)
            .header(
                "Idempotency-Key",
                format!("ledgerly/request/{}", notification.id),
            )
            .json(&json!({
                "from": self.from,
                "to": [notification.email],
                "subject": format!("Ledgerly: {subject}"),
                "text": format!("{summary}\n\nSign in to review the request:\n{link}\n")
            }))
            .send()
            .await;
        let Ok(response) = response else {
            eprintln!("Resend request failed for job {}", notification.id);
            return "retry";
        };
        let status = response.status();
        if status.is_success() {
            return "sent";
        }
        eprintln!(
            "Resend returned HTTP {} for job {}",
            status.as_u16(),
            notification.id
        );
        if status == StatusCode::CONFLICT {
            let error = response.json::<Value>().await.ok();
            if error.as_ref().and_then(|body| body["name"].as_str())
                == Some("invalid_idempotent_request")
            {
                return "rejected";
            }
            return "retry";
        }
        if status.is_server_error()
            || matches!(
                status,
                StatusCode::REQUEST_TIMEOUT
                    | StatusCode::TOO_MANY_REQUESTS
                    | StatusCode::UNAUTHORIZED
                    | StatusCode::FORBIDDEN
            )
        {
            return "retry";
        }
        "rejected"
    }
}
