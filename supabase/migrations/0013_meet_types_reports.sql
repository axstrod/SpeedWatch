-- SpeedWatch backend, migration 0013: meet types, Bay Area venues, and
-- Waze-style "Police ahead" / "Cyclist ahead" reports from the Drive map.
-- Paste into Supabase > SQL Editor > New query, Run once. Safe to re-run.
--
-- 1. Meets get types (meet, coffee, drift, track, autocross, drags, show), an
--    address, an organizer link and their usual times, and 20 legal venues
--    around the Bay Area are added or refreshed. Check-ins work the same way.
-- 2. The car-show calendar accepts drift, autocross and drag-strip events.
-- 3. Map reports: police pins last 30 minutes, cyclist pins 45, and each
--    "still there" adds 30 minutes (police max 3 hours after the report).
--    One report of the same kind per person per 5 minutes; 30 a day.

alter table public.meets add column if not exists kinds text[] not null default '{meet}';
alter table public.meets add column if not exists address text;
alter table public.meets add column if not exists url text check (url is null or url like 'https://%');
alter table public.meets add column if not exists times jsonb not null default '[]';

insert into public.meets (id, name, place, schedule, note, lat, lng, radius_m, scenes, kinds, address, url, times) values
  ('santana-row', 'Santana Row', 'San José', 'Sat mornings', 'The big urban meet. Gets moved and shut down, so status matters most here.', 37.3209, -121.9478, 500, '{exotics,euro,jdm}', '{meet}', 'Santana Row, San Jose, CA', null, '[{"weekday":7,"start":"08:00","end":"11:00"}]'::jsonb),
  ('eastridge', 'Eastridge Lot', 'San José', 'Fri/Sat nights', 'Night lot meet. If it turns into a takeover, leave: that''s how people get hurt and lots get closed.', 37.32636, -121.81467, 600, '{jdm,muscle,trucks}', '{meet}', 'Eastridge Center, San Jose, CA', null, '[{"weekday":6,"start":"20:00","end":"23:30"},{"weekday":7,"start":"20:00","end":"23:30"}]'::jsonb),
  ('alices', 'Alice''s Restaurant', 'Skyline at 84, Woodside', 'Weekend mornings', 'Historic bike and car meet. Private lot, buy something.', 37.38669, -122.2654, 300, '{bikes,euro,canyon}', '{coffee}', '17288 Skyline Blvd, Woodside, CA', null, '[{"weekday":7,"start":"08:00","end":"12:00"},{"weekday":1,"start":"08:00","end":"12:00"}]'::jsonb),
  ('nations-ssf', 'Chelu Summer Nights', 'South San Francisco', 'Fridays 6–10 PM, summer', 'Hosted by Chelu Bay Area Car Club in the Nation''s Giant Hamburgers lot.', 37.65359, -122.43296, 250, '{jdm,muscle,classics}', '{meet}', '925 El Camino Real, South San Francisco, CA', 'https://bayareamotorevents.com/', '[{"weekday":6,"start":"18:00","end":"22:00","months":[5,6,7,8,9]}]'::jsonb),
  ('cc-sj', 'Cars & Coffee San Jose', 'San José', '3rd Saturday 8–11 AM, Mar–Oct', 'At California''s Finest Detail Supply.', 37.30499, -121.87215, 250, '{jdm,euro,exotics}', '{coffee}', '1847 Little Orchard St, San Jose, CA', 'https://bayareamotorevents.com/events/cars-and-coffee-san-jose-3rd-saturday-monthly', '[{"weekday":7,"nth":3,"start":"08:00","end":"11:00","months":[3,4,5,6,7,8,9,10]}]'::jsonb),
  ('cc-willow-glen', 'Willow Glen Cars & Coffee', 'Willow Glen, San José', '1st Sunday 8–11 AM', 'Downtown Lincoln Ave. Hosted by the Pantera Club of Northern California.', 37.30259, -121.89603, 350, '{classics,muscle,exotics}', '{coffee}', 'Lincoln Ave, San Jose, CA', 'https://bayareamotorevents.com/events/willow-glen-cars-and-coffee-pcnc-1st-sunday-monthly', '[{"weekday":1,"nth":1,"start":"08:00","end":"11:00"}]'::jsonb),
  ('autovino', 'AutoVino', 'San Carlos', 'San Mateo Cars & Coffee 3rd Sunday 9–11 AM; Cars & Cabernet 3rd Sunday afternoon', 'Car storage and event space on the Peninsula. Two meets on the same Sunday.', 37.51237, -122.25858, 250, '{exotics,euro,classics}', '{coffee,show}', '380 Industrial Rd, San Carlos, CA', 'https://www.meetup.com/san-mateo-cars-coffee/', '[{"weekday":1,"nth":3,"start":"09:00","end":"17:00"}]'::jsonb),
  ('danville-livery', 'Cars & Coffee at the Danville Livery', 'Danville', '1st and 3rd Fridays 8:30–10 AM', 'Free. Early and short, so get there on time.', 37.81276, -121.99706, 250, '{euro,exotics,classics}', '{coffee}', 'Danville Livery, Sycamore Valley Rd, Danville, CA', 'https://www.danvillelivery.com', '[{"weekday":6,"nth":1,"start":"08:30","end":"10:00"},{"weekday":6,"nth":3,"start":"08:30","end":"10:00"}]'::jsonb),
  ('moraga-pit-stop', 'Le Pit Club Moraga Pit Stop', 'Moraga', 'Sundays 10 AM–noon', 'Small, friendly weekly stop. Good after a run over Pinehurst or Redwood Rd.', 37.86075, -122.12466, 500, '{euro,canyon,classics}', '{coffee}', '380 Moraga Rd, Moraga, CA', null, '[{"weekday":1,"start":"10:00","end":"12:00"}]'::jsonb),
  ('cobra-experience', 'The Cobra Experience', 'Martinez', 'Cars, Kids & Coffee 3rd Sunday 8:30–10 AM, Mar–Nov', 'Shelby Cobra museum. The monthly meet is family-friendly.', 37.998, -122.11636, 250, '{muscle,classics}', '{coffee,show}', '777 Arnold Dr, Martinez, CA', 'https://www.thecobraexperience.org', '[{"weekday":1,"nth":3,"start":"08:30","end":"10:00","months":[3,4,5,6,7,8,9,10,11]}]'::jsonb),
  ('marin-prestage', 'Pre-Stage at Marin Civic Center', 'San Rafael', '3rd Saturday 8–10 AM', 'By the lagoon near Red Whale Coffee.', 37.99803, -122.53066, 400, '{euro,classics,exotics}', '{coffee}', 'Marin County Civic Center, San Rafael, CA', 'https://rallyresource.com/events/categories/cars-and-coffee/', '[{"weekday":7,"nth":3,"start":"08:00","end":"10:00"}]'::jsonb),
  ('capitola-cc', 'Cars and Coffee Capitola', 'Capitola', 'Saturdays 7:30–10:30 AM', 'Weekly, so there''s almost always a crowd. Pair it with Hwy 17 or Old San Jose Rd.', 36.97702, -121.96692, 300, '{jdm,euro,muscle}', '{coffee}', '1855 41st Ave, Capitola, CA', null, '[{"weekday":7,"start":"07:30","end":"10:30"}]'::jsonb),
  ('blackhawk-museum', 'Blackhawk Museum', 'Danville', 'Museum open Wed–Sun; special car events through the year', 'Classic and exotic car collection, with regular shows in the plaza.', 37.80136, -121.91717, 350, '{classics,exotics}', '{show}', '3700 Blackhawk Plaza Cir, Danville, CA', 'https://www.blackhawkmuseum.org', '[]'::jsonb),
  ('alameda-fairgrounds', 'Alameda County Fairgrounds', 'Pleasanton', 'Goodguys shows in March, August and November', 'Home of the Goodguys All American Get-Together and West Coast Nationals.', 37.66199, -121.88855, 800, '{muscle,classics,trucks}', '{show}', '4501 Pleasanton Ave, Pleasanton, CA', 'https://www.good-guys.com', '[]'::jsonb),
  ('sonoma-raceway', 'Sonoma Raceway', 'Sonoma', 'Track days most months; Sonoma Drags mid-week, Feb–Nov; Speed SF Auto-X & Drift weekends', 'The closest full road course to the Bay. Run what you brung at Sonoma Drags (helmet required, tech inspection at the gate). This is where the quarter mile belongs.', 38.15943, -122.45471, 1500, '{jdm,euro,muscle,exotics}', '{track,drift,drags,autocross}', '29355 Arnold Dr, Sonoma, CA', 'https://www.sonomaraceway.com', '[]'::jsonb),
  ('thunderhill', 'Thunderhill Raceway Park', 'Willows', 'HPDE weekends year-round; Speed SF skidpad drifting', 'Two road courses plus big and small skidpads for drifting. About 2.5 hours from San José. Helmets can be rented at most drift days.', 39.53876, -122.33423, 2000, '{jdm,euro,muscle}', '{track,drift}', '5250 CA-162, Willows, CA', 'https://thunderhill.com', '[]'::jsonb),
  ('laguna-seca', 'WeatherTech Raceway Laguna Seca', 'Monterey', 'Track days through the year (strict noise limits); IMSA and Monterey Car Week races', 'Home of the Corkscrew. Most track days have a 92–105 dB sound limit, so check your exhaust first.', 36.5843, -121.7535, 1500, '{euro,exotics,jdm}', '{track}', '1021 Monterey-Salinas Hwy, Monterey, CA', 'https://www.weathertechraceway.com', '[]'::jsonb),
  ('crows-landing', 'Crows Landing', 'Crows Landing (Stanislaus County)', 'SCCA San Francisco Region Solo and PCA Golden Gate autocross, most months', 'Old naval airfield, huge concrete pad. Novices get an instructor ride-along. Any safe street car can run.', 37.4089, -121.1094, 2500, '{jdm,euro,muscle}', '{autocross}', 'Crows Landing Industrial Business Park, Crows Landing, CA', 'https://www.sfrscca.org', '[]'::jsonb),
  ('marina-airport', 'Marina Municipal Airport', 'Marina', 'SCCA San Francisco Region Solo rounds', 'Autocross on the old Fort Ord airfield near Monterey.', 36.67749, -121.75903, 1200, '{jdm,euro}', '{autocross}', 'Marina Municipal Airport, Marina, CA', 'https://www.sfrscca.org', '[]'::jsonb),
  ('salinas-airport', 'Salinas Municipal Airport', 'Salinas', 'BMW CCA Golden Gate autocross events', 'Open to every make, not just BMWs. Schools for first-timers.', 36.66286, -121.60895, 1500, '{euro,jdm}', '{autocross}', 'Salinas Municipal Airport, Salinas, CA', 'https://www.ggcbmwcca.org/events', '[]'::jsonb)
on conflict (id) do update set name = excluded.name, place = excluded.place, schedule = excluded.schedule, note = excluded.note,
  lat = excluded.lat, lng = excluded.lng, radius_m = excluded.radius_m, scenes = excluded.scenes, kinds = excluded.kinds,
  address = excluded.address, url = excluded.url, times = excluded.times;

alter table public.car_shows drop constraint if exists car_shows_kind_check;
alter table public.car_shows add constraint car_shows_kind_check
  check (kind in ('show', 'coffee', 'track', 'cruise', 'drift', 'autocross', 'drags'));

create or replace function public.report_hazard(p_road text, p_kind text, p_lat double precision, p_lng double precision, p_note text default null)
returns uuid language plpgsql security definer set search_path = public as $$
declare new_id uuid;
begin
  if auth.uid() is null then raise exception 'not signed in'; end if;
  if exists (select 1 from road_hazards where reporter = auth.uid() and road_id = p_road and kind = p_kind
             and created_at > now() - interval '5 minutes') then
    raise exception 'you just reported on this road, try again in a few minutes';
  end if;
  if (select count(*) from road_hazards where reporter = auth.uid() and created_at > now() - interval '1 day') >= 30 then
    raise exception 'daily hazard report limit reached';
  end if;
  insert into road_hazards (reporter, road_id, kind, lat, lng, note, expires_at)
  values (auth.uid(), p_road, p_kind, p_lat, p_lng, nullif(trim(p_note), ''),
          now() + case p_kind when 'closed' then interval '6 hours'
                              when 'police' then interval '30 minutes'
                              when 'cyclists' then interval '45 minutes'
                              else interval '2 hours' end)
  returning id into new_id;
  return new_id;
end $$;
revoke all on function public.report_hazard(text, text, double precision, double precision, text) from public, anon;
grant execute on function public.report_hazard(text, text, double precision, double precision, text) to authenticated;

create or replace function public.vote_hazard(p_hazard uuid, p_vote text)
returns void language plpgsql security definer set search_path = public as $$
declare h road_hazards;
begin
  if auth.uid() is null then raise exception 'not signed in'; end if;
  select * into h from road_hazards where id = p_hazard and expires_at > now();
  if not found then raise exception 'that hazard has already cleared'; end if;
  if h.reporter = auth.uid() and p_vote = 'still' then raise exception 'you reported this one'; end if;
  insert into hazard_votes (hazard_id, user_id, vote) values (p_hazard, auth.uid(), p_vote)
    on conflict (hazard_id, user_id) do update set vote = excluded.vote, created_at = now();
  if p_vote = 'still' then
    if h.kind in ('police', 'cyclists') then
      update road_hazards set expires_at = least(greatest(expires_at, now() + interval '30 minutes'), created_at + interval '3 hours')
        where id = p_hazard;
    else
      update road_hazards set expires_at = least(greatest(expires_at, now() + interval '1 hour'), created_at + interval '12 hours')
        where id = p_hazard;
    end if;
  elsif (select count(*) from hazard_votes where hazard_id = p_hazard and vote = 'gone') >= 2
        or h.reporter = auth.uid() then
    update road_hazards set expires_at = now() where id = p_hazard;
  end if;
end $$;
revoke all on function public.vote_hazard(uuid, text) from public, anon;
grant execute on function public.vote_hazard(uuid, text) to authenticated;
