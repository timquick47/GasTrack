# GasTrack

Mobile-friendly shared family fuel ledger. Sunday–Saturday weeks, Canadian dollars, adjustable price and economy, trips, payments, balance and CSV export.

## Setup status
- Supabase project GasTrack (Canada Central), database schema applied. Database tests covered fuel calculation, shared records, balance and cross-family isolation, with test fixtures rolled back.
- Frontend `index.html` connects to Supabase using a browser-safe publishable key. No service-role key is included.
- Vercel project creation and direct deployment both returned HTTP 403. No production website has been verified.

## Deployment
Import this private GitHub repository into a new Vercel project, using the static/Other framework. Once a deployment URL exists, configure that exact HTTPS origin as Supabase Auth Site URL and permitted redirect URL before testing email confirmation. Confirm end-to-end sign-up, sign-in, family setup and cross-device synchronization. The database has already been provisioned; do not reapply the initial schema to that project.

## Family use
Create separate accounts with email and password. One member creates a family ledger and securely saves the generated private 64-character invite code. The other member signs in and joins with that code. Share it only with the intended family member: any signed-in person possessing it can join. Both members can add or delete shared entries. Refresh or reopen the app to sync. Fuel defaults are device-local; trips and payments are stored in Supabase.

The database stores a hash of the family invite, uses restricted membership tables and row-level security for entries. Family creation/join functions are intentionally callable only by authenticated users. No automatic GPS tracking or payment processing is implemented.
