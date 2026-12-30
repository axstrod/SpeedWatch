# CurveCrew Premium: how it's wired

| Plan | Product ID | Type | US price |
|---|---|---|---|
| Weekly | `com.axstrod.CurveCrew.premium.weekly` | auto-renewable, 1 week | $2.99 |
| Monthly | `com.axstrod.CurveCrew.premium.monthly` | auto-renewable, 1 month | $4.99 |
| Yearly | `com.axstrod.CurveCrew.premium.annual` | auto-renewable, 1 year | $49.99 |
| Lifetime | `com.axstrod.CurveCrew.premium.lifetime` | non-consumable | $99.99 |

All subscriptions are in one group, "CurveCrew Premium", at the same level.

- App: `SpeedWatch/Premium/`. StoreKit decides; there is no local flag. Entry points use `PremiumGate(.feature)`.
- Debug builds started with `-SW…` arguments have Premium on; `-SWPremium NO` shows the free version.
- Server: migration `0016_premium.sql`, Edge Functions `premium` (Verify JWT off) and `road-finder` (Premium only, 60 AI answers per purchase in 30 days; no handle needed since `0018_premium_no_handle.sql`).
- App Store Server Notifications V2, production and sandbox: `https://fmfqddazhjuqrdtvhekk.supabase.co/functions/v1/premium`
- TestFlight purchases are free and renew fast. Sideloaded copies (com.axstrod.SpeedWatch) can't buy, so they get the free version.
- Roads by mood: free users get the same five roads per mood as curvecrew.com (`bayarea.preview.json`, keep it equal to the website's list); all roads, sorting, areas and "Best roads for this car" are Premium (`PremiumGate(.moods)`).
- Testing the free version with a test purchase: the plans page has "Show the free version" when the purchase came from Apple's sandbox (TestFlight, App Review). It only turns Premium off; Restore purchases or reopening the app brings it back. App Store customers never see it, and the review notes describe it.
