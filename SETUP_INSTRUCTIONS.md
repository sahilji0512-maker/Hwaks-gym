# HWAKS GYM — Supabase + Lovable Setup Guide

## 1. Create/connect your Supabase project
- Go to supabase.com → sign in → **New project**.
- Pick an org, name it (e.g. `hwaks-gym`), set a strong database password (save it), pick a region close to your users, click **Create new project**. Wait ~2 minutes for provisioning.
- If you're doing this from **Lovable**, Lovable has a native Supabase integration: open your Lovable project → **Settings → Integrations → Supabase → Connect**, and it can create/link the project for you instead of doing it manually on supabase.com.

## 2. Open the SQL Editor
- In the Supabase dashboard, left sidebar → **SQL Editor** → **New query**.

## 3. Paste and run the SQL
- Paste the entire contents of `supabase_schema.sql` into the editor.
- Click **Run** (or Cmd/Ctrl+Enter). It runs as one transaction — if anything fails, nothing gets created, so you'll get one clear error instead of a half-built schema.
- Verify: **Table Editor** in the sidebar should now show `trainers`, `clients`, `membership_plans`, `payments`, `notifications`, `gym_settings`. Click into any table → **Policies** tab → you should see the RLS policies listed.
- Also turn on auth providers you need: **Authentication → Providers** → enable **Email**, and enable **Phone** if you want real SMS OTP (this needs a provider like Twilio configured in that same panel — Supabase doesn't send SMS itself).

## 4. Connect your Lovable project to Supabase
- In Lovable: **Settings → Integrations → Supabase**. If not already connected from step 1, connect it now — Lovable auto-injects the project URL and anon key as environment variables for you and wires up the `supabase-js` client, so you shouldn't need to hand-write that part.
- Confirm in Lovable's project files that a Supabase client is initialized (Lovable typically generates something like `src/integrations/supabase/client.ts`).

## 5. Replace the current DEMO_TRAINER/localStorage authentication
Remove/replace in the Lovable project:
- Delete any `DEMO_TRAINER` constant and hardcoded demo credentials.
- Delete any mock `loadUsers`/`saveUsers`/`loadStoredSession`/`persistSession` functions and whatever `localStorage`/`window.storage` calls back them.
- Delete any on-screen "your OTP code is..." UI — a real SMS provider delivers it; the code should never render.
- Delete any local array of users you're matching login credentials against — auth becomes Supabase's job entirely.

## 6. Implement real trainer authentication
- **Register:** `supabase.auth.signUp({ email: `${mobile}@hwaksgym.users`, password })` (or a real email if collected) → on success, `insert` a row into `trainers` using the returned `user.id` as `user_id`, plus `trainer_name`, `gym_name`, `mobile_number`.
- **Mobile OTP (optional, for real phone verification):** `supabase.auth.signInWithOtp({ phone: '+91'+mobile })` to send, `supabase.auth.verifyOtp({ phone, token, type: 'sms' })` to confirm — requires the SMS provider from step 3.
- **Login:** `supabase.auth.signInWithPassword({ email, password })` (mobile-based login uses the synthetic email pattern above; email-based login uses the real email if the trainer supplied one).
- **Session on load:** `supabase.auth.getSession()` plus `supabase.auth.onAuthStateChange(...)` to react to login/logout automatically.
- **Logout:** `supabase.auth.signOut()`.
- **Fetching data:** query normally, e.g. `supabase.from('clients').select('*').order('created_at')` — RLS filters to the signed-in trainer automatically; you never manually filter by `trainer_id` in the query.

## 7. Make the same trainer account work on multiple phones
This falls out naturally once auth is real, with nothing extra to build:
- Because the trainer is a row in `auth.users` (not a device-local session), logging in with the same mobile number + password on a second phone authenticates against the same Supabase account.
- Because all data queries go through Supabase (not local storage), both phones read/write the same `clients`, `payments`, etc. rows — RLS scopes both sessions to the same `trainer_id`, so they see identical data.
- Supabase issues each device its own session token independently, so both phones can stay logged in simultaneously without conflicting — there's no "single device" lock unless you deliberately add one.
- Optional hardening: enable **Authentication → Settings → "Refresh token rotation"** so old tokens are invalidated on reuse — good practice for a multi-device app, but not required to make multi-device login work.

## Environment variables reference
| Variable | Where it lives | Exposed to browser? |
|---|---|---|
| `VITE_SUPABASE_URL` / `NEXT_PUBLIC_SUPABASE_URL` | Supabase → Settings → API | Yes |
| `VITE_SUPABASE_ANON_KEY` / `NEXT_PUBLIC_SUPABASE_ANON_KEY` | Supabase → Settings → API | Yes |
| `SUPABASE_SERVICE_ROLE_KEY` | Supabase → Settings → API | **No — server only** |
| `RAZORPAY_KEY_ID` | Razorpay dashboard | Yes (public key) |
| `RAZORPAY_KEY_SECRET` | Razorpay dashboard | **No — server only** |
| `WHATSAPP_PHONE_NUMBER_ID`, `WHATSAPP_ACCESS_TOKEN` | Meta Business dashboard | **No — server only** |
