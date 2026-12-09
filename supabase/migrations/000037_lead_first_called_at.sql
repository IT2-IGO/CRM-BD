-- Lead bucket: the moment a lead was first called.
--
-- Allocations shows the leads nobody has called yet (first_called_at is null); the Home "Lead bucket"
-- shows the ones that have been called, newest first. A trigger stamps the column the first time any call
-- row is saved for the lead (manual log or phone call-log sync), so the app never has to compute it.

alter table leads add column if not exists first_called_at timestamptz;

-- Leads that were already called before this migration.
update leads l
   set first_called_at = c.first_call
  from (
    select lead_id, min(started_at) as first_call
      from calls
     where lead_id is not null
     group by lead_id
  ) c
 where l.id = c.lead_id
   and l.first_called_at is null;

create or replace function mark_lead_called()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if new.lead_id is not null then
    update leads
       set first_called_at = coalesce(new.started_at, now())
     where id = new.lead_id
       and first_called_at is null;
  end if;
  return new;
end;
$$;

drop trigger if exists calls_mark_lead_called on calls;
create trigger calls_mark_lead_called
  after insert on calls
  for each row
  execute function mark_lead_called();

create index if not exists leads_workspace_first_called_idx
  on leads (workspace_id, first_called_at desc)
  where deleted_at is null;

comment on column leads.first_called_at is
  'When the lead was first called (set by the calls_mark_lead_called trigger). Null = never called: it still sits on Allocations.';
