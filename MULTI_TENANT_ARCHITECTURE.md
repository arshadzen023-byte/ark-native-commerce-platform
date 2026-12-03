# ARK Multi-Tenant Native App

## Tenant identity
Every Android build receives an immutable `ARK_TENANT_ID` through the existing GitHub Actions workflow. New owner workspaces use the UUID returned in the ARK Native Bridge login response. The legacy IDs `pluginstore-main` and `pluginstore.shop` remain compatibility aliases for the original GlowHit installation.

## Device storage isolation
`ArkTenantScope` namespaces app cache and settings by build tenant. Account-owned caches additionally use the WordPress JWT `sub`:
- customer session: tenant-scoped
- WooCommerce Cart-Token: tenant + customer
- saved/selected addresses: tenant + customer
- recent search and recent product history: tenant + customer
- notification-seen cursor: tenant + customer
- Designer draft, published cache and splash cache: tenant-scoped

The active customer session is removed on logout. Cart, addresses, history and notification state for other customer IDs remain under their own keys.

## Remote configuration
Public Designer config and SQL Live Slider requests include `tenant_id`. Authenticated Designer reads/writes continue to use the WordPress owner token and verify that its owner UUID matches the build tenant. WordPress must run the matching ARK App Designer 1.19.0 and ARK Native Commerce Bridge 2.3.0 plugin releases.

## Store boundary
Tenant-specific branding, Designer content, media browsing and slider records are isolated by owner. WooCommerce product catalogue, merchant gateway settings, shipping/tax settings and inventory remain WordPress-store-level data. For independent merchant data and order databases, each tenant must use its own WordPress/WooCommerce store URL in the build workflow.

## Verification
GitHub Actions on the pull request runs Flutter analysis, tests and APK build. This client-side isolation does not replace a live two-owner WordPress test (separate owner logins, media uploads, draft/publish and public config requests).
