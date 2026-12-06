# Checkout Address and Product Page UI Fix

This PR addresses the Android screenshots from 2026-12-06.

## Checkout and address flow
- The embedded address selector no longer advances the parent checkout when the nested Add New Address form returns. It keeps the selected address on the address step until the customer taps Continue.
- Continue saves the address, applies it as WooCommerce billing and shipping destination, refreshes the cart and parses shipping packages from that same store.
- If WooCommerce returns multiple shipping methods and none is selected, the customer is asked to choose one. If the store has no shipping methods, the app can still continue to Confirm details.
- A single returned shipping method is selected automatically when required.
- The Checkout toolbar no longer shows Refresh on the Address step; it shows Add new address and opens the address management page.
- The floating add-address control has been removed from the delivery illustration card.

## Product details
- The product details page has no visible AppBar.
- The status bar style is passed from the current WordPress installation's own Designer JSON, using that tenant's status-bar background and icon brightness settings.
- Existing product details, images, wishlist action handlers, add-to-cart, Buy Now, and Designer floating-action content are preserved.

## Validation
Run Flutter analyze, the full Flutter test suite, and release APK build before merging. Device testing is still required for both saved-address and new-address paths, with/without shipping rates.
