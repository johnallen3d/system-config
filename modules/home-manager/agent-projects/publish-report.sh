open_browser=1
if [ "${1:-}" = "--no-open" ]; then
  open_browser=0
  shift
fi

if [ "$#" -ne 2 ]; then
  echo "Usage: publish-report [--no-open] <dir> <slug>" >&2
  exit 2
fi

dir="$1"
slug="${2#/}"
slug="${slug%/}"

if [ ! -d "$dir" ]; then
  echo "publish-report: directory not found: $dir" >&2
  exit 1
fi

if [ -z "$slug" ] || [[ ! "$slug" =~ ^[A-Za-z0-9._/-]+$ ]] || [[ "$slug" == *".."* ]]; then
  echo "publish-report: invalid slug: $2" >&2
  exit 1
fi

dir="$(cd "$dir" && pwd -P)"

if command -v tailscale >/dev/null 2>&1; then
  ts="tailscale"
elif [ -x /Applications/Tailscale.app/Contents/MacOS/Tailscale ]; then
  ts="/Applications/Tailscale.app/Contents/MacOS/Tailscale"
else
  echo "publish-report: tailscale CLI not found" >&2
  exit 1
fi

host="$("$ts" status --json | jq -r '.Self.DNSName // empty | sub("\\.$"; "")')"
if [ -z "$host" ]; then
  echo "publish-report: could not read Self.DNSName from tailscale status" >&2
  exit 1
fi

server_info="$(python3 - "$dir" <<'PY'
import socket, subprocess, sys

with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as s:
    s.bind(("127.0.0.1", 0))
    port = s.getsockname()[1]

proc = subprocess.Popen(
    [sys.executable, "-m", "http.server", str(port), "--bind", "127.0.0.1", "--directory", sys.argv[1]],
    stdin=subprocess.DEVNULL,
    stdout=subprocess.DEVNULL,
    stderr=subprocess.DEVNULL,
    start_new_session=True,
    close_fds=True,
)
print(port, proc.pid)
PY
)"
read -r port pid <<< "$server_info"

ready=0
for ((i = 0; i < 25; i++)); do
  if curl --noproxy '*' -fs --max-time 2 -o /dev/null "http://127.0.0.1:$port/"; then
    ready=1
    break
  fi
  if ! kill -0 "$pid" 2>/dev/null; then
    break
  fi
  sleep 0.2
done
if [ "$ready" -ne 1 ]; then
  kill "$pid" 2>/dev/null || true
  echo "publish-report: loopback http.server failed to start on 127.0.0.1:$port" >&2
  exit 1
fi

if ! "$ts" serve --bg --https=443 --yes --set-path "/$slug" "http://127.0.0.1:$port" >/dev/null; then
  kill "$pid" 2>/dev/null || true
  exit 1
fi

url="https://$host/$slug/"
code="000"
for ((i = 0; i < 25; i++)); do
  code="$(curl --noproxy '*' -s --max-time 5 -o /dev/null -w '%{http_code}' "$url" || true)"
  if [ "$code" = "200" ]; then
    break
  fi
  sleep 0.2
done
if [ "$code" != "200" ]; then
  kill "$pid" 2>/dev/null || true
  echo "publish-report: expected HTTP 200 from $url, got $code" >&2
  exit 1
fi

if [ "$open_browser" -eq 1 ]; then
  if command -v rex >/dev/null 2>&1; then
    rex open "$url" >&2
  else
    echo "publish-report: rex not found; open manually: $url" >&2
  fi
fi

printf '%s\n' "$url"
