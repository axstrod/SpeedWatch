# Release chores without anyone clicking

`tools/ops/run.sh <task> [argument] [content branch]` starts the Ops workflow on a Linux machine, waits, and prints the result. Set `REF=<branch>` to use the tools from a branch other than main.

| Task | What it does |
| --- | --- |
| `asc-status` | Version, builds, products, prices and pictures in App Store Connect (read only) |
| `asc-crashes` | TestFlight crash reports with logs (read only). Only crashes a tester chose to share are there. |
| `asc-listing docs/app-store/listing.json` | Saves the page's text, categories, age answers and reviewer notes |
| `asc-screenshots docs/app-store/screenshots` | Replaces the large iPhone pictures. Location-check them first; the repository is public. |
| `asc-year-code` | Shows (or makes once) one free year code for one person that ends without charging, in the encrypted report only |
| `asc-year-code-off` | Expires the unused codes of that batch. Redeemed ones stay valid |
| `asc-month-code`, `asc-month-code-off` | The same, for one free month |
| `asc-lifetime-codes` | Shows (or makes once) John's two free single-use Lifetime codes, in the encrypted report only |
| `asc-lifetime-codes-off` | Expires the unused codes of that batch. Redeemed ones stay valid |
| `asc-new-version 1.2` | Starts the next version, set to go on sale on approval. Sends nothing. |
| `asc-select-build 20261226.245` | Puts a build on the version being prepared |
| `asc-review-draft` | Puts the new version, and any product Apple hasn't approved, in one draft submission. Sends nothing. |
| `asc-review-submit <build>` | Sends that draft to Apple. Needs John's yes every time. With automatic release, the app goes on sale once approved. |
| `asc-us-only` | Sells the app and its four products in the United States only |
| `asc-associated-domains` | Turns on Associated Domains for the App ID, so curvecrew.com/join links open the app. Needed once, before the first build with that entitlement. |
| `asc-product-names` | Fills in the names buyers see for the plan group and Lifetime, only where they are blank. |
| `asc-plans-picture <file>` | Puts the plans page picture on every Premium product, for Apple's reviewer. |
| `asc-free-download` | Makes the app free to download. John approved this on 2026-12-26. |
| `asc-manual-release` | The app waits for a person after Apple approves it |
| `asc-auto-release` | The app goes on sale as soon as Apple approves it. John chose this for 1.0 on 2026-12-26. |
| `build-start testflight <branch>` | Starts a Codemagic build. The month has 250 free Mac minutes, and John allows at most 100 paid ones on top (pay as you go is on since 2026-12-30), so it refuses if the month would likely go past 350. `PAY_AS_YOU_GO` in `tools/ops/codemagic.py` turns that off. |
| `build-list`, `build-show <id>`, `build-cancel <id>` | Codemagic builds and minutes used |
| `site-status` | The Cloudflare Worker, its settings and domains (read only) |
| `site-app-check` | Read only: curvecrew.app's DNS records and whether it forwards to curvecrew.com |
| `site-app-redirect` | Makes curvecrew.app and www.curvecrew.app forward to the same page on curvecrew.com. Stops if either name is in use |
| `site-deploy "" <branch>` | Puts that branch's `website/` on curvecrew.com |
| `db-photo-checks` | Read only: rows in the photo feed's tables |
| `db-status` | Tables, functions and Edge Functions on Supabase (read only) |
| `db-migrate 0018_name.sql <branch>` | Runs one new migration, all or nothing |
| `db-function premium <branch>` | Deploys an Edge Function and keeps its Verify JWT setting |

## Needs John's yes each time

Submitting to Apple, releasing the app, changing prices, and database changes that can lose data. The first three have no command here. `db.py` refuses the last kind.

## Secrets (GitHub > Settings > Secrets and variables > Actions)

- Apple: `ASC_KEY_ID`, `ASC_ISSUER_ID`, `ASC_KEY_P8`
- `BUILD`: one secret holding the Codemagic, Cloudflare and Supabase keys below, one `NAME: value` per line. `withkeys.py` hands each task only the keys it needs. A separate secret with the exact name wins.
- Codemagic: `CODEMAGIC_API_TOKEN`
- Cloudflare: `CLOUDFLARE_API_TOKEN` (Workers edit only), `CLOUDFLARE_ACCOUNT_ID`
- Supabase: `SUPABASE_ACCESS_TOKEN`. The database password isn't needed.

## Private output

The repository is public, so its logs are too. `private.sh` encrypts each report with `report-cert.pem`; the matching key is in the project's private files (`CurveCrew-ops/report-key.pem`), never in the repository. `run.sh` decrypts. The workflow has no pull request trigger, so forks can't reach the secrets. Arguments are visible in the public log, so never pass anything private in one.

## What Apple only allows on its website

- The first submission with subscriptions ([Apple's note](https://developer.apple.com/documentation/appstoreconnectapi/submitting-subscriptions-and-subscription-groups-for-app-review))
- The App Privacy answers (version 4.6.1 of the API has nothing for them)
