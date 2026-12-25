# EZStreet

A free local hub for any city: alerts, events, games, volunteers, free stuff, lending, fundraisers, deals, odd jobs, services, hiring and rentals. It runs in any phone browser and can be added to the home screen.

- `public/` is the app. Plain files, no build step.
- `supabase/` is the database. Every rule (pay is required, free means free, bans, trust, ages) is enforced here, so nobody can get around one from a browser.
- `dev/` and `tests/` run the same thing on your own computer.

## Live now

- Website: https://ezstreetapp.netlify.app
- Android app: https://ezstreetapp.netlify.app/ezstreet.apk
- Database: Supabase project hhabexhivaeipxtmmbpb (us-east-1). `schema.sql`, `social.sql`, `storage.sql` and the daily cleanup have been run. Do not run them again.

**To deploy a change:** push to `main`. Netlify publishes `public/` within about a minute. If anything in `android/` changed, GitHub Actions also rebuilds the Android app and commits it to `public/ezstreet.apk`.

**Still to do:** connect an email sender (step 2 below). Until then only members of the Supabase team can sign in, using the link in the email.

**Android:** the app opens the website full screen, so website changes need no reinstall. The key in `android/app/test-key.jks` is for testing only. Before publishing on Google Play, make a new secret key, keep it out of the repo, and add the new fingerprint (and the one Play gives you) to `public/.well-known/assetlinks.json`. If the address changes, update `ezHost` in `android/gradle.properties` and the Site URL in Supabase.

## Try it on your computer

Needs Node 20 or newer.

    npm install
    npm run dev

Open http://localhost:5173. Sign in with any made-up email and the code **2468**. Use **admin@example.com** to get the admin pages. The posts are samples. Delete the `.data` folder to start over. `npm test` runs the rule tests.

Never put this practice server on the internet.

## Put it online from scratch

### 1. Database (Supabase)

1. Create a project at supabase.com. Pick a Canadian region if you are starting in Barrie.
2. Open **SQL Editor**, paste in all of `supabase/schema.sql`, and run it once.
3. Do the same with `supabase/social.sql` (friends, private chat, saving, sharing), then `supabase/storage.sql`.
4. Clean up old posts every day. Turn on **pg_cron** under Database > Extensions, then run:

       select cron.schedule('hub-tidy', '15 8 * * *', 'select hub.tidy()');

### 2. Sign-in emails

People sign in with an emailed code, so this step is required. Supabase's built-in email is only for testing: it sends a couple of emails an hour, and only to your own team.

1. Get an account with an email sender (Resend, Postmark, Amazon SES or similar) and verify your domain there.
2. In Supabase, open the **Authentication** email settings and enter its SMTP details.
3. Edit both the **Confirm signup** and **Magic link** templates. Replace the link with the code:

       <p>Your EZStreet code is <b>{{ .Token }}</b></p>

   Do both. The first is sent to new people and the second to returning people.
4. Custom SMTP starts with a low hourly limit. Raise it under Authentication > Rate Limits before you launch.

### 3. Connect the app

In Supabase, open **Project Settings > API Keys**. Copy the project URL and the **publishable** key into `public/config.js`:

    window.HUB_CONFIG = { url: 'https://YOURPROJECT.supabase.co', key: 'sb_publishable_...' };

Never put a secret or service_role key in this file. Anyone can read it.

### 4. Website (Netlify)

Either drag the **public** folder onto the Netlify Drops page, or run:

    npx netlify-cli deploy --prod --dir=public

Security headers are in `public/_headers`. If you use a custom Supabase domain, add it there.

**To update later**, deploy the same folder again. People get the new version the next time they open the app.

### 5. Make yourself the admin

Sign up in the live app, then run this in the SQL Editor with your email:

    update hub.profiles set role = 'admin' where id = (select id from auth.users where email = 'you@example.com');

Open **Mine > Open admin**. Settings has switches for each section, for videos, and for opening cities. Opening the admin page also clears photos left over from deleted posts, so visit it at least weekly.

### 6. Check these on the live site before inviting anyone

- Sign up with a new email, sign out, and sign in again. Both emails must contain a code.
- Post with a photo, then remove the post.
- Join a post from a second account and send messages both ways.
- Try to post something in Free stuff with a price.

## Before you launch

- **Lawyer.** The policies in `public/legal.js` are drafts. Have them reviewed, and fill in `OWNER` with your legal name, address and privacy contact.
- **Name.** Other companies use "EZ Street" for unrelated things, and there is a live US trademark for it in building materials. Get a proper trademark check for Canada and the US before you spend money on branding.
- **Moderation.** Somebody has to read reports and appeals. The job policy says two business days, so change that if you cannot meet it.
- **Backups.** The free Supabase plan pauses after a week without use. Use a paid plan for a real launch.

## How it behaves

- Asking for money in Free stuff, in a post or in its chat: the first try is blocked with a warning, and the second bans the account and email. Admin shows exactly what was written, and a person can undo it.
- A post is hidden after enough separate reports, or after two "Asked for money" reports on a free item. The owner can appeal.
- Banned emails are stored as a scrambled code. Gmail dots and plus signs are ignored, so the simple tricks do not work. Somebody can still sign up with a completely different email.
- Birth dates are typed in, not verified with ID.
- Friends: people send a request from a name on a post, a chat or an invite link, and only accepted friends can start a private chat. Declining is not revealed. Removing a friend deletes the chat. Friend messages are deleted after a year.
- Reporting a person sends moderators their last 20 messages together. Admin > People shows them.
- Links to posts open for anyone, signed in or not.
- New chat messages show up within about 4 seconds in an open chat. There are no phone notifications yet.
- Areas come from open data and general knowledge, and may miss some. Anyone can type their own. Edit `public/areas.js` to fix a list.
