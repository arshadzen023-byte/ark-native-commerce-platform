# ARK Tenant-scoped Plugin Runtime Contract

## Purpose
Allow store plugins to expose supported native UI capabilities to GlowHit without making each customer's app share another store's content or execute downloaded code.

## Tenant identity
- Every APK is built with immutable `ARK_TENANT_ID`, store URL and Designer owner UUID.
- Every runtime request resolves only against the configured HTTPS store URL.
- Public published configuration and plugin manifests must be keyed by the tenant / Designer identity expected by that store's WordPress plugin.
- Authenticated owner operations must verify the signed WordPress owner token and the enrolled owner UUID server-side.
- Device-side caches must use `ArkTenantScope.key()` or `ArkTenantScope.accountKey()`; never introduce an unscoped global cache key for customer, Designer, media, product, or plugin state.

## Plugin manifest schema (data only)
A plugin manifest may declare:
- stable plugin ID and version
- supported manifest/schema version
- capability identifiers from an explicit allow-list
- component type identifiers from a renderer registry
- JSON property schema and documented defaults
- page placement / ordering metadata
- REST endpoint descriptors limited to the tenant's configured WordPress origin
- compatibility range for the native runtime

A plugin may not declare arbitrary Dart source, native libraries, executable JavaScript, shell commands, custom download URLs for code, or permission escalation.

## Runtime behavior
1. Fetch the manifest from the tenant store's authenticated/validated plugin registry endpoint.
2. Validate tenant ID, schema version, plugin ID, component allow-list, property types, URL origin, and size limits.
3. Merge plugin section data with the existing published Designer JSON without destroying unknown-safe fields.
4. Render only registered native widgets already compiled into this APK.
5. Unknown or incompatible component IDs render a neutral unsupported placeholder and are not allowed to crash the page.
6. Cache manifests/config using tenant-scoped cache keys and expire stale entries safely.
7. On logout clear active account state while keeping other account namespaces intact.

## New native capabilities
A renderer added in a new Flutter commit is not executable on an already installed APK. Such a capability must be included in a newly built and signed APK. JSON-only updates can configure existing native widgets and change content/layout without an APK update. This is a deliberate platform security boundary.

## Required tests
- Two tenant manifest responses cannot cross-cache.
- Store A plugin list/config/media endpoints never resolve against Store B.
- Unknown component ID safely falls back.
- Unsupported schema version is rejected without discarding last known good config.
- Cross-origin API URL is rejected.
- Invalid or missing owner credential cannot access management endpoints.
- Existing checkout, payments, products, orders, addresses, wishlist, navigation and Designer layout regression tests remain green.
- Run `flutter analyze --no-fatal-infos --no-fatal-warnings`, `flutter test --reporter expanded`, and the release build workflow.
