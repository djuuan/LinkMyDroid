# LinkMyDroid Relay Server

Optional self-hosted zero-knowledge WebSocket relay for staying linked when your Mac and Android phone are on different networks.

- Forwards only opaque ChaCha20-Poly1305 encrypted `LMD1` binary frames.
- Cannot read clipboard contents, files, notifications, SMS, or photos.
- Authenticates connections with an optional `RELAY_TOKEN` and isolates pairs by their HMAC-derived `room` ID.

## Quick Start

```sh
RELAY_TOKEN=your-secret-token bun run src/index.ts
```

Or with Docker:

```sh
RELAY_TOKEN=your-secret-token docker compose up -d
```

Put behind Caddy or Nginx with TLS (`wss://relay.yourdomain.com/ws`) for internet use.
