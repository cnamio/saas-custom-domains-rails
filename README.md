# SaaS custom domains with Ruby on Rails and Cnamio

A small, real Rails app for a SaaS where **each customer serves their site at their own domain**. The customer types
`shop.theirbrand.com` on a settings page, the Cnamio connect window takes them through the DNS setup, and the app
marks the domain **Connected** once Cnamio has confirmed the records.

[Cnamio](https://cnamio.com) finds the domain's DNS provider. When the provider allows it, it creates the records
with an API token that the domain owner pastes once (the token is never stored); otherwise it shows the exact records
to copy. It then confirms them on every authoritative nameserver, sends your backend a signed webhook
(`domain.added`) and keeps monitoring the records. It does **not** issue SSL certificates: your hosting does that.

What this example covers:

- a customer settings page (`app/views/settings/show.html.erb`) with the domain and its status;
- a server endpoint that creates the Cnamio session with `CNAMIO_APPLICATION_ID` and `CNAMIO_SECRET` from the
  environment (`CnamioSessionsController`). There is no Ruby SDK, so `app/services/cnamio_client.rb` calls the
  [documented REST API](https://cnamio.com/openapi.json) with `net/http`;
- the browser connect window (`https://connect.cnamio.com/sdk/v1.js`);
- a webhook endpoint that verifies the signature and marks the domain active (`CnamioWebhooksController`);
- a **sandbox mode** that needs no account, so anyone can run it in a few minutes.

## Run it in sandbox mode (no account)

```bash
bin/dev
```

It runs `bundle install`, `bin/rails db:prepare` and `bin/rails server`. Ruby 3.2 or later (Rails 8).

Open http://localhost:3000, type `shop.example.com` and click **Connect domain**. With no credentials set, the app
gets a 30-minute session from Cnamio's sandbox (`POST https://api.cnamio.com/v1/agent/sandbox`, the REST form of the
MCP tool `start_sandbox`). Nothing real is read or written:

- any domain connects (in the window, paste any provider token, or choose to copy the records);
- `conflict.example.com` has a record in the way;
- `pending.example.com` never propagates;
- the provider token `invalid` is refused.

The sandbox sends no webhooks to your app, so the page also follows each connection with
`GET /connect/{jobId}/status` (a good habit anyway: it covers a webhook that never arrived). To try the webhook
endpoint, send it a locally signed event while the server runs:

```bash
bin/rails 'cnamio:simulate_webhook[shop.example.com]'
```

## Tests and live check

```bash
bin/rails test           # offline: HTTP is stubbed with WebMock; webhook verification and the session route
bin/rails cnamio:smoke   # online: check a domain, connect it and follow its status (sandbox, or your app)
```

## Switch to real credentials

1. Create a free account at https://cnamio.com. It comes with a **test** application (simulated DNS, the same API)
   and a **live** one.
2. In the dashboard, generate the test application's secret.
3. `cp .env.example .env` (or set real environment variables, which take precedence) and fill in:
   - `CNAMIO_APPLICATION_ID` and `CNAMIO_SECRET` (server only, never committed);
   - `CNAMIO_OWNERSHIP_KEY`: any long random string. It makes the ownership TXT record unique to each customer, so
     one customer cannot claim a domain that another customer already pointed at you;
   - `CUSTOM_DOMAIN_TARGET`: the hostname your hosting gives for custom domains;
   - `CNAMIO_WEBHOOK_SECRET`: dashboard → Webhooks → Reveal secret.
4. Register `https://<your app>/webhooks/cnamio` as the webhook URL (dashboard → Webhooks). Cnamio only delivers
   to public HTTPS addresses, so use a tunnel when you test locally.
5. Restart the server. When it works, switch to the live application's credentials.

With credentials, the session is bound to the customer, the domain and the records, so the page cannot change any of
them. The sandbox-only webhook secret stops being accepted.

## Architecture

```mermaid
sequenceDiagram
    participant B as Customer's browser
    participant A as Rails app (server)
    participant C as Cnamio API
    participant D as Customer's DNS provider
    B->>A: POST /api/cnamio/session { domain }
    A->>C: POST /token (application id + secret, customer, domain, records)
    C-->>A: session token (60 min)
    A-->>B: token, records (never the secret)
    B->>C: connect window (iframe from connect.cnamio.com)
    C->>D: create records with the provider token (used once) or show them to copy
    B->>A: POST /api/domains/job { jobId } (onCnamioSuccess)
    C->>C: check every authoritative nameserver
    C->>A: POST /webhooks/cnamio domain.added (signed)
    A->>A: verify signature, mark domain active
    B->>A: GET /api/domains (also reconciles with GET /connect/{jobId}/status)
```

| File | What it does |
| --- | --- |
| `app/services/cnamio_client.rb` | REST client: sessions (or a sandbox session), status, per-customer records, webhook verification |
| `app/controllers/cnamio_sessions_controller.rb` | `POST /api/cnamio/session`: the session for the connect window |
| `app/controllers/domains_controller.rb` | `GET /api/domains` (with status reconciliation) and `POST /api/domains/job` |
| `app/controllers/cnamio_webhooks_controller.rb` | `POST /webhooks/cnamio`: the signed webhook, verified over `request.raw_post` |
| `app/models/` | `CustomDomain` and `ProcessedEvent` (webhook ids already handled) |
| `app/views/settings/show.html.erb` | The page and the connect window |
| `lib/tasks/cnamio.rake` | `cnamio:smoke` (live check) and `cnamio:simulate_webhook` |
| `test/` | Minitest with WebMock: the client, the session route and the webhook |

`current_customer` in `ApplicationController` stands in for your auth.

The ownership TXT value is `HMAC-SHA256(CNAMIO_OWNERSHIP_KEY, customer id)`, first 32 hex characters: the same as
`recordsForUser` in Cnamio's Node.js and Python SDKs (the tests pin a value computed with the Node.js SDK).

## Things to know

- The secret stays on the server. The browser only gets a 60-minute session token.
- Only Cnamio's confirmation means connected: `domain.added`, or `status: completed` from the status route. The
  browser's `onCnamioSuccess` only means the records were written (automatic) or that the customer says they added
  them (manual).
- Use a subdomain (`shop.brand.com`). DNS does not allow a CNAME at the bare domain; for that, send `A` records with
  host `@`.
- HTTPS for the customer's domain comes from your hosting (for example its custom-hostname or certificate API), which
  you call when `domain.added` arrives.
- Cnamio never deletes existing DNS records. When a name is already taken, the window shows what is there and the
  domain owner decides.
- If your pages send a Content-Security-Policy, allow `https://connect.cnamio.com` in `script-src` and `frame-src`.

## Learn more

- Developer docs: https://cnamio.com/docs
- Cnamio for AI agents (MCP server, sandbox, agent sign-up): https://cnamio.com/agents
- The same example also exists for Next.js, Laravel and Django (`saas-custom-domains-nextjs`, `-laravel`, `-django`).

## License

MIT, see [LICENSE](LICENSE).
