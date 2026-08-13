# Self-hosted push notifications (ntfy + UnifiedPush)

CoClinic delivers Android push notifications without Google Play Services
or internet access. The pieces are:

```
phone (CoClinic app)  ──Matrix pusher registration──▶  Synapse (LAN)
                                                        │
                                                        │ HTTP POST  /_matrix/push/v1/notify
                                                        ▼
                                        ntfy  (Matrix gateway built-in)
                                                        │  UnifiedPush
                                                        ▼
                              ntfy app / UP distributor on the phone
```

* **Synapse** holds the pusher config. When an event arrives, it POSTs the
  notification to the gateway URL.
* **ntfy** exposes the Matrix gateway at
  `/_matrix/push/v1/notify` and converts Matrix push format into
  UnifiedPush messages.
* **The phone** receives them through a UnifiedPush distributor (the ntfy
  app is the simplest one).

No Google Play Services and no external internet are required: everything
stays on the clinic LAN.

## 1. Deploy ntfy on the LAN server

On the machine that runs Synapse (`192.168.1.19`), start ntfy on port
`8082` (see `LanConfig.pushGatewayPort`):

```bash
docker run -d \
  --name ntfy \
  --restart unless-stopped \
  -p 8082:80 \
  -v ntfy_data:/var/lib/ntfy \
  -e NTFY_BASE_URL=http://192.168.1.19:8082 \
  binwiederhier/ntfy serve
```

`NTFY_BASE_URL` is required — the Matrix gateway refuses to run without it.

## 2. Verify the Matrix gateway

```bash
curl http://192.168.1.19:8082/_matrix/push/v1/notify
```

must return:

```json
{"unifiedpush":{"gateway":"matrix"}}
```

If you see nothing, the URL path is being rewritten (reverse proxy) or the
base URL is not set.

## 3. App configuration

The app already points at this gateway:

* `lib/config/lan_config.dart` → `LanConfig.pushGatewayUrl`
  (`http://192.168.1.19:8082/_matrix/push/v1/notify`), used as the default
  of the `pushNotificationsGatewayUrl` setting.
* On Android the UnifiedPush flow auto-detects the self-hosted gateway by
  probing the distributor endpoint, so no per-device config is needed
  (`lib/utils/background_push.dart`).

If your gateway address differs, edit `LanConfig` (single source of truth)
or override the `pushNotificationsGatewayUrl` value in the app settings.

## 4. On the phone

1. Install the **ntfy** app from F-Droid or the Play Store — it acts as a
   UnifiedPush distributor (works without Google Play Services).
2. Open CoClinic and log in. On the first run the UnifiedPush dialog asks
   which distributor to register with; pick ntfy and point it at
   `http://192.168.1.19:8082` if it does not fill itself in.

The app then registers a Matrix pusher with Synapse using the detected
gateway and your per-device endpoint.

## 5. Test

CoClinic's settings screen has a "Send test notification" action. If it
works, real messages will also wake the phone.

Check the registered pushers from Synapse:

```bash
curl -H "Authorization: Bearer <access_token>" \
  http://192.168.1.19:8080/_matrix/client/v3/pushers
```

## 6. Hardening (optional)

Private servers with authentication should still let the gateway write to
UnifiedPush topics (which all start with `up*`):

```bash
docker exec -it ntfy ntfy user add --role=admin admin
docker exec -it ntfy ntfy access '*' '*' deny
docker exec -it ntfy ntfy access up 'up*' write-only
```

Note: the Matrix gateway path `/_matrix/push/v1/notify` must stay
reachable by Synapse without a browser session.

## iOS

This path is Android-only (UnifiedPush). iOS push requires FCM + an APNs
key uploaded to the Firebase console and cannot be built on this Windows
machine — revisit when a Mac or CI runner is available.
