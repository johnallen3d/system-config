## Showing John pages and HTML reports

- To put a page in front of John, run `rex open "$url"`. It opens on the Mac
  running his Rex app, from any host, and forwards `localhost` URLs first,
  so `rex open http://localhost:3000` shows a dev server on this host. Use it
  only for things John asked to see; it opens his browser.
- HTML reports for John always use a dark theme (dark background, light
  text; no light-mode variant).
- Always give John a tailnet link too, never just a file path: it lasts past
  your turn and works from his other devices. Serve the
  report directory from a loopback HTTP server that keeps running after
  your turn, then publish it on a unique path:
  `nohup python3 -m http.server "$port" --bind 127.0.0.1 --directory "$dir" >/dev/null 2>&1 &`
  and `tailscale serve --bg --https=443 --set-path "/$slug" "http://127.0.0.1:$port"`
  (the macOS Tailscale app can't serve directories directly). The host is
  `tailscale status --json`'s `.Self.DNSName` without the trailing dot
  (not `hostname`). Check that `https://$host/$slug/` returns 200
  (`curl --noproxy '*'`) before sharing it, then `rex open` it. Leave other
  Serve mappings alone.
