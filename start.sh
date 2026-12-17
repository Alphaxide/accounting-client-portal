#!/usr/bin/env bash
set -euo pipefail

cd -- "$(dirname -- "${BASH_SOURCE[0]}")"

case "${1:-dev}" in
  dev) frontend_script=dev ;;
  production) frontend_script=start ;;
  -h|--help)
    echo 'Usage: ./start.sh [dev|production]'
    echo 'Set FRONTEND_PORT or API_PORT to override ports 3000 and 8080.'
    exit 0
    ;;
  *)
    echo 'Usage: ./start.sh [dev|production]' >&2
    exit 2
    ;;
esac

frontend_port=${FRONTEND_PORT:-3000}
api_port=${API_PORT:-8080}
for port in "$frontend_port" "$api_port"; do
  if [[ ! $port =~ ^[1-9][0-9]{0,4}$ ]] || (( port > 65535 )); then
    echo 'FRONTEND_PORT and API_PORT must be between 1 and 65535.' >&2
    exit 2
  fi
done
if [[ $frontend_port == "$api_port" ]]; then
  echo 'The frontend and API need different ports.' >&2
  exit 2
fi

if [[ ! -d node_modules/next ]]; then
  echo 'Install the frontend dependencies with pnpm install first.' >&2
  exit 1
fi
if [[ $frontend_script == start && ! -f .next/BUILD_ID ]]; then
  echo 'Run npm run build before starting in production mode.' >&2
  exit 1
fi

env_files=()
for path in .env.local apps/api/.env.local; do
  if [[ -f $path ]]; then
    env_files+=("--env-file=$path")
  fi
done

# Put each service and its child processes in a separate process group.
set -m
service_pids=()
stop_services() {
  local pid
  for pid in "${service_pids[@]}"; do
    kill -TERM -- "-$pid" 2>/dev/null || true
  done
  wait "${service_pids[@]}" 2>/dev/null || true
}
trap stop_services EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM

printf 'Starting portal at http://127.0.0.1:%s and API at http://127.0.0.1:%s\n' "$frontend_port" "$api_port"

API_BIND_ADDRESS="127.0.0.1:$api_port" node "${env_files[@]}" -e '
  const { spawnSync } = require("node:child_process");
  const result = spawnSync("cargo", ["run", "--locked", "--manifest-path", "apps/api/Cargo.toml"], { stdio: "inherit" });
  if (result.error) console.error(`Could not start the Rust API. ${result.error.message}`);
  process.exitCode = result.status ?? 1;
' &
service_pids+=("$!")

LEDGERLY_API_BASE_URL="http://127.0.0.1:$api_port/api/v1" \
  npm run "$frontend_script" -- --hostname 127.0.0.1 --port "$frontend_port" &
service_pids+=("$!")

wait -n "${service_pids[@]}"
