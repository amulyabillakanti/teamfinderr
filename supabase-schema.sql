-- TeamFinder Supabase setup. Safe to run again to add the latest fields and policies.

create table if not exists public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  display_name text not null default 'TeamFinder member',
  headline text not null default '',
  college_name text not null default '',
  study_year text not null default '',
  branch text not null default '',
  location text not null default '',
  timezone text not null default '',
  skills text[] not null default '{}',
  languages text[] not null default '{}',
  interests text[] not null default '{}',
  availability text not null default 'Flexible',
  portfolio_url text not null default '',
  bio text not null default '',
  is_public boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.opportunities (
  id uuid primary key default gen_random_uuid(),
  created_by uuid not null references public.profiles(id) on delete cascade,
  type text not null check (type in ('Project','Hackathon','Coding competition','Research','Study group','Open-source project','Workshop / event','Pitch / startup challenge','Volunteer project','Design challenge')),
  title text not null check (char_length(title) between 3 and 100),
  team_name text not null default '',
  category text not null,
  description text not null check (char_length(description) between 10 and 2000),
  skills text[] not null default '{}',
  format text not null default 'Remote' check (format in ('Remote','Hybrid','In person')),
  commitment text not null default 'Flexible',
  deadline date,
  team_size text not null default '2-4 people',
  slots_open integer not null default 2 check (slots_open >= 0),
  status text not null default 'open' check (status in ('open','in_progress','full','closed')),
  location text not null default '',
  starts_on date,
  ends_on date,
  starts_at time,
  ends_at time,
  event_timezone text not null default '',
  meeting_url text not null default '',
  registration_url text not null default '',
  project_stage text not null default 'Planning',
  progress_percent integer not null default 0 check (progress_percent between 0 and 100),
  next_steps text not null default '',
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

-- Add newer opportunity fields to databases created with an earlier TeamFinder schema.
alter table public.opportunities add column if not exists team_name text not null default '';
alter table public.opportunities add column if not exists location text not null default '';
alter table public.opportunities add column if not exists starts_on date;
alter table public.opportunities add column if not exists ends_on date;
alter table public.opportunities add column if not exists starts_at time;
alter table public.opportunities add column if not exists ends_at time;
alter table public.opportunities add column if not exists event_timezone text not null default '';
alter table public.opportunities add column if not exists meeting_url text not null default '';
alter table public.opportunities add column if not exists registration_url text not null default '';
alter table public.opportunities add column if not exists project_stage text not null default 'Planning';
alter table public.opportunities add column if not exists progress_percent integer not null default 0;
alter table public.opportunities add column if not exists next_steps text not null default '';
alter table public.opportunities drop constraint if exists opportunities_progress_percent_check;
alter table public.opportunities add constraint opportunities_progress_percent_check check (progress_percent between 0 and 100);

create table if not exists public.join_requests (
  id uuid primary key default gen_random_uuid(),
  opportunity_id uuid not null references public.opportunities(id) on delete cascade,
  requester_id uuid not null references public.profiles(id) on delete cascade,
  message text not null default '',
  status text not null default 'pending' check (status in ('pending','accepted','declined','withdrawn')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint join_requests_once_per_user unique (opportunity_id, requester_id)
);

create table if not exists public.saved_opportunities (
  user_id uuid not null references public.profiles(id) on delete cascade,
  opportunity_id uuid not null references public.opportunities(id) on delete cascade,
  saved_at timestamptz not null default now(),
  primary key (user_id, opportunity_id)
);

create table if not exists public.notifications (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles(id) on delete cascade,
  kind text not null,
  title text not null,
  body text not null default '',
  related_opportunity_id uuid references public.opportunities(id) on delete set null,
  created_at timestamptz not null default now(),
  read_at timestamptz
);

create table if not exists public.direct_messages (
  id uuid primary key default gen_random_uuid(),
  opportunity_id uuid not null references public.opportunities(id) on delete cascade,
  sender_id uuid not null references public.profiles(id) on delete cascade,
  recipient_id uuid not null references public.profiles(id) on delete cascade,
  body text not null default '',
  attachment_path text,
  attachment_name text,
  attachment_type text,
  created_at timestamptz not null default now(),
  constraint direct_messages_distinct_people check (sender_id <> recipient_id)
);

alter table public.direct_messages add column if not exists attachment_path text;
alter table public.direct_messages add column if not exists attachment_name text;
alter table public.direct_messages add column if not exists attachment_type text;
alter table public.direct_messages drop constraint if exists direct_messages_body_check;
alter table public.direct_messages drop constraint if exists direct_messages_content_check;
alter table public.direct_messages add constraint direct_messages_content_check
  check ((char_length(body) between 1 and 2000) or attachment_path is not null);

create index if not exists opportunities_status_created_idx on public.opportunities(status, created_at desc);
create index if not exists opportunities_creator_idx on public.opportunities(created_by);
create index if not exists join_requests_requester_idx on public.join_requests(requester_id, created_at desc);
create index if not exists notifications_user_created_idx on public.notifications(user_id, created_at desc);
create index if not exists direct_messages_thread_idx on public.direct_messages(opportunity_id, created_at desc);
create index if not exists direct_messages_participants_idx on public.direct_messages(sender_id, recipient_id, opportunity_id);

-- Profile row created automatically when a user signs up.
create or replace function public.handle_new_teamfinder_user()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  insert into public.profiles (id, display_name)
  values (new.id, coalesce(nullif(new.raw_user_meta_data->>'full_name',''), split_part(new.email,'@',1), 'TeamFinder member'))
  on conflict (id) do nothing;
  return new;
end;
$$;
drop trigger if exists on_teamfinder_user_created on auth.users;
create trigger on_teamfinder_user_created after insert on auth.users
for each row execute procedure public.handle_new_teamfinder_user();

-- Notify the opportunity owner when a member requests to join.
create or replace function public.notify_teamfinder_join_request()
returns trigger language plpgsql security definer set search_path = '' as $$
declare owner_id uuid; opportunity_title text;
begin
  select o.created_by, o.title into owner_id, opportunity_title from public.opportunities o where o.id = new.opportunity_id;
  if owner_id is not null and owner_id <> new.requester_id then
    insert into public.notifications(user_id,kind,title,body,related_opportunity_id)
    values(owner_id,'join_request','New team-up request','Someone requested to join ' || opportunity_title || '.',new.opportunity_id);
  end if;
  return new;
end;
$$;
drop trigger if exists on_teamfinder_join_request on public.join_requests;
create trigger on_teamfinder_join_request after insert on public.join_requests
for each row execute procedure public.notify_teamfinder_join_request();

-- Notify the recipient when a chat message arrives.
create or replace function public.notify_teamfinder_message()
returns trigger language plpgsql security definer set search_path = '' as $$
declare opportunity_title text;
begin
  select title into opportunity_title from public.opportunities where id = new.opportunity_id;
  insert into public.notifications(user_id,kind,title,body,related_opportunity_id)
  values(new.recipient_id,'message','New message','You have a new message about ' || coalesce(opportunity_title,'a TeamFinder opportunity') || '.',new.opportunity_id);
  return new;
end;
$$;
drop trigger if exists on_teamfinder_message on public.direct_messages;
create trigger on_teamfinder_message after insert on public.direct_messages
for each row execute procedure public.notify_teamfinder_message();

create or replace function public.notify_teamfinder_request_status()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if old.status is distinct from new.status and new.status in ('accepted','declined') then
    insert into public.notifications(user_id,kind,title,body,related_opportunity_id)
    values(new.requester_id,'request_' || new.status,
      case when new.status = 'accepted' then 'Your request was accepted' else 'Your request was declined' end,
      'The organizer responded to your team-up request.',new.opportunity_id);
  end if;
  return new;
end;
$$;
drop trigger if exists on_teamfinder_request_status on public.join_requests;
create trigger on_teamfinder_request_status after update of status on public.join_requests
for each row execute procedure public.notify_teamfinder_request_status();

create or replace function public.notify_teamfinder_request_withdrawn()
returns trigger language plpgsql security definer set search_path = '' as $$
declare owner_id uuid; opportunity_title text;
begin
  if old.status is distinct from new.status and new.status = 'withdrawn' then
    select created_by, title into owner_id, opportunity_title from public.opportunities where id = new.opportunity_id;
    if owner_id is not null then
      insert into public.notifications(user_id,kind,title,body,related_opportunity_id)
      values(owner_id,'request_withdrawn','A member withdrew a request','A member withdrew their request for ' || opportunity_title || '.',new.opportunity_id);
    end if;
  end if;
  return new;
end;
$$;
drop trigger if exists on_teamfinder_request_withdrawn on public.join_requests;
create trigger on_teamfinder_request_withdrawn after update of status on public.join_requests
for each row execute procedure public.notify_teamfinder_request_withdrawn();

create or replace function public.notify_teamfinder_request_reopened()
returns trigger language plpgsql security definer set search_path = '' as $$
declare owner_id uuid; opportunity_title text;
begin
  if old.status = 'withdrawn' and new.status = 'pending' then
    select created_by, title into owner_id, opportunity_title from public.opportunities where id = new.opportunity_id;
    if owner_id is not null then
      insert into public.notifications(user_id,kind,title,body,related_opportunity_id)
      values(owner_id,'join_request','A member renewed a request','A member renewed their request for ' || opportunity_title || '.',new.opportunity_id);
    end if;
  end if;
  return new;
end;
$$;
drop trigger if exists on_teamfinder_request_reopened on public.join_requests;
create trigger on_teamfinder_request_reopened after update of status on public.join_requests
for each row execute procedure public.notify_teamfinder_request_reopened();

-- Helper is created BEFORE the opportunities policy that calls it.
create or replace function public.teamfinder_is_requester_for_opportunity(target_opportunity uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from public.join_requests r
    where r.opportunity_id = target_opportunity and r.requester_id = (select auth.uid())
  )
$$;
revoke all on function public.teamfinder_is_requester_for_opportunity(uuid) from public, anon;
grant execute on function public.teamfinder_is_requester_for_opportunity(uuid) to authenticated;

-- Guard request status transitions and prevent changing the participants or listing.
create or replace function public.guard_teamfinder_request_updates()
returns trigger language plpgsql set search_path = '' as $$
declare owner_id uuid;
begin
  if new.opportunity_id is distinct from old.opportunity_id or new.requester_id is distinct from old.requester_id then
    raise exception 'Request participants and opportunity cannot be changed.';
  end if;
  select created_by into owner_id from public.opportunities where id = old.opportunity_id;
  if (select auth.uid()) = old.requester_id then
    if not ((old.status in ('pending','accepted') and new.status = 'withdrawn') or (old.status = 'withdrawn' and new.status = 'pending')) then
      raise exception 'Requesters can only withdraw or reopen their own request.';
    end if;
  elsif (select auth.uid()) = owner_id then
    if old.status <> 'pending' or new.status not in ('accepted','declined') then
      raise exception 'Organizers can only accept or decline pending requests.';
    end if;
  else
    raise exception 'Only a request participant can update this request.';
  end if;
  return new;
end;
$$;
drop trigger if exists guard_teamfinder_request_updates on public.join_requests;
create trigger guard_teamfinder_request_updates before update on public.join_requests
for each row execute procedure public.guard_teamfinder_request_updates();

-- Enable row-level security and grant the browser only required table operations.
alter table public.profiles enable row level security;
alter table public.opportunities enable row level security;
alter table public.join_requests enable row level security;
alter table public.saved_opportunities enable row level security;
alter table public.notifications enable row level security;
alter table public.direct_messages enable row level security;
revoke all on public.profiles, public.opportunities, public.join_requests, public.saved_opportunities, public.notifications, public.direct_messages from anon, authenticated;
grant select, insert, update on public.profiles to authenticated;
grant select, insert, update, delete on public.opportunities to authenticated;
grant select, insert, update, delete on public.join_requests to authenticated;
grant select, insert, delete on public.saved_opportunities to authenticated;
grant select, update on public.notifications to authenticated;
grant select, insert on public.direct_messages to authenticated;

-- Profiles: members see public profiles and always see their own.
drop policy if exists "profiles_select_visible" on public.profiles;
create policy "profiles_select_visible" on public.profiles for select to authenticated using (is_public or id = (select auth.uid()));
drop policy if exists "profiles_insert_self" on public.profiles;
create policy "profiles_insert_self" on public.profiles for insert to authenticated with check (id = (select auth.uid()));
drop policy if exists "profiles_update_self" on public.profiles;
create policy "profiles_update_self" on public.profiles for update to authenticated using (id = (select auth.uid())) with check (id = (select auth.uid()));

-- This policy comes after teamfinder_is_requester_for_opportunity() above.
drop policy if exists "opportunities_read_open_or_owned" on public.opportunities;
create policy "opportunities_read_open_or_owned" on public.opportunities for select to authenticated using (
  status = 'open' or created_by = (select auth.uid()) or public.teamfinder_is_requester_for_opportunity(id)
);
drop policy if exists "opportunities_insert_self" on public.opportunities;
create policy "opportunities_insert_self" on public.opportunities for insert to authenticated with check (created_by = (select auth.uid()));
drop policy if exists "opportunities_update_owner" on public.opportunities;
create policy "opportunities_update_owner" on public.opportunities for update to authenticated using (created_by = (select auth.uid())) with check (created_by = (select auth.uid()));
drop policy if exists "opportunities_delete_owner" on public.opportunities;
create policy "opportunities_delete_owner" on public.opportunities for delete to authenticated using (created_by = (select auth.uid()));

-- Requester and organizer can read requests; only requester creates; owner responds.
drop policy if exists "requests_read_participants" on public.join_requests;
create policy "requests_read_participants" on public.join_requests for select to authenticated using (
  requester_id = (select auth.uid()) or exists (
    select 1 from public.opportunities o where o.id = opportunity_id and o.created_by = (select auth.uid())
  )
);
drop policy if exists "requests_insert_self" on public.join_requests;
create policy "requests_insert_self" on public.join_requests for insert to authenticated with check (
  requester_id = (select auth.uid()) and exists (
    select 1 from public.opportunities o where o.id = opportunity_id and o.created_by <> (select auth.uid()) and o.status = 'open'
  )
);
drop policy if exists "requests_update_owner" on public.join_requests;
create policy "requests_update_owner" on public.join_requests for update to authenticated
using (exists (select 1 from public.opportunities o where o.id = opportunity_id and o.created_by = (select auth.uid())))
with check (exists (select 1 from public.opportunities o where o.id = opportunity_id and o.created_by = (select auth.uid())));
drop policy if exists "requester_withdraw_or_reopen" on public.join_requests;
create policy "requester_withdraw_or_reopen" on public.join_requests for update to authenticated
using (requester_id = (select auth.uid()))
with check (requester_id = (select auth.uid()) and status in ('pending','withdrawn'));
drop policy if exists "requests_delete_requester" on public.join_requests;
create policy "requests_delete_requester" on public.join_requests for delete to authenticated using (requester_id = (select auth.uid()));

-- Saved opportunities and notifications are private to each member.
drop policy if exists "saved_select_self" on public.saved_opportunities;
create policy "saved_select_self" on public.saved_opportunities for select to authenticated using (user_id = (select auth.uid()));
drop policy if exists "saved_insert_self" on public.saved_opportunities;
create policy "saved_insert_self" on public.saved_opportunities for insert to authenticated with check (user_id = (select auth.uid()));
drop policy if exists "saved_delete_self" on public.saved_opportunities;
create policy "saved_delete_self" on public.saved_opportunities for delete to authenticated using (user_id = (select auth.uid()));
drop policy if exists "notifications_select_self" on public.notifications;
create policy "notifications_select_self" on public.notifications for select to authenticated using (user_id = (select auth.uid()));
drop policy if exists "notifications_update_self" on public.notifications;
create policy "notifications_update_self" on public.notifications for update to authenticated using (user_id = (select auth.uid())) with check (user_id = (select auth.uid()));

-- Only message participants can read messages; sends require an active project request.
drop policy if exists "messages_read_participants" on public.direct_messages;
create policy "messages_read_participants" on public.direct_messages for select to authenticated using (sender_id = (select auth.uid()) or recipient_id = (select auth.uid()));
drop policy if exists "messages_insert_related_members" on public.direct_messages;
create policy "messages_insert_related_members" on public.direct_messages for insert to authenticated with check (
  sender_id = (select auth.uid()) and exists (
    select 1 from public.opportunities o join public.join_requests r on r.opportunity_id = o.id
    where o.id = public.direct_messages.opportunity_id and r.status in ('pending','accepted')
      and ((o.created_by = (select auth.uid()) and r.requester_id = recipient_id)
        or (r.requester_id = (select auth.uid()) and o.created_by = recipient_id))
  )
);

-- Private file bucket: access is limited to the two people in each conversation.
insert into storage.buckets (id, name, public, file_size_limit)
values ('teamfinder-files','teamfinder-files',false,10485760)
on conflict (id) do update set public = false, file_size_limit = 10485760;
drop policy if exists "teamfinder_files_read_conversation" on storage.objects;
create policy "teamfinder_files_read_conversation" on storage.objects for select to authenticated using (
  bucket_id = 'teamfinder-files' and exists (
    select 1 from public.join_requests r join public.opportunities o on o.id = r.opportunity_id
    where o.id = (storage.foldername(name))[1]::uuid and r.status in ('pending','accepted')
      and (((storage.foldername(name))[2] = o.created_by::text and (storage.foldername(name))[3] = r.requester_id::text)
        or ((storage.foldername(name))[2] = r.requester_id::text and (storage.foldername(name))[3] = o.created_by::text))
      and ((storage.foldername(name))[2] = (select auth.uid())::text or (storage.foldername(name))[3] = (select auth.uid())::text)
  )
);
drop policy if exists "teamfinder_files_upload_conversation" on storage.objects;
create policy "teamfinder_files_upload_conversation" on storage.objects for insert to authenticated with check (
  bucket_id = 'teamfinder-files' and (storage.foldername(name))[2] = (select auth.uid())::text and exists (
    select 1 from public.join_requests r join public.opportunities o on o.id = r.opportunity_id
    where o.id = (storage.foldername(name))[1]::uuid and r.status in ('pending','accepted')
      and (((select auth.uid()) = o.created_by and (storage.foldername(name))[3] = r.requester_id::text)
        or ((select auth.uid()) = r.requester_id and (storage.foldername(name))[3] = o.created_by::text))
  )
);
/* TeamFinder Orchard redesign: warm paper, forest ink, restrained botanical accents. */
:root{--paper:#f8f4eb;--white:#fffdf8;--ink:#29321f;--muted:#6b7064;--accent:#596b3d;--accent-rgb:89,107,61;--accent-soft:#a5ad7d;--accent-dark:#40502f;--lavender:#eee8db;--line:#e3dccd;--night:#29321f;--shadow:0 18px 48px rgba(41,50,31,.08)}
html[data-theme="orchard"]{--paper:#f8f4eb;--white:#fffdf8;--ink:#29321f;--muted:#6b7064;--accent:#596b3d;--accent-rgb:89,107,61;--accent-soft:#a5ad7d;--accent-dark:#40502f;--lavender:#eee8db;--line:#e3dccd;--night:#29321f}
html{scroll-behavior:smooth}body{background:var(--paper);color:var(--ink);font-family:"DM Sans",Arial,sans-serif;font-size:calc(15px * var(--text-scale,1));line-height:1.58}html[data-text-size="large"]{--text-scale:1.1}h1,h2,h3{letter-spacing:-.035em}.site-header{height:72px;background:var(--night);border-color:rgba(255,253,248,.13)}.site-header .brand,.site-header .main-nav a,.site-header .text-button{color:#fffdf8}.site-header .brand-mark{border-color:#aeb993;color:#f3e8cf}.site-header .brand-dot{color:#dfb38b}.site-header .button-blue{background:#f4e8d5;color:var(--ink);box-shadow:none}.main-nav a:hover,.site-header .text-button:hover{color:#dfb38b}
.hero{min-height:650px;background:#27321f;overflow:hidden}.campus-art{background:radial-gradient(ellipse at 78% 26%,rgba(221,179,141,.34),transparent 31%),radial-gradient(ellipse at 78% 82%,rgba(137,151,96,.36),transparent 39%),linear-gradient(115deg,#29321f,#52603e 65%,#91916c)}.campus-building,.campus-tower,.art-grid{display:none!important}.campus-art::before{content:"";position:absolute;width:42vw;height:42vw;max-width:600px;max-height:600px;right:8%;top:5%;border:1px solid rgba(255,253,248,.18);border-radius:50%;box-shadow:0 0 0 42px rgba(255,253,248,.035),0 0 0 90px rgba(255,253,248,.025);animation:orchard-drift 18s ease-in-out infinite alternate}.campus-ground{background:linear-gradient(0deg,rgba(20,29,17,.35),transparent);height:24%}.hero-shade{background:linear-gradient(90deg,rgba(35,44,27,.91),rgba(35,44,27,.69) 48%,rgba(35,44,27,.1))}.hero-content{padding-top:110px;padding-bottom:85px}.hero h1{font-size:clamp(48px,6.2vw,82px);line-height:1.04;max-width:780px}.hero h1 span{color:#e4c7a7;font-family:Georgia,"Times New Roman",serif;font-weight:400}.hero-copy{font-size:18px;max-width:560px}.hero-quote{transition:opacity .25s,transform .25s}.hero-quote.quote-changing{opacity:.15;transform:translateY(5px)}.hero-visual{filter:saturate(.78);transform:scale(.94);transform-origin:center right}.hero-actions .button-blue{background:#f3e7d3;color:var(--ink)}.hero-actions .button-glass{border-color:rgba(255,253,248,.6);color:#fffdf8;background:rgba(255,253,248,.08)}.hero-proof{margin-top:26px}.hero-feature{background:#fffdf2;color:var(--ink);border-color:rgba(41,50,31,.1);box-shadow:0 20px 55px rgba(20,29,17,.18)}.hero-feature p,.hero-feature strong{color:var(--ink)}
.brand,.button,.side-link,.project-card,.feature-card,.bottom-card,.notification-item,.community-update{transition:background-color .2s,border-color .2s,box-shadow .2s,transform .2s}.button-blue,.topbar-create{background:var(--accent);box-shadow:0 8px 22px rgba(65,82,46,.15)}.button-blue:hover,.topbar-create:hover{background:var(--accent-dark);transform:translateY(-1px)}.button-outline{border-color:#c9c4b4;color:var(--ink)}.button-outline:hover{border-color:var(--accent);color:var(--accent)}.site-header .button-small{border-radius:7px}.side-link.active{background:#e9e8d9;color:var(--accent-dark);box-shadow:inset 3px 0 var(--accent)}.side-link:hover{background:#efeddf}.app-sidebar{background:#f4efe4;border-color:var(--line)}.app-topbar{background:rgba(255,253,248,.92);border-color:var(--line)}.dashboard-welcome,.feature-page-header{margin-bottom:30px}.dashboard-stats{border-color:var(--line);background:#fffdf8;border-radius:12px}.dashboard-projects{margin-top:34px}.project-card,.feature-card,.bottom-card{background:#fffdf8;border-color:var(--line);border-radius:12px;box-shadow:0 6px 22px rgba(41,50,31,.035)}.project-card:hover,.community-update:hover{border-color:#c8c2ad;box-shadow:0 15px 35px rgba(41,50,31,.08);transform:translateY(-2px)}.skill-tag,.project-type{background:#f0eddf;color:#56643e}.search-box:focus-within,.form-field input:focus,.form-field select:focus,.form-field textarea:focus{border-color:#8f9b70;box-shadow:0 0 0 3px rgba(89,107,61,.1)}.display-settings-panel,.modal,.notification-item{background:#fffdf8;border-color:var(--line)}.theme-static{display:flex;align-items:center;gap:8px;color:var(--ink);font-size:12px}.theme-swatch{width:15px;height:15px;border-radius:50%;background:linear-gradient(135deg,#29321f 0 48%,#596b3d 49% 72%,#d39a78 73%)}.site-footer,.app-footer{background:var(--night);color:#f8f4eb}.site-footer .brand,.site-footer .footer-links a,.site-footer .footer-links button{color:#f8f4eb}
.hero-feature,.maker-card{animation:orchard-float 7s ease-in-out infinite}.maker-card:nth-child(2){animation-delay:-2.2s}.maker-card:nth-child(3){animation-delay:-4.4s}@keyframes orchard-float{0%,100%{transform:translateY(0)}50%{transform:translateY(-8px)}}@keyframes orchard-drift{from{transform:scale(.96) translateY(0)}to{transform:scale(1.04) translateY(-12px)}}
.feature-page{max-width:1080px;margin:0 auto;padding:38px clamp(22px,5vw,64px) 70px}.feature-page-header{display:flex;justify-content:space-between;align-items:center;gap:20px}.feature-page-header h2{font-size:clamp(32px,4vw,46px);margin:6px 0}.feature-page-header p{color:var(--muted);margin:4px 0 0}.updates-count,.composer-label,.conversation-label{font-size:10px;letter-spacing:.14em;color:var(--muted);font-weight:700}.updates-feed-layout{max-width:720px;margin:0 auto}.update-composer{padding:23px;background:#fffdf8;border:1px solid var(--line);border-radius:14px;box-shadow:0 7px 25px rgba(41,50,31,.04)}.composer-top,.update-card-header{display:flex;align-items:center;gap:12px;margin-bottom:16px}.composer-top strong,.update-card-header strong{font-size:14px}.composer-label{margin-left:auto}.update-composer textarea{min-height:100px;background:#fbf9f2;border-color:var(--line);font-size:15px}.composer-bottom{display:flex;align-items:center;gap:12px;flex-wrap:wrap}.composer-bottom small{margin-right:auto;color:var(--muted)}.image-attach-button,.chat-file-button{cursor:pointer;color:var(--accent);font-weight:700;font-size:13px}.public-note{font-size:11px;color:var(--muted);margin:15px 0 0}.updates-sort{display:flex;justify-content:space-between;align-items:center;margin:28px 4px 12px;font-size:13px}.updates-sort span{color:var(--muted);font-size:12px}.community-updates{display:grid;gap:13px}.community-update{padding:20px 22px;background:#fffdf8;border:1px solid var(--line);border-radius:13px}.update-card-header{margin-bottom:11px}.update-card-header>span:nth-child(2){display:grid}.update-card-header small{font-size:11px;color:var(--muted)}.update-leaf{margin-left:auto;color:var(--accent);font-size:20px}.update-body{margin:0 0 14px;line-height:1.7;overflow-wrap:anywhere}.update-photo{width:100%;max-height:420px;object-fit:cover;border-radius:9px;margin:4px 0 12px}.update-card-footer{display:flex;justify-content:space-between;align-items:center;padding-top:12px;border-top:1px solid var(--line);color:var(--muted);font-size:11px}.update-like{border:0;background:transparent;color:var(--ink);font-weight:700}.update-like.liked{color:#b35f4b}.updates-empty{padding:42px 20px;text-align:center;background:#fffdf8;border:1px dashed #d8d0bd;border-radius:12px;color:var(--muted)}.updates-empty>span{font-size:25px;color:var(--accent)}.updates-empty strong{display:block;color:var(--ink);margin-top:8px}.updates-empty p{margin:5px 0 0}.skill-suggestions{display:flex;flex-wrap:wrap;gap:7px;margin-top:10px}.skill-suggestions button{padding:6px 10px;border:1px solid var(--line);border-radius:20px;background:#fbf9f2;color:var(--muted);font-size:12px}.skill-suggestions button:hover,.skill-suggestions button.selected{background:#e9ecdf;color:var(--accent-dark);border-color:#b6bea0}.chat-layout{overflow:hidden;border-radius:14px;min-height:560px}.conversation-list{background:#faf8f1}.inbox-heading{display:flex;align-items:center;justify-content:space-between}.inbox-heading h3{margin:1px 0 12px;font-size:21px}.chat-search{height:40px;display:flex;align-items:center;gap:8px;padding:0 11px;margin:6px 0 14px;border:1px solid var(--line);border-radius:8px;background:#fffdf8;color:var(--muted)}.chat-search input{min-width:0;width:100%;border:0;outline:0;background:transparent;color:var(--ink);font:inherit;font-size:13px}.conversation[hidden]{display:none}.conversation.active{background:#e9ecdf}.conversation:hover{background:#f0eddf}.chat-header{background:#fffdf8;border-color:var(--line)}.chat-messages{background:#fffdf8}.message-bubble{border-radius:14px 14px 14px 4px;background:#f1eee3}.message-row.mine .message-bubble{background:#e8ecde;border-radius:14px 14px 4px 14px}.chat-compose{background:#fffdf8;border-color:var(--line)}.chat-compose input[type=text]{border-color:var(--line);border-radius:8px}.profile-avatar,.conversation-avatar,.profile-large-avatar{background:#e8ecde;color:var(--accent-dark)}.form-field{font-size:14px}.form-field input,.form-field select,.form-field textarea{font-size:14px}.form-field small{font-size:12px}.modal-backdrop{backdrop-filter:blur(8px)}.auth-modal h2 span,.modal h2 span{color:var(--accent);font-family:Georgia,"Times New Roman",serif;font-weight:400}.modal .button-blue{background:var(--accent)}
+@media(max-width:760px){.site-header{height:64px}.hero{min-height:610px}.hero-content{padding-top:76px;padding-bottom:70px}.hero h1{font-size:clamp(42px,12vw,64px)}.hero-visual{opacity:.42;right:-18%;top:8%}.feature-page{padding-top:27px}.feature-page-header{align-items:flex-start}.update-composer{padding:17px}.chat-layout{display:block;min-height:0}.conversation-list{max-height:250px;overflow-y:auto}.chat-window{min-height:420px}.composer-label{display:none}}
+@media(prefers-reduced-motion:reduce){*,*::before,*::after{scroll-behavior:auto!important;animation-duration:.01ms!important;animation-iteration-count:1!important;transition-duration:.01ms!important}}
+'@ | Add-Content -Path style.css -Encoding utf8

@'

-- Lightweight community updates (project notes and progress, with likes).
create table if not exists public.community_updates (
  id uuid primary key default gen_random_uuid(),
  author_id uuid not null references public.profiles(id) on delete cascade,
  author_name text not null default 'TeamFinder member',
  content text not null check (char_length(content) between 1 and 500),
  image_url text not null default '',
  created_at timestamptz not null default now()
);
create index if not exists community_updates_recent_idx on public.community_updates(created_at desc);
create table if not exists public.community_update_likes (
  update_id uuid not null references public.community_updates(id) on delete cascade,
  user_id uuid not null references public.profiles(id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (update_id,user_id)
);
alter table public.community_updates enable row level security;
alter table public.community_update_likes enable row level security;
drop policy if exists "community_updates_read_members" on public.community_updates;
create policy "community_updates_read_members" on public.community_updates for select to authenticated using (true);
drop policy if exists "community_updates_create_own" on public.community_updates;
create policy "community_updates_create_own" on public.community_updates for insert to authenticated with check (author_id = (select auth.uid()));
drop policy if exists "community_updates_delete_own" on public.community_updates;
create policy "community_updates_delete_own" on public.community_updates for delete to authenticated using (author_id = (select auth.uid()));
drop policy if exists "community_update_likes_read_members" on public.community_update_likes;
create policy "community_update_likes_read_members" on public.community_update_likes for select to authenticated using (true);
drop policy if exists "community_update_likes_create_own" on public.community_update_likes;
create policy "community_update_likes_create_own" on public.community_update_likes for insert to authenticated with check (user_id = (select auth.uid()));
drop policy if exists "community_update_likes_delete_own" on public.community_update_likes;
create policy "community_update_likes_delete_own" on public.community_update_likes for delete to authenticated using (user_id = (select auth.uid()));
grant select,insert,delete on public.community_updates to authenticated;
grant select,insert,delete on public.community_update_likes to authenticated;
insert into storage.buckets (id,name,public,file_size_limit,allowed_mime_types)
values ('teamfinder-updates','teamfinder-updates',true,5242880,array['image/jpeg','image/png','image/webp'])
on conflict (id) do update set public=true,file_size_limit=5242880,allowed_mime_types=array['image/jpeg','image/png','image/webp'];
drop policy if exists "teamfinder_update_photos_read" on storage.objects;
create policy "teamfinder_update_photos_read" on storage.objects for select using (bucket_id='teamfinder-updates');
drop policy if exists "teamfinder_update_photos_upload_own" on storage.objects;
create policy "teamfinder_update_photos_upload_own" on storage.objects for insert to authenticated with check (bucket_id='teamfinder-updates' and (storage.foldername(name))[1]=(select auth.uid())::text);
drop policy if exists "teamfinder_update_photos_delete_own" on storage.objects;
create policy "teamfinder_update_photos_delete_own" on storage.objects for delete to authenticated using (bucket_id='teamfinder-updates' and (storage.foldername(name))[1]=(select auth.uid())::text);
