-- OPTIONAL — NOT APPLIED, and deliberately NOT in supabase/migrations/ so no migration run picks it up.
-- Read it, test it on a copy or a Supabase branch, then apply it yourself.
--
-- Why it exists
-- -------------
-- Even with the one-call dashboard (000035), counting `calls` is slow because of its access rule:
--
--   calls_select  using (
--     is_workspace_member(workspace_id)
--     and (is_manager_or_above(workspace_id) or agent_member_id = current_member_id(workspace_id)) )
--
-- Those are `security definer` functions with a fixed search_path, which Postgres cannot inline, and the
-- argument is a COLUMN, so Postgres runs them again for EVERY call row (and is_manager_or_above runs
-- get_member_role inside). On a large `calls` table that is hundreds of thousands of tiny lookups per
-- count, which is what pushes the dashboard, Call History and the lead's recordings list past the
-- database's statement timeout.
--
-- What it does
-- ------------
-- Three small functions answer "which workspaces / manager-workspaces / member ids are MINE" with no
-- argument, so Postgres runs each ONCE per query and hashes the result; the rule then becomes plain
-- membership tests against those sets. It changes only the speed, not who can see what:
--
--   is_workspace_member(ws)                   <=>  ws in my_workspace_ids()
--   is_manager_or_above(ws)                   <=>  ws in my_manager_workspace_ids()
--   agent_member_id = current_member_id(ws)   <=>  agent_member_id in my_member_ids()
--
-- The third line holds because workspace_members has unique (workspace_id, profile_id) (one membership
-- per person per workspace) and calls has the composite key (workspace_id, agent_member_id) ->
-- workspace_members(workspace_id, id), so a member id that is mine can only belong to the call's own
-- workspace. The role list ('manager','admin','ceo') and the active-only rule are copied from
-- get_member_role / is_manager_or_above in 000012_security_functions.sql.
--
-- Only `calls_select` is changed. INSERT/UPDATE rules, leads, follow_ups and notifications are untouched.

create or replace function my_workspace_ids()
returns setof uuid
language sql
security definer
stable
set search_path = public
as $$
  select workspace_id
  from workspace_members
  where profile_id = auth.uid() and status = 'active';
$$;

create or replace function my_manager_workspace_ids()
returns setof uuid
language sql
security definer
stable
set search_path = public
as $$
  select wm.workspace_id
  from workspace_members wm
  join roles r on r.id = wm.role_id
  where wm.profile_id = auth.uid()
    and wm.status = 'active'
    and r.name in ('manager', 'admin', 'ceo');
$$;

create or replace function my_member_ids()
returns setof uuid
language sql
security definer
stable
set search_path = public
as $$
  select id
  from workspace_members
  where profile_id = auth.uid() and status = 'active';
$$;

revoke all on function my_workspace_ids(), my_manager_workspace_ids(), my_member_ids() from public, anon;
grant execute on function my_workspace_ids(), my_manager_workspace_ids(), my_member_ids() to authenticated;

alter policy calls_select on calls
  using (
    workspace_id in (select my_workspace_ids())
    and (
      workspace_id in (select my_manager_workspace_ids())
      or agent_member_id in (select my_member_ids())
    )
  );

-- ---------------------------------------------------------------------------------------------------
-- HOW TO TEST BEFORE KEEPING IT (do this inside one transaction and roll back)
-- ---------------------------------------------------------------------------------------------------
-- For each of two or three users (a manager/admin and a team_mate), compare what they can see before
-- and after. The two counts must be identical for every user:
--
--   begin;
--   set local role authenticated;
--   select set_config('request.jwt.claims', json_build_object('sub','<PROFILE_ID>','role','authenticated')::text, true);
--
--   -- 1) with the ORIGINAL rule (before applying this file):
--   select count(*) as visible_calls_before from calls;
--
--   -- 2) apply this file's `alter policy`, then:
--   select count(*) as visible_calls_after from calls;
--
--   explain (analyze, timing off, summary on) select count(*) from calls;
--   rollback;
--
-- ---------------------------------------------------------------------------------------------------
-- ROLLBACK (restores the original rule exactly)
-- ---------------------------------------------------------------------------------------------------
--   alter policy calls_select on calls
--     using (
--       is_workspace_member(workspace_id)
--       and (is_manager_or_above(workspace_id) or agent_member_id = current_member_id(workspace_id))
--     );
--   -- (the three helper functions can stay; nothing else uses them)
