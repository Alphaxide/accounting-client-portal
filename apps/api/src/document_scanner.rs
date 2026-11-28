use std::{env, io, net::SocketAddr, time::Duration};

use serde::{Deserialize, Serialize};
use tokio::{
    io::{AsyncBufReadExt, AsyncRead, AsyncReadExt, AsyncWrite, AsyncWriteExt, BufReader},
    net::TcpStream,
    time::{sleep, timeout},
};
use uuid::Uuid;

use crate::{
    Supabase,
    documents::{EVIDENCE_BUCKET, MAX_FILE_BYTES, UploadError, service_rpc, upload_secret},
};

const SCAN_TIMEOUT: Duration = Duration::from_secs(120);
const POLL_INTERVAL: Duration = Duration::from_secs(10);
const STREAM_CHUNK_SIZE: usize = 64 * 1024;
const OLDEST_UPLOAD_LIMIT_SECONDS: u64 = 600;

#[derive(Serialize)]
struct EmptyRequest {}

#[derive(Deserialize)]
struct ScanJob {
    version_id: Uuid,
    lease: Uuid,
    object_key: String,
    size_bytes: Option<u64>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize)]
#[serde(rename_all = "snake_case")]
enum Verdict {
    Clean,
    Blocked,
    Failed,
}

#[derive(Serialize)]
struct FinishRequest {
    version_id: Uuid,
    lease: Uuid,
    verdict: Verdict,
    sha256: Option<String>,
}

#[derive(Deserialize, Serialize)]
struct QueueStatus {
    outstanding: u64,
    ready: u64,
    failed: u64,
    oldest_upload_seconds: u64,
}

fn scanner_address() -> Result<SocketAddr, Box<dyn std::error::Error>> {
    let scanner: SocketAddr = env::var("LEDGERLY_CLAMD_ADDRESS")
        .unwrap_or_else(|_| "127.0.0.1:3310".to_owned())
        .parse()?;
    if !scanner.ip().is_loopback() {
        return Err("LEDGERLY_CLAMD_ADDRESS must be a loopback address".into());
    }
    Ok(scanner)
}

pub(crate) async fn check_status(supabase: &Supabase) -> Result<(), Box<dyn std::error::Error>> {
    let scanner = scanner_address()?;
    let queue: QueueStatus = service_rpc(supabase, "read_document_scan_queue", &EmptyRequest {})
        .await
        .map_err(|_| "Could not read the document scan queue")?;
    println!("{}", serde_json::to_string(&queue)?);
    timeout(Duration::from_secs(5), async {
        let mut stream = TcpStream::connect(scanner).await?;
        stream.write_all(b"zPING\0").await?;
        let mut reply = [0; 5];
        stream.read_exact(&mut reply).await?;
        if &reply != b"PONG\0" {
            return Err(io::Error::new(
                io::ErrorKind::InvalidData,
                "Unexpected clamd reply",
            ));
        }
        Ok(())
    })
    .await
    .map_err(|_| "ClamAV health check timed out")?
    .map_err(|_| "ClamAV health check failed")?;

    if queue.failed > 0 || queue.oldest_upload_seconds >= OLDEST_UPLOAD_LIMIT_SECONDS {
        return Err("The document scan queue requires attention".into());
    }
    Ok(())
}

pub(crate) async fn run(supabase: &Supabase, once: bool) -> Result<(), Box<dyn std::error::Error>> {
    let secret =
        upload_secret(supabase).map_err(|_| "The scanner requires SUPABASE_UPLOAD_SECRET_KEY")?;
    let scanner = scanner_address()?;

    if once {
        return process_next(supabase, scanner, secret)
            .await
            .map(|_| ())
            .map_err(|_| "Document scanner could not update the scan queue".into());
    }
    tokio::join!(
        async {
            loop {
                match process_next(supabase, scanner, secret).await {
                    Ok(true) => continue,
                    Ok(false) => {}
                    Err(_) => {
                        eprintln!("Document scanner could not update the scan queue. Retrying.")
                    }
                }
                sleep(POLL_INTERVAL).await;
            }
        },
        async {
            loop {
                match crate::document_storage::process_next(supabase).await {
                    Ok(true) => continue,
                    Ok(false) => {}
                    Err(_) => eprintln!(
                        "Document storage worker could not update the transfer queue. Retrying."
                    ),
                }
                sleep(POLL_INTERVAL).await;
            }
        }
    );
    Ok(())
}

async fn process_next(
    supabase: &Supabase,
    scanner: SocketAddr,
    secret: &str,
) -> Result<bool, UploadError> {
    let job: Option<ScanJob> =
        service_rpc(supabase, "claim_document_scan", &EmptyRequest {}).await?;
    let Some(job) = job else {
        return Ok(false);
    };
    let (verdict, sha256) = match timeout(SCAN_TIMEOUT, scan(supabase, scanner, secret, &job)).await
    {
        Ok(Ok(result)) => result,
        _ => {
            eprintln!(
                "Document scan attempt failed. The version stays restricted until a successful scan."
            );
            (Verdict::Failed, None)
        }
    };
    let request = FinishRequest {
        version_id: job.version_id,
        lease: job.lease,
        verdict,
        sha256,
    };
    let applied: bool = service_rpc(supabase, "finish_document_scan_hashed", &request).await?;
    if !applied {
        eprintln!("Document scan lease expired before the result was recorded.");
    }
    Ok(true)
}

async fn scan(
    supabase: &Supabase,
    scanner: SocketAddr,
    secret: &str,
    job: &ScanJob,
) -> Result<(Verdict, Option<String>), Box<dyn std::error::Error>> {
    let expected_size = job
        .size_bytes
        .filter(|size| (1..=MAX_FILE_BYTES).contains(size))
        .ok_or("Invalid registered scan size")?;
    let key_parts: Vec<_> = job.object_key.split('/').collect();
    if key_parts.len() != 3
        || key_parts.iter().any(|part| {
            Uuid::parse_str(part)
                .map(|id| id.to_string() != *part)
                .unwrap_or(true)
        })
        || key_parts[2] != job.version_id.to_string()
    {
        return Err("Invalid registered storage path".into());
    }
    let url = supabase.base_url.join(&format!(
        "/storage/v1/object/authenticated/{EVIDENCE_BUCKET}/{}",
        job.object_key
    ))?;
    let mut content = supabase
        .client
        .get(url)
        .header("apikey", secret)
        .header("Accept-Encoding", "identity")
        .timeout(SCAN_TIMEOUT)
        .send()
        .await?
        .error_for_status()?;
    let mut connection = TcpStream::connect(scanner).await?;
    connection.write_all(b"zINSTREAM\0").await?;
    let mut bytes_received = 0;
    let mut checksum = aws_lc_rs::digest::Context::new(&aws_lc_rs::digest::SHA256);
    while let Some(bytes) = content.chunk().await? {
        bytes_received += bytes.len() as u64;
        if bytes_received > expected_size {
            return Err("Downloaded file exceeds the registered size".into());
        }
        checksum.update(&bytes);
        for chunk in bytes.chunks(STREAM_CHUNK_SIZE) {
            write_chunk(&mut connection, chunk).await?;
        }
    }
    if bytes_received != expected_size {
        return Err("Downloaded file is shorter than the registered size".into());
    }
    write_chunk(&mut connection, &[]).await?;
    let verdict = read_verdict(connection).await?;
    let sha256 = (verdict == Verdict::Clean)
        .then(|| crate::document_storage::digest_hex(checksum.finish().as_ref()));
    Ok((verdict, sha256))
}

async fn write_chunk(connection: &mut (impl AsyncWrite + Unpin), data: &[u8]) -> io::Result<()> {
    connection
        .write_all(&(data.len() as u32).to_be_bytes())
        .await?;
    connection.write_all(data).await
}

async fn read_verdict(connection: impl AsyncRead + Unpin) -> io::Result<Verdict> {
    let mut response = Vec::new();
    BufReader::new(connection.take(4096))
        .read_until(0, &mut response)
        .await?;
    let verdict = match response.as_slice() {
        b"stream: OK\0" => Verdict::Clean,
        value if value.starts_with(b"stream: ") && value.ends_with(b" FOUND\0") => Verdict::Blocked,
        _ => Verdict::Failed,
    };
    Ok(verdict)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[tokio::test]
    async fn only_complete_clamd_verdicts_can_release_or_block_a_file() {
        for (reply, expected) in [
            (b"stream: OK\0".as_slice(), Verdict::Clean),
            (
                b"stream: Test.Signature FOUND\0".as_slice(),
                Verdict::Blocked,
            ),
            (b"stream: OK".as_slice(), Verdict::Failed),
            (
                b"INSTREAM size limit exceeded. ERROR\0".as_slice(),
                Verdict::Failed,
            ),
            (b"unexpected OK\0".as_slice(), Verdict::Failed),
        ] {
            assert_eq!(read_verdict(reply).await.unwrap(), expected);
        }
    }

    #[tokio::test]
    async fn chunks_use_network_order_and_end_with_empty_frame() {
        let mut output = Vec::new();
        write_chunk(&mut output, b"csv").await.unwrap();
        write_chunk(&mut output, b"").await.unwrap();
        assert_eq!(output, b"\0\0\0\x03csv\0\0\0\0");
    }
}
