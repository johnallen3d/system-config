## Showing John pages and HTML reports

- To put a page in front of John, run `rex open "$url"`. It opens on the Mac
  running his Rex app, from any host, and forwards `localhost` URLs first,
  so `rex open http://localhost:3000` shows a dev server on this host. Use it
  only for things John asked to see; it opens his browser.
- HTML reports for John always use a dark theme (dark background, light
  text; no light-mode variant).
- Always give John a tailnet link too, never just a file path: it lasts past
  your turn and works from his other devices. Run `publish-report <dir> <slug>`
  to start a persistent loopback HTTP server, map `/<slug>` via Tailscale Serve
  (leaving other Serve mappings alone), verify HTTP 200, and open it with
  `rex open`.
