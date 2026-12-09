-- Dashboard speed: ONE database call for the whole Home dashboard.
--
-- Today `GET /workspaces/{id}/dashboard/summary` runs about fifty separate count queries (14 fixed ones,
-- one per lead status, three per team member) and the `calls` ones run past Supabase's statement
-- timeout, so the dashboard was slow and, after the app's retries piled up, often failed. This function
-- returns the same numbers from a single round trip, reading each table ONCE and counting everything
-- from that one pass (`count(*) FILTER (...)`).
--
-- Same shape as the response the backend builds today (backend/app/services/dashboard/service.py,
-- DashboardService.get_summary), key for key:
--   total_active_leads, new_leads, customers, pending_follow_ups, overdue_follow_ups,
--   completed_follow_ups, total_calls, todays_calls, unread_notifications, range,
--   leads_created_in_range, converted_leads_in_range, conversion_rate, calls_connected_in_range,
--   calls_completed_in_range, completed_follow_ups_in_range, leads_by_status, team_productivity
--
-- Security: deliberately NOT `security definer` (same rule as report_call_duration_stats in 000024).
-- It runs as the CALLER, so the existing row-level security (leads_select, follow_ups_select,
-- calls_select, notifications_select) scopes every count exactly as it does for the separate queries
-- today: a team_mate's numbers cover only their own leads/calls/follow-ups, a manager's the whole
-- workspace. No authorization logic is copied into this function.
--
-- Safe to apply on its own: it only ADDS an index and a function, changes no table or policy, and
-- nothing calls it until the backend is switched over.

-- ---------------------------------------------------------------------------------------------------
-- Index: lets the one pass over a workspace's calls read a narrow index instead of the whole table
-- (workspace + time, carrying the two other columns the counts need). Brief write lock on `calls`
-- while it builds; run it by hand with `create index concurrently ...` if the table is large and busy.
-- ---------------------------------------------------------------------------------------------------
create index if not exists calls_workspace_started_idx
  on calls (workspace_id, started_at desc)
  include (state, agent_member_id);

-- ---------------------------------------------------------------------------------------------------
-- The function
-- ---------------------------------------------------------------------------------------------------
create or replace function dashboard_summary(
  p_workspace_id uuid,
  p_range text default 'all',
  p_now timestamptz default now()
)
returns jsonb
language plpgsql
stable
as $$
declare
  v_utc_now timestamp := p_now at time zone 'UTC';
  -- Day, week and month boundaries are all UTC, exactly like the backend's _range_bounds(): the week
  -- starts on Monday, and an open-ended range ("until") never has an upper bound.
  v_today timestamptz := date_trunc('day', v_utc_now) at time zone 'UTC';
  v_since timestamptz;
  v_member_id uuid;
  v_default_status uuid;
begin
  if p_range is null or p_range not in ('all', 'today', 'this_week', 'this_month') then
    raise exception 'range must be one of all, today, this_week, this_month' using errcode = '22023';
  end if;

  v_since := case p_range
    when 'today' then v_today
    when 'this_week' then date_trunc('week', v_utc_now) at time zone 'UTC'
    when 'this_month' then date_trunc('month', v_utc_now) at time zone 'UTC'
    else null -- 'all': no lower bound at all
  end;

  v_member_id := current_member_id(p_workspace_id);

  -- "New leads" counts the workspace's default status; with none configured it is 0 (never a guess).
  select ls.id into v_default_status
  from lead_statuses ls
  where ls.workspace_id = p_workspace_id and ls.is_default
  order by ls.sort_order, ls.created_at
  limit 1;

  return (
    with
    -- Each table is read once (materialized), so row-level security is evaluated once per row, not
    -- once per KPI.
    leads_c as materialized (
      select status_id, assigned_member_id, is_customer, converted_at, created_at
      from leads
      where workspace_id = p_workspace_id and deleted_at is null
    ),
    follow_c as materialized (
      select assigned_member_id, status, due_at, completed_at
      from follow_ups
      where workspace_id = p_workspace_id
    ),
    calls_c as materialized (
      select agent_member_id, state, started_at
      from calls
      where workspace_id = p_workspace_id
    ),

    lead_totals as (
      select
        count(*) as total,
        count(*) filter (where is_customer) as customers,
        count(*) filter (where status_id = v_default_status) as new_leads,
        count(*) filter (where v_since is null or created_at >= v_since) as created_in_range,
        count(*) filter (where is_customer and (v_since is null or converted_at >= v_since)) as converted_in_range
      from leads_c
    ),
    follow_totals as (
      select
        count(*) filter (where status = 'pending') as pending,
        count(*) filter (where status = 'completed') as completed,
        count(*) filter (where status = 'pending' and due_at < p_now) as overdue,
        count(*) filter (where status = 'completed' and (v_since is null or completed_at >= v_since)) as completed_in_range
      from follow_c
    ),
    call_totals as (
      select
        count(*) as total,
        count(*) filter (where started_at >= v_today) as todays,
        count(*) filter (where state in ('CONNECTED', 'ENDED') and (v_since is null or started_at >= v_since)) as connected_in_range,
        count(*) filter (where state = 'ENDED' and (v_since is null or started_at >= v_since)) as completed_in_range
      from calls_c
    ),
    unread as (
      select count(*) as n
      from notifications
      where workspace_id = p_workspace_id
        and recipient_member_id = v_member_id
        and is_read = false
    ),

    -- Pipeline distribution: of the leads created in the range, how many sit in each stage. Every
    -- stage is listed, with 0 where it has none, in the workspace's own order.
    by_status as (
      select coalesce(
        jsonb_agg(
          jsonb_build_object('status', to_jsonb(ls), 'count', coalesce(sc.n, 0))
          order by ls.sort_order, ls.created_at
        ),
        '[]'::jsonb
      ) as items
      from lead_statuses ls
      left join (
        select status_id, count(*) as n
        from leads_c
        where v_since is null or created_at >= v_since
        group by status_id
      ) sc on sc.status_id = ls.id
      where ls.workspace_id = p_workspace_id
    ),

    -- Team productivity: per active member, leads they own that were created in the range, calls they
    -- made in the range, and follow-ups they completed in the range. Members with nothing at all are
    -- left out (row-level security already makes a team_mate's request show only their own row).
    members as (
      select wm.id, pr.full_name
      from workspace_members wm
      left join profiles pr on pr.id = wm.profile_id
      where wm.workspace_id = p_workspace_id and wm.status = 'active'
    ),
    lead_by_member as (
      select assigned_member_id as mid, count(*) as n
      from leads_c
      where assigned_member_id is not null and (v_since is null or created_at >= v_since)
      group by assigned_member_id
    ),
    call_by_member as (
      select agent_member_id as mid, count(*) as n
      from calls_c
      where v_since is null or started_at >= v_since
      group by agent_member_id
    ),
    followup_by_member as (
      select assigned_member_id as mid, count(*) as n
      from follow_c
      where status = 'completed' and (v_since is null or completed_at >= v_since)
      group by assigned_member_id
    ),
    team_rows as (
      select
        m.id,
        m.full_name,
        coalesce(lb.n, 0) as leads_count,
        coalesce(cb.n, 0) as calls_count,
        coalesce(fb.n, 0) as completed_follow_ups_count
      from members m
      left join lead_by_member lb on lb.mid = m.id
      left join call_by_member cb on cb.mid = m.id
      left join followup_by_member fb on fb.mid = m.id
    ),
    team as (
      select coalesce(
        jsonb_agg(
          jsonb_build_object(
            'member', jsonb_build_object('id', id, 'full_name', full_name),
            'leads_count', leads_count,
            'calls_count', calls_count,
            'completed_follow_ups_count', completed_follow_ups_count
          )
          order by full_name nulls last, id
        ),
        '[]'::jsonb
      ) as items
      from team_rows
      where leads_count + calls_count + completed_follow_ups_count > 0
    )

    select jsonb_build_object(
      'total_active_leads', lt.total,
      'new_leads', lt.new_leads,
      'customers', lt.customers,
      'pending_follow_ups', ft.pending,
      'overdue_follow_ups', ft.overdue,
      'completed_follow_ups', ft.completed,
      'total_calls', ct.total,
      'todays_calls', ct.todays,
      'unread_notifications', un.n,
      'range', p_range,
      'leads_created_in_range', lt.created_in_range,
      'converted_leads_in_range', lt.converted_in_range,
      'conversion_rate', case when lt.created_in_range > 0 then lt.converted_in_range::float8 / lt.created_in_range else 0 end,
      'calls_connected_in_range', ct.connected_in_range,
      'calls_completed_in_range', ct.completed_in_range,
      'completed_follow_ups_in_range', ft.completed_in_range,
      'leads_by_status', bs.items,
      'team_productivity', tm.items
    )
    from lead_totals lt, follow_totals ft, call_totals ct, unread un, by_status bs, team tm
  );
end;
$$;

comment on function dashboard_summary(uuid, text, timestamptz) is
  'Home dashboard KPIs in one call (replaces ~50 count queries). Runs as the caller, so row-level security scopes every number. p_range: all | today | this_week | this_month (UTC boundaries, Monday-start week).';

revoke all on function dashboard_summary(uuid, text, timestamptz) from public, anon;
grant execute on function dashboard_summary(uuid, text, timestamptz) to authenticated;
