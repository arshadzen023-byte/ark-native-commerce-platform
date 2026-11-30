# ARK Multi-Tenant Runtime Contract (Draft)

Status: design contract only. No network endpoint or licence enforcement is enabled by this document.

## Goal

Keep the existing GlowHit commerce and Designer experience intact while allowing the same native Flutter codebase to produce isolated branded apps for multiple WooCommerce tenants.

## Tenant identity

Every build must be associated with immutable server-issued identifiers:
- tenant_id
- app_id
- package_name (unique per app)
- store_origin (HTTPS only)
- config_version

The build pipeline injects only a public app identifier and non-secret bootstrap URL. No GitHub token, signing key, licence secret, payment secret or WordPress administrator credential may be compiled into the APK.

The app must not trust a tenant_id supplied by an arbitrary deep link or an unauthenticated client request. The SaaS API derives tenant access from a short-lived credential bound to the registered app/site.

## Signed runtime configuration

Proposed response envelope:
- payload: tenant_id, app_id, package_name, store_origin, api_origin, config_version, issued_at, expires_at, feature_entitlements, branding and supported designer schema version.
- signature: detached signature over the exact canonical payload bytes.

The Flutter client verifies the signature with a pinned public key before applying the configuration. The private signing key remains only in the SaaS server secret store. Key rotation must support a bounded overlap period.

Use a versioned schema and reject unknown critical fields. Validate HTTPS origins and package ID format before use. Never evaluate remote code or download executable Dart/JavaScript.

## Licence and plan behaviour

The signed feature-entitlement snapshot controls presentation only. Every paid server-side operation must also check tenant ownership, subscription status and entitlement at the API boundary.

On expiry:
- stop new paid Designer edits/publish operations and new APK build requests;
- disable paid feature entry points using the server-provided entitlement matrix;
- preserve account access, renewal/payment access, existing order history and customer support paths;
- never delete customer content or historical orders;
- use a defined, short offline grace policy and show a clear renewal state.

The client cannot be the only enforcement point because APKs can be modified.

## Existing feature preservation

Tenant work must not rewrite or bypass the current:
- WooCommerce Store API/session/cart behaviour;
- COD and UPI/payment confirmation flow;
- checkout, shipping, saved addresses and order confirmation;
- orders, tracking, account and notifications;
- Designer drafts, media attachment IDs, component children, Margin/Padding/Dimension contract, publish response verification;
- App Bar, Search, Navigation Bar and floating actions.

All tenant-aware service changes must be additive and retain the single-store compatibility path until multi-tenant integration tests pass.

## Build isolation

The central service owns the GitHub App installation and build queue. Each job is bound to one app_id and receives a short-lived tenant-scoped configuration. Build outputs, signing profiles, package IDs and release channels must never be mixed across tenants.

Prefer per-tenant Android signing keys stored in a managed secret store or KMS. Never commit keystores or passwords. Do not expose raw artifact upload tokens to the WordPress plugin.

## Required integration tests

1. Tenant A cannot read or mutate Tenant B config, Designer JSON, media references or build status.
2. Wrong, expired, revoked or replayed site credentials are rejected.
3. Modified config payloads fail signature verification.
4. Package ID collision is rejected before build dispatch.
5. Expired plans cannot publish paid Designer features or enqueue a new paid build.
6. Existing order placement, COD/UPI, cart sessions, order history and notifications still work.
7. Existing single-tenant GlowHit build and published Designer JSON remain backward compatible.

## Rollout sequence

1. Merge and device-verify the current Designer/App fixes on a stable integration branch.
2. Freeze the runtime contract and central SaaS API schema.
3. Implement Flutter tenant bootstrap/config verification behind a disabled feature flag.
4. Add server-side entitlement checks and tenant-scoped Designer/build APIs.
5. Enable multi-tenant builds only after cross-tenant isolation tests pass.
