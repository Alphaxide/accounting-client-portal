# Shared development deployment

Run the connected web app, Rust API, and scan worker on one Debian or Ubuntu systemd host. The existing Accounting-Compliance development Supabase project provides Auth, PostgreSQL, and private Storage. The web app, API, and ClamAV listen on loopback. The host's HTTPS reverse proxy forwards the Ledgerly hostname to `127.0.0.1:3000`.

## Prepare the host

Install Node.js 22 or newer, the pnpm version pinned in the root `package.json`, a Rust toolchain for building the locked API, and the distribution's `clamav-daemon` and `clamav-freshclam` packages. The web unit uses `/usr/bin/node`. Override its `ExecStart` through a systemd drop-in if Node is installed elsewhere.

Create separate system users `ledgerly-web` and `ledgerly-api`. Give both users read and execute access to the release tree. Keep the tree owned by the deployment operator. The API, worker, and monitor run as `ledgerly-api`.

Copy [web.env.example](../deploy/web.env.example) and [api.env.example](../deploy/api.env.example) to `/etc/ledgerly/web.env` and `/etc/ledgerly/api.env`. Set the development Supabase values. Keep `api.env` root-owned and mode `0600`. Systemd reads it before running the service. The web file contains the publishable key.

Keep the distribution's ClamAV configuration and apply these settings in `/etc/clamav/clamd.conf`, replacing existing values for the same keys.

```text
TCPAddr 127.0.0.1
TCPSocket 3310
StreamMaxLength 50M
MaxFileSize 50M
MaxScanSize 200M
AlertExceedsMax yes
AlertEncrypted yes
FailIfCvdOlderThan 2
```

Enable the packaged `clamav-freshclam.service` and make sure FreshClam has downloaded signatures before starting the daemon. Keep the default local socket and configure FreshClam's `NotifyClamd /etc/clamav/clamd.conf` so signature updates reload the daemon. [ClamAV configuration reference](https://docs.clamav.net/manual/Usage/Configuration.html)

## Build and start a release

Apply the repository migrations to the development project. Build from the root of a release checkout under `/opt/ledgerly/releases`. Use the same web configuration during build and startup.

```bash
set -a
. /etc/ledgerly/web.env
set +a
pnpm install --frozen-lockfile
pnpm build --webpack
cargo build --release --locked --manifest-path apps/api/Cargo.toml
install -D -m 0755 apps/api/target/release/ledgerly-api bin/ledgerly-api
```

Point `/opt/ledgerly/current` at the built release. Install the units and start them from that checkout.

```bash
sudo install -m 0644 deploy/systemd/* /etc/systemd/system/
sudo systemctl daemon-reload
sudo systemctl enable --now clamav-freshclam.service
sudo systemctl enable --now ledgerly-api.service ledgerly-web.service ledgerly-scan-worker.service ledgerly-scan-status.timer
```

For subsequent releases, move the `current` symlink and restart the API, web, and worker services. Keep the previous release available so the symlink can be reverted if verification fails.

## Verify and monitor

```bash
curl --fail http://127.0.0.1:8080/healthz
curl --fail http://127.0.0.1:3000/sign-in
sudo systemctl start ledgerly-scan-status.service
sudo journalctl -u ledgerly-scan-status.service -u ledgerly-scan-worker.service -u clamav-freshclam.service -n 50
```

The timer checks the queue and ClamAV every minute. It logs the outstanding, ready, and failed counts and the oldest outstanding upload age in seconds. The check fails if ClamAV or the queue is unreachable, an upload has been waiting at least ten minutes, or a failed scan is awaiting retry. Configure the host monitor to alert on failed Ledgerly units and signature refresh errors in the FreshClam journal.

Verify the HTTPS hostname with a development account. Upload a synthetic CSV, confirm it stays restricted until a clean scan, and download it to verify the bytes. For invitation and password reset delivery, configure Supabase Auth with that HTTPS URL, the repository's templates, and SMTP. Use an authorised test inbox for the delivery check. [Auth setup](SUPABASE_SETUP.md#access-administration-and-recovery)
