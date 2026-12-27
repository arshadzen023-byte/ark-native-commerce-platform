# Native Ads Sliders

## WordPress installation contract
Install the separate ARK Woo Product Promo Slider plugin and update ARK Ecosystem Suite to v1.0.47. The Suite Bridge exposes the read-only `/wp-json/ark-native/v1/ads-sliders` feed. The Promo Slider remains independent and is not embedded in the Suite.

## Native Designer
Add **More → Ads Sliders** to any supported Designer page. Publish the component, then open **Designer Settings → Ads Sliders Settings**. Only pages that contain an enabled Ads Sliders component are listed. Each page may be disabled independently, use all active campaigns or a selected campaign set, and show an optional trending product row.

## Campaign rules
The global feed returns only published and enabled Promo Slider campaigns inside their WordPress-timezone schedule, with published and visible WooCommerce products. Selected campaign IDs are applied when `filter_campaigns=1`; an empty selected set returns no sponsored campaigns. Product Details uses the already-targeted `promos` in `/product-data/{id}`, preserving exact product/category eligibility from the Promo Slider plugin.

## Native options
- Campaign heading, AD label, discount, original price and product title visibility.
- Auto slide, interval, campaign card width/height, gap, inner padding and outer spacing.
- Card/badge/text/price colours and style selection.
- Trending sources: Best Selling, New Arrivals, Featured and On Sale; count is per page.

## Validation
The corresponding Suite package includes PHP lintable bridge and Designer code plus a standalone 8-check Ads Slider contract test. Verify on a test WordPress site after installing both plugins: create a published promo campaign, set schedule/category/product targeting, add an Ads Sliders component to one page, publish, refresh the app, check per-page campaign controls, then test product tap and targeted Product-page placements.
