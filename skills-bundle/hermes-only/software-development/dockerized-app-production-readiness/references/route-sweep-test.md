# Route-sweep security test (NestJS + Express 5 + supertest + vitest)

Proven in ContactHub `apps/api/test/security.spec.ts` (11 tests, ~15 s with Testcontainers).

## Enumerate real routes
```ts
const stack = (h.http as any)._events.request.router.stack;   // Express 5 app behind Nest's http server
routes = stack.filter((l) => l.route).flatMap((l) => Object.keys(l.route.methods)
  .map((m) => ({ method: m.toUpperCase(), path: l.route.path }))).filter((r) => r.path.startsWith('/api/v1/'));
```
Guard the sweep itself: `routes.length > 50` and `toContain` a few known paths per module, or a
router-shape change silently empties every loop and all tests go green.

## Fill :params with real ids of org A
Create one of each resource in `beforeAll` (contact, tag, user, role, account connected via mock,
import upload, export). `fill(path)` picks the id by path segment; unknown → a fixed nil-ish uuid.
Control test: no GET route falls back to the nil uuid, and every filled GET returns <400 for org A.
Only then does "org B gets 404" prove isolation instead of a bad id.

## Assertions
| Who | Routes | Expect |
|---|---|---|
| anonymous | all non-public | 401 |
| A with csrf `''` and with B's valid csrf | all non-GET | 403 |
| org B admin | all with `:param` (send `{}` body) | 400 or 404 only (403/2xx = leak); then A's records unchanged |
| A Viewer | all non-GET except `/auth/*` | 403 |
| A admin | all GET except downloads/csv/qr | body !~ `passwordHash|tokenHash|ciphertext|qrImage|\$argon2|"token"` |
| anonymous | metrics | gauges present, no `+84`, phones, uuids |

Collect leaks into an array and `expect(leaks).toEqual([])` so one run lists every bad route.

## Extras worth including
- Sealed credential: `open(key, ciphertext, accountId)` works, with another uuid as AAD throws.
- Upload name `../../etc/<img onerror>.csv` stored without `/`; two `file` fields → 400/413; JSON body → 400.
- Export of `=HYPERLINK(...)` cell comes out prefixed `'`.
- Supertest dynamic method: `(agent as any)[method.toLowerCase()](url)`.
