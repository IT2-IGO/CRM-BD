-- Check that dashboard_summary() (000035) returns the same numbers as counting the tables directly.
--
-- Run it in the Supabase SQL editor AFTER applying 000035_dashboard_summary.sql. It is ONE read-only
-- query (the editor only shows the result of the last statement, so everything is in a single SELECT).
-- It changes nothing. Every row of the result should read  ok = true.
--
-- The only value to edit is the workspace id on the `params` line.
--
-- Note: the SQL editor runs as an admin role, which sees every row (row-level security does not narrow
-- it). That is exactly what we want for proving the COUNTING is right. RLS scoping per user is the same
-- code path as today's separate queries (the function runs as the caller, not as definer); confirm it
-- end to end by comparing the numbers in the app for a manager and a team_mate after the backend uses it.

with
params as (select '12c21272-b822-437c-a189-609f03a5eda2'::uuid as ws),

s_all as (select dashboard_summary(ws, 'all') as j from params),

direct as (
  select
    (select count(*) from leads l, params p where l.workspace_id = p.ws and l.deleted_at is null) as total_active_leads,
    (select count(*) from leads l, params p where l.workspace_id = p.ws and l.deleted_at is null and l.is_customer) as customers,
    (select count(*) from follow_ups f, params p where f.workspace_id = p.ws and f.status = 'pending') as pending_follow_ups,
    (select count(*) from follow_ups f, params p where f.workspace_id = p.ws and f.status = 'completed') as completed_follow_ups,
    (select count(*) from follow_ups f, params p where f.workspace_id = p.ws and f.status = 'pending' and f.due_at < now()) as overdue_follow_ups,
    (select count(*) from calls c, params p where c.workspace_id = p.ws) as total_calls,
    (select count(*) from calls c, params p where c.workspace_id = p.ws
       and c.started_at >= date_trunc('day', now() at time zone 'UTC') at time zone 'UTC') as todays_calls
),

checks as (
  select 'total_active_leads' as name, (j->>'total_active_leads')::bigint as from_function, d.total_active_leads as direct_count from s_all, direct d
  union all select 'customers',            (j->>'customers')::bigint,            d.customers            from s_all, direct d
  union all select 'pending_follow_ups',   (j->>'pending_follow_ups')::bigint,   d.pending_follow_ups   from s_all, direct d
  union all select 'completed_follow_ups', (j->>'completed_follow_ups')::bigint, d.completed_follow_ups from s_all, direct d
  union all select 'overdue_follow_ups',   (j->>'overdue_follow_ups')::bigint,   d.overdue_follow_ups   from s_all, direct d
  union all select 'total_calls',          (j->>'total_calls')::bigint,          d.total_calls          from s_all, direct d
  union all select 'todays_calls',         (j->>'todays_calls')::bigint,         d.todays_calls         from s_all, direct d
),

-- Each date range: "leads created in range" must equal a direct count from that range's own start.
ranges as (
  select
    'leads_created_in_range / ' || r.range as name,
    (dashboard_summary(p.ws, r.range)->>'leads_created_in_range')::bigint as from_function,
    (
      select count(*) from leads l
      where l.workspace_id = p.ws and l.deleted_at is null
        and (r.since is null or l.created_at >= r.since)
    ) as direct_count
  from params p,
  (values
    ('all',        null::timestamptz),
    ('today',      date_trunc('day',   now() at time zone 'UTC') at time zone 'UTC'),
    ('this_week',  date_trunc('week',  now() at time zone 'UTC') at time zone 'UTC'),
    ('this_month', date_trunc('month', now() at time zone 'UTC') at time zone 'UTC')
  ) as r(range, since)
)

select name, from_function, direct_count, (from_function = direct_count) as ok from checks
union all
select name, from_function, direct_count, (from_function = direct_count) as ok from ranges
order by name;

-- ---------------------------------------------------------------------------------------------------
-- Optional, run each on its own (the editor shows only the last statement of a run):
--
--   -- how long the single call takes (compare with the ~minute the dashboard takes today):
--   explain (analyze, timing off, summary on)
--   select dashboard_summary('12c21272-b822-437c-a189-609f03a5eda2'::uuid, 'all');
--
--   -- the whole JSON the backend would receive:
--   select jsonb_pretty(dashboard_summary('12c21272-b822-437c-a189-609f03a5eda2'::uuid, 'all'));
-- ---------------------------------------------------------------------------------------------------
