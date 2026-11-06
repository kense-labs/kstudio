# KStudio pairing server

Introduces a Mac and an iPad for one-off pairing over WebRTC, and provides
local test endpoints for iPad alert delivery. `kstudio.dev` provides the same
interfaces in production; this server is for self-hosting and tests.

The pairing secret stays after the `#` in the link, which browsers do not send,
and both devices check each other's certificates end to end. The server cannot
pair itself or inspect their traffic. The signaling interface is described in
`src/share/signal.rs`.

```sh
cargo run -p kstudio-share-server                  # http://127.0.0.1:8787
KSTUDIO_SHARE_SERVER=http://127.0.0.1:8787 cargo run  # KStudio pairing through it
```

`KSTUDIO_SHARE_SERVER` and the `/share/v1` paths are established protocol names;
they remain unchanged for compatibility with the iPad app.

## Running it for real

Use HTTPS outside local development, for example behind Caddy:

```
pair.example.com {
    reverse_proxy 127.0.0.1:8787
}
```

Most connections are direct. For the rest (strict NATs, some corporate
networks), run a TURN relay such as coturn and tell the server about it:

```
# /etc/turnserver.conf
use-auth-secret
static-auth-secret=<a long random secret>
realm=pair.example.com
listening-port=3478
fingerprint
no-cli
```

```sh
KSTUDIO_SHARE_LISTEN=127.0.0.1:8787 \
KSTUDIO_SHARE_STUN=stun:pair.example.com:3478 \
KSTUDIO_SHARE_TURN=turn:pair.example.com:3478 \
KSTUDIO_SHARE_TURN_SECRET=<the same secret> \
kstudio-share-server
```

Each side gets TURN credentials of its own that last a day (coturn's REST
scheme). The relay only ever carries encrypted traffic.

## Endpoints

- `/share/v1/...`: one-off Mac/iPad introductions (see `src/share/signal.rs`).
- `/push/v1/devices`: registers a test push device.
- `/push/v1/send`: accepts an encrypted test alert.
- `/push/v1/sent`: reads retained test alerts; this local server does not send
  them to Apple Push Notification service.
- `/healthz`: `ok`.

There is no browser join page or public session-sharing endpoint.
