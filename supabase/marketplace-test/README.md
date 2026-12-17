# Marketplace (test only)

`m001_marketplace.sql` is the server side of the marketplace test build. It is
deliberately **not** in `supabase/migrations/`, so it never runs as part of the
main app's database setup.

Run it only on the `speedwatch-test` project, after migrations 0001-0012, and
only once you want the marketplace to talk to Supabase. The test build does not
need it: it keeps the marketplace on the phone and simulates payments.

What it enforces on the server:

- Prices come from the stored listing; commission comes from `market_config`
  (5% by default). The app never sends an amount.
- `market_create_order` is idempotent per buyer and key, checks the seller can
  take payments, stops buying your own listing, and enforces booking capacity.
- Only the payment webhook (service role) can mark an order paid
  (`market_mark_paid`); retries are harmless.
- The ledger and admin log are append-only.
- Full routes are readable only by the seller and buyers with a paid order;
  sensitive routes never leave the seller.
- Unverified places can't be described as "legal"; private-land listings wait
  for an admin.
- Rate changes go through `market_set_config`, which requires a reason and
  writes the audit log.

Tested on local Postgres 16 with Supabase role stubs (seller, buyer, admin,
service role): forged orders, buyer calling the webhook function, ledger edits
and rate changes without a reason are all refused; the ledger sums to zero
after a sale and a refund.

Still to build before real money: a Stripe checkout Edge Function and a Stripe
webhook Edge Function, both holding the Stripe secret key as a Supabase secret.
