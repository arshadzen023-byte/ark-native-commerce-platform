# Multi-tenant WordPress content contract

Each generated app is bound to one HTTPS WordPress/WooCommerce site URL and one immutable build tenant ID. The app never sends customer data to a central shared database: the selected site's WordPress instance remains authoritative for its users, catalogue, orders, pages, posts and media.

## One plugin connection

Install the unified **ARK Native Commerce Bridge** on the target site. Keep **ARK App Designer** as the only separate ARK plugin integration. Retire legacy customer API, wishlist and app-specific data connectors only after confirming their features have migrated to the unified bridge. WooCommerce itself remains required for commerce.

## Data ownership and routes

| Data | Source |
|---|---|
| Login, registration, profile | `/wp-json/ark-native/v1/auth/*` |
| Orders, details, cancellation, addresses | `/wp-json/ark-native/v1/customer/*` and `/orders/*` |
| Products and categories | WooCommerce Store API `/wp-json/wc/store/v1/*` |
| Published posts | `/wp-json/ark-native/v1/content/posts` |
| Published pages | `/wp-json/ark-native/v1/content/pages` |
| Media Library | `/wp-json/ark-native/v1/content/media` (administrator JWT + `manage_options`) |
| Designer configuration and publishing | Existing ARK Designer routes |

Content collection endpoints accept `page`, `per_page` (1–100) and `search`. Responses include `X-WP-Total` and `X-WP-TotalPages` headers. Posts/pages expose published content only. Media responses include attachment ID, URL, MIME type, media type, thumbnail and dimensions.

## Isolation and security

- Build-time `ARK_STORE_URL` pins the app to its own HTTPS WordPress origin; `ARK_TENANT_ID` namespaces local state and Designer configuration.
- Customer JWTs are signed by the site's WordPress salts and validated by the bridge. They are scoped to a WordPress user on that site.
- Media Library browsing is not public. It requires an administrator JWT and `manage_options`; a customer token cannot enumerate private library records.
- Public posts/pages expose published content only. Drafts, private posts and unpublished pages are never returned.
- Products, categories, inventory, shipping/tax settings and payment gateways are store-level WooCommerce data. Different merchants must use different WordPress/WooCommerce site URLs.
- Never put WordPress passwords, JWT signing salts, GitHub tokens or private API secrets in Flutter source, build arguments visible to customers, or app assets.
