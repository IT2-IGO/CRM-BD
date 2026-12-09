-- TRIAL of supabase/proposed/000036_calls_access_rule_fast.sql — changes NOTHING permanently.
--
-- Run it as ONE statement in the Supabase SQL editor. It tries the new `calls` access rule inside a block
-- that ends by raising an error, which makes Postgres roll back EVERYTHING it did (the helper functions
-- and the policy change included). The measurements come back inside that error message:
--
--     ERROR: P0001: TRIAL RESULT (everything was rolled back): ...
--
-- For a manager-or-above and a team_mate of the workspace it reports, under the OLD rule and the NEW rule:
--   * how many calls they can see (the two numbers must be identical),
--   * how long counting them took,
-- and finally how long dashboard_summary() takes under the new rule.
--
-- Expect it to take a while: the OLD rule is the slow one (that is the problem being fixed).
-- The only value to edit is the workspace id on the v_ws line.

do $trial$
declare
  v_ws constant uuid := '12c21272-b822-437c-a189-609f03a5eda2';
  v_profiles uuid[];
  v_labels text[] := array['manager_or_above', 'team_mate'];
  v_old_n bigint[] := '{}';
  v_old_ms numeric[] := '{}';
  v_new_n bigint[] := '{}';
  v_new_ms numeric[] := '{}';
  v_manager uuid;
  v_teammate uuid;
  v_t0 timestamptz;
  v_n bigint;
  v_dash jsonb;
  v_dash_ms numeric;
  v_report text := '';
  i int;
begin
  -- Two real users to test as (found as admin, before switching role).
  select wm.profile_id into v_manager
  from workspace_members wm join roles r on r.id = wm.role_id
  where wm.workspace_id = v_ws and wm.status = 'active' and r.name in ('manager', 'admin', 'ceo')
  limit 1;

  select wm.profile_id into v_teammate
  from workspace_members wm join roles r on r.id = wm.role_id
  where wm.workspace_id = v_ws and wm.status = 'active' and r.name = 'team_mate'
  limit 1;

  v_profiles := array[v_manager, v_teammate];

  -- A) the OLD rule: what each user sees today and how long it takes.
  for i in 1..2 loop
    continue when v_profiles[i] is null;
    perform set_config('request.jwt.claims', json_build_object('sub', v_profiles[i], 'role', 'authenticated')::text, true);
    set local role authenticated;
    v_t0 := clock_timestamp();
    select count(*) into v_n from calls where workspace_id = v_ws;
    v_old_n[i] := v_n;
    v_old_ms[i] := round(extract(epoch from clock_timestamp() - v_t0) * 1000);
    reset role;
  end loop;

  -- B) install the NEW rule (inside this block only; rolled back at the end).
  execute $f$ create or replace function my_workspace_ids() returns setof uuid language sql security definer stable set search_path = public as $b$
    select workspace_id from workspace_members where profile_id = auth.uid() and status = 'active' $b$ $f$;
  execute $f$ create or replace function my_manager_workspace_ids() returns setof uuid language sql security definer stable set search_path = public as $b$
    select wm.workspace_id from workspace_members wm join roles r on r.id = wm.role_id
    where wm.profile_id = auth.uid() and wm.status = 'active' and r.name in ('manager', 'admin', 'ceo') $b$ $f$;
  execute $f$ create or replace function my_member_ids() returns setof uuid language sql security definer stable set search_path = public as $b$
    select id from workspace_members where profile_id = auth.uid() and status = 'active' $b$ $f$;
  execute 'grant execute on function my_workspace_ids(), my_manager_workspace_ids(), my_member_ids() to authenticated';
  execute $f$ alter policy calls_select on calls using (
    workspace_id in (select my_workspace_ids())
    and (workspace_id in (select my_manager_workspace_ids()) or agent_member_id in (select my_member_ids())) ) $f$;

  -- C) the NEW rule: same users, same question.
  for i in 1..2 loop
    continue when v_profiles[i] is null;
    perform set_config('request.jwt.claims', json_build_object('sub', v_profiles[i], 'role', 'authenticated')::text, true);
    set local role authenticated;
    v_t0 := clock_timestamp();
    select count(*) into v_n from calls where workspace_id = v_ws;
    v_new_n[i] := v_n;
    v_new_ms[i] := round(extract(epoch from clock_timestamp() - v_t0) * 1000);

    if i = 1 then
      v_t0 := clock_timestamp();
      v_dash := dashboard_summary(v_ws, 'all');
      v_dash_ms := round(extract(epoch from clock_timestamp() - v_t0) * 1000);
    end if;
    reset role;
  end loop;

  for i in 1..2 loop
    continue when v_profiles[i] is null;
    v_report := v_report || format(
      E'\n  %s: sees %s calls with the old rule (%s ms), %s with the new rule (%s ms) -> %s',
      v_labels[i], v_old_n[i], v_old_ms[i], v_new_n[i], v_new_ms[i],
      case when v_old_n[i] = v_new_n[i] then 'SAME rows visible (good)' else 'DIFFERENT!! do not apply' end
    );
  end loop;
  v_report := v_report || format(
    E'\n  dashboard_summary() as manager_or_above under the new rule: %s ms (total_calls=%s)',
    coalesce(v_dash_ms::text, 'n/a'), coalesce(v_dash->>'total_calls', 'n/a')
  );
  if v_manager is null then v_report := v_report || E'\n  (no manager/admin/ceo found to test)'; end if;
  if v_teammate is null then v_report := v_report || E'\n  (no team_mate found to test)'; end if;

  -- Deliberate: raising an error undoes everything above, and carries the report out.
  raise exception 'TRIAL RESULT (everything was rolled back): %', v_report;
end
$trial$;
