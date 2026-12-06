# TeamFinder setup

TeamFinder is a static HTML/CSS/JavaScript app with a Supabase backend. The site has a browser-only demo mode until Supabase is configured.

## Connect Supabase

1. Create a Supabase project.
2. In its SQL Editor, open and run `supabase-schema.sql`.
3. From the project Connect dialog or Settings → API Keys, copy the Project URL and **publishable key** into `config.js`.
4. Never put a `service_role` or secret key in browser code.
5. In Authentication → URL Configuration, add your local preview URL and your deployed Render URL to the allowed redirect URLs. Set the production Site URL to the Render address after deployment.
6. For easy local preview, serve this folder over HTTP (for example, VS Code Live Server); opening `index.html` as a `file://` URL can prevent auth redirects from working.

The SQL creates profiles, project and event listings, unique join requests, saved opportunities, notifications, direct messages, community updates and likes, and private chat files. Row-level security controls access to member records, requests, messages, and shared files. Community photos use a separate public image bucket, so only upload photos you are comfortable sharing. If you ran an earlier version of this SQL, rerun the full updated file to add the community feed tables and policies.

## Deploy to Render

1. Push this folder to a GitHub repository.
2. In Render, choose New → Static Site and connect that GitHub repository. Use a blank build command and `.` as the publish directory.
3. Add the deployed domain to Supabase Auth's allowed redirect URLs.
4. Keep `config.js` with only the public project URL and publishable/anon key. Do not add service-role keys.

## Display preferences

- Typography scales automatically by role: large headings, readable body copy, and labels no smaller than 13px.
- Choose Coastal ink, Sea glass, Rose clay, or Midnight blue color themes.
- Choose Editorial, Clean, or Soft cards visual styles. Preferences are saved in this browser.

## Main features

- Supabase email/password sign-up and sign-in (when configured)
- Public member profiles with college, year, branch, skills, interests, availability, and portfolio
- Search and filters across projects, hackathons, competitions, research, study groups, and other opportunities
- A separate Projects and Teams directory, with each listing showing its team name
- Event date, start and end times, time zone, location, meeting link, and registration link
- Project stage, progress percentage, and next-step guidance
- Sent and received request history, accept/decline statuses, and withdrawal
- Project progress updates and next-step prompts for teammates
- A minimal community feed for project notes, optional photos, and likes (not short videos)
- Public profile viewing, team chat, and private file attachments up to 10 MB in connected accounts (2 MB in demo mode)
- Opportunity posting, saves, and one join request per member per opportunity
- Owner notifications and participant chat linked to a join request
- Browser demo mode when Supabase settings are blank

Until Supabase is configured, demo profiles, posts, saves, requests, notifications, and chat messages stay in the current browser only.
