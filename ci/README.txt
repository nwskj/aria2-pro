aria2-pro static build
======================

Files
  aria2c.exe / aria2c   - the client (statically linked except FreeBSD builds)
  aria2.conf            - tuned config, HTTP(S) + BitTorrent + JSON-RPC
  cacert.pem            - CA bundle, required by OpenSSL-based builds (HTTPS)
  aria2.session         - session file, used for resume

Quick start
  ./aria2c --conf-path=aria2.conf "https://example.com/file.zip"
  ./aria2c --conf-path=aria2.conf "magnet:?xt=urn:btih:..."
  ./aria2c --conf-path=aria2.conf /path/to/file.torrent

Defaults baked into the binary
  max-connection-per-server = 128   (official cap is 16, raised on purpose)
  split                     = 128
  min-split-size            = 1M
  max-upload-limit          = 2K
  max-overall-upload-limit  = 2K

RPC
  http://127.0.0.1:6800/jsonrpc  (secret: 123456)

Notes
  * Windows builds use Windows TLS (SChannel) for x86/x64/arm64 unless built with OpenSSL.
  * Upload is capped at 2 KB/s: seeding ratio will grow very slowly by design.
  * Edit dir= in aria2.conf to change the download directory.
