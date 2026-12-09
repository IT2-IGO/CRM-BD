-- Pipeline statuses renamed to the sales-funnel stages. Codes are unchanged (every lead keeps its
-- status); only the display names move:
--   New -> Allocated, Contacted -> Called, Qualified -> Connected, Follow Up -> Interested,
--   Converted -> Converted, Lost -> Not interested.
update lead_statuses set name = 'Allocated' where code = 'new';
update lead_statuses set name = 'Called' where code = 'contacted';
update lead_statuses set name = 'Connected' where code = 'qualified';
update lead_statuses set name = 'Interested' where code = 'follow_up';
update lead_statuses set name = 'Not interested' where code = 'lost';

-- "Not interested" sits between Connected and Interested.
update lead_statuses set sort_order = 35 where code = 'lost';
