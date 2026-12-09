import logging
import time
from concurrent.futures import ThreadPoolExecutor
from datetime import date, datetime, timedelta, timezone
from typing import Any
from uuid import UUID

from postgrest.exceptions import APIError
from supabase import Client

from app.core.exceptions import ValidationError
from app.core.timeparse import parse_supabase_datetime
from app.repositories.allocations import AllocationRepository
from app.repositories.calls import CallRepository
from app.repositories.custom_fields import CustomFieldRepository, CustomFieldValueRepository
from app.repositories.followups import FollowUpRepository
from app.repositories.lead_reference import InteractionRepository, LeadStatusRepository, MemberRepository
from app.repositories.leads import LeadRepository
from app.repositories.notifications import NotificationRepository
from app.services.customer360.service import CustomerService

# Phase 17 §"Date Range" — the four ranges the dashboard's filter chip
# accepts. Every boundary is computed in UTC, matching every other
# timestamp computation already in this file (`today_start` below
# predates Phase 17) and every `timestamptz` column in the schema — this
# codebase has never had a per-user timezone preference, so "this week"/
# "this month" mean the calendar week/month in UTC, not the viewer's
# local calendar day. Documented as a known limitation (Phase 17 report
# §"Known limitations"), not silently assumed.
_DATE_RANGES = {"all", "today", "this_week", "this_month"}

# The summary is dozens of small, independent count queries, run side by side instead of one after
# another. The number running at once is capped (the backend's shared HTTP/1.1 connection pool,
# app/core/supabase_client.py, allows up to 40 connections, and several requests share this pool).
# Tasks never wait on other pool tasks, so the pool cannot deadlock.
_POOL = ThreadPoolExecutor(max_workers=12, thread_name_prefix="dash")


def _run_all(tasks):
    """Runs the zero-argument callables side by side; results come back in the same order, and the
    first error is raised (as it would have been when run one by one)."""
    futures = [_POOL.submit(t) for t in tasks]
    return [f.result() for f in futures]


logger = logging.getLogger(__name__)

# Postgres "query_canceled" - what Supabase raises when a statement runs past its time limit.
_STATEMENT_TIMEOUT_CODE = "57014"

# "Function not found": PostgREST's PGRST202 (not in its schema cache) and Postgres's 42883.
_FUNCTION_MISSING_CODES = {"PGRST202", "42883"}

# Every key of the summary (see supabase/migrations/000035_dashboard_summary.sql); a database result
# missing any of them is not used.
_SUMMARY_KEYS = frozenset(
    {
        "total_active_leads", "new_leads", "customers", "pending_follow_ups", "overdue_follow_ups",
        "completed_follow_ups", "total_calls", "todays_calls", "unread_notifications", "range",
        "leads_created_in_range", "converted_leads_in_range", "conversion_rate", "calls_connected_in_range",
        "calls_completed_in_range", "completed_follow_ups_in_range", "leads_by_status", "team_productivity",
    }
)

# After the SQL function fails (missing / too slow), go straight to the separate queries for this long
# instead of paying for a failing call on every request. A single float: a race only costs one extra try.
_RPC_BACKOFF_SECONDS = 60.0
_rpc_retry_at = 0.0


def _degrade_on_timeout(task, default, skipped: list[str], label: str):
    """Wraps one query so that a database statement timeout yields `default` instead of failing the
    whole request. `calls` counts are exact counts through row-level security, which can run past
    Supabase's time limit on a large table; one slow count must not blank the entire dashboard.
    Any other error still propagates unchanged. `label` is appended to `skipped` (a plain list:
    appends are thread-safe) so the caller can flag the response as partial."""

    def run():
        try:
            return task()
        except APIError as e:
            if getattr(e, "code", None) != _STATEMENT_TIMEOUT_CODE:
                raise
            logger.warning("Dashboard query timed out and was skipped: %s", label)
            skipped.append(label)
            return default

    return run


def _iso(value: datetime) -> str:
    return value.isoformat()


def _range_bounds(range_key: str, now: datetime) -> tuple[datetime | None, datetime | None]:
    """`[since, until)` for one of `_DATE_RANGES` — `datetime`s (not ISO
    strings) so a call site can hand `since` straight to
    `LeadRepository.list_for_workspace`'s `created_from: datetime`
    param, and stringify it (`_iso`) only for the repo methods that
    already take a plain `str`. `until=None` always means "open-ended,
    up to now" (never a future upper bound), matching `count_since`'s
    existing Phase 11 convention (`todays_calls`) rather than
    introducing a second "as of now" idiom. `since=None` (only for
    `"all"`) means no lower bound at all — the exact query every Phase
    11 field already ran, which is how `range="all"` reproduces the
    original, pre-Phase-17 values precisely."""
    if range_key == "today":
        since = now.replace(hour=0, minute=0, second=0, microsecond=0)
    elif range_key == "this_week":
        # Monday-start ISO week.
        since = (now - timedelta(days=now.weekday())).replace(hour=0, minute=0, second=0, microsecond=0)
    elif range_key == "this_month":
        since = now.replace(day=1, hour=0, minute=0, second=0, microsecond=0)
    else:
        return None, None
    return since, None


def _iso_or_none(value: datetime | None) -> str | None:
    return _iso(value) if value is not None else None


class DashboardService:
    """Phase 11 — Dashboard & CRM Analytics; extended Phase 17 —
    Productivity & Sales Analytics. Orchestrates the *existing*
    Phase 5-10 repositories into three read-only views (a KPI summary, a
    workspace-wide recent-activity feed, and — as of Phase 17 — the same
    summary's own period/productivity fields) — no new tables, no
    duplicated query logic: every count here either reuses an existing
    `list_for_workspace`-style method's own `total` (the "run the same
    query the list screen already runs, but with limit=1 and keep only
    the count" trick), a small single-purpose count method added
    alongside it in Phase 11, or a small date-window-aware count method
    added alongside it in Phase 17 (see each repository's own docstring
    note). Same division of responsibility as every other service in
    this codebase: authorization is never decided here — a route (via
    api/dependencies.py) has already enforced workspace membership
    before any method here runs, and RLS still applies underneath
    regardless, which is *why* every count below is naturally
    role-scoped for free (a team_mate's counts cover only their own
    leads/calls/follow-ups, a manager's cover the whole workspace — see
    leads_select/follow_ups_select/calls_select in
    000014_rls_policies.sql) without this class branching on role at
    all — including the Phase 17 team-productivity breakdown, see
    `_team_productivity`'s own docstring.
    """

    def __init__(self, client: Client):
        self._client = client
        self._leads = LeadRepository(client)
        self._statuses = LeadStatusRepository(client)
        self._follow_ups = FollowUpRepository(client)
        self._calls = CallRepository(client)
        self._notifications = NotificationRepository(client)
        self._interactions = InteractionRepository(client)
        self._allocations = AllocationRepository(client)
        self._members = MemberRepository(client)
        self._values = CustomFieldValueRepository(client)

    # ---- summary (§"Backend") ----

    def get_summary(
        self,
        workspace_id: UUID,
        *,
        range_key: str = "all",
        date_from: date | None = None,
        date_to: date | None = None,
    ) -> dict[str, Any]:
        summary = dict(self._core_summary(workspace_id, range_key=range_key, date_from=date_from, date_to=date_to))
        summary["lead_bucket"] = self._lead_bucket_count(workspace_id)
        return summary

    def _lead_bucket_count(self, workspace_id: UUID) -> int:
        """Leads that have been called (leads.first_called_at, migration 000037). 0 until that is applied."""
        try:
            return self._leads.list_for_workspace(workspace_id, called=True, limit=1)[1]
        except APIError as e:
            logger.warning("Could not count the lead bucket (is migration 000037 applied?): %s", e)
            return 0

    def _core_summary(
        self,
        workspace_id: UUID,
        *,
        range_key: str = "all",
        date_from: date | None = None,
        date_to: date | None = None,
    ) -> dict[str, Any]:
        if date_from is not None or date_to is not None:
            # A custom calendar range (UTC days, both ends included). The SQL function only knows the named
            # ranges, so this always uses the separate queries.
            start = date_from or date_to
            end = date_to or date_from
            if end < start:
                raise ValidationError("date_to must not be before date_from.")
            return self._get_summary_by_queries(workspace_id, range_key="custom", custom=(start, end))
        if range_key not in _DATE_RANGES:
            # Defensive - the route already validates this via a Query pattern constraint; a
            # service-level caller gets the same guarantee rather than an obscure downstream error.
            raise ValidationError(f"range must be one of {sorted(_DATE_RANGES)}.")

        # Preferred: the whole summary from ONE database call (supabase/migrations/000035). It runs as
        # the caller, so row-level security scopes every number exactly as the separate queries below
        # do. Anything unexpected falls back to those queries, so this is safe to deploy before or
        # after the SQL is applied.
        from_database = self._summary_from_database(workspace_id, range_key)
        if from_database is not None:
            return from_database
        return self._get_summary_by_queries(workspace_id, range_key=range_key)

    def _summary_from_database(self, workspace_id: UUID, range_key: str) -> dict[str, Any] | None:
        """The summary from the `dashboard_summary` SQL function, or None when it can't be used (not
        installed yet, ran past the database's time limit, or returned something unexpected)."""
        global _rpc_retry_at
        if time.monotonic() < _rpc_retry_at:
            return None
        try:
            data = self._client.rpc("dashboard_summary", {"p_workspace_id": str(workspace_id), "p_range": range_key}).execute().data
        except APIError as e:
            code = getattr(e, "code", None)
            if code in _FUNCTION_MISSING_CODES:
                logger.warning("dashboard_summary() is not installed in the database yet; using the separate queries.")
            elif code == _STATEMENT_TIMEOUT_CODE:
                logger.warning("dashboard_summary() ran past the database's time limit; using the separate queries.")
            else:
                raise
            # Don't retry a call that just failed on every request.
            _rpc_retry_at = time.monotonic() + _RPC_BACKOFF_SECONDS
            return None
        if not isinstance(data, dict) or not _SUMMARY_KEYS <= data.keys():
            logger.warning("dashboard_summary() returned an unexpected result; using the separate queries.")
            return None
        return data

    def _get_summary_by_queries(
        self,
        workspace_id: UUID,
        *,
        range_key: str = "all",
        custom: tuple[date, date] | None = None,
    ) -> dict[str, Any]:
        """The summary built from many separate count queries (the original method; also the fallback)."""
        now = datetime.now(timezone.utc)
        today_start = now.replace(hour=0, minute=0, second=0, microsecond=0)
        if custom is not None:
            since = datetime.combine(custom[0], datetime.min.time(), tzinfo=timezone.utc)
            until = datetime.combine(custom[1], datetime.min.time(), tzinfo=timezone.utc) + timedelta(days=1)
        else:
            since, until = _range_bounds(range_key, now)
        # Leads' upper bound is inclusive (`created_to`), the others' exclusive.
        created_to = (until - timedelta(microseconds=1)) if until is not None else None
        since_iso, until_iso = _iso_or_none(since), _iso_or_none(until)

        # Step 1: the few lookups the counts below depend on.
        recipient_member_id, statuses, members = _run_all(
            [
                lambda: self._current_member_id(workspace_id),
                lambda: self._statuses.list_for_workspace(workspace_id),
                lambda: self._members.list_active(workspace_id),
            ]
        )
        default_status = next((st for st in statuses if st.get("is_default")), None)

        skipped: list[str] = []

        def calls_count(task, label):
            return _degrade_on_timeout(task, 0, skipped, label)

        # Step 2: every count, side by side. Run one after another, each waiting on a network round
        # trip to Supabase, they took seconds; together they take about as long as the slowest few.
        fixed = [
            lambda: self._leads.list_for_workspace(workspace_id, limit=1)[1],  # 0 total_active_leads
            lambda: self._leads.list_for_workspace(workspace_id, is_customer=True, limit=1)[1],  # 1 customers
            lambda: self._follow_ups.list_for_workspace(workspace_id, status="pending", limit=1)[1],  # 2
            lambda: self._follow_ups.list_for_workspace(workspace_id, status="completed", limit=1)[1],  # 3
            calls_count(lambda: self._calls.list_for_workspace(workspace_id, limit=1)[1], "total_calls"),  # 4
            lambda: self._notifications.list_for_workspace(
                workspace_id, recipient_member_id, is_read=False, limit=1
            )[1],  # 5 unread_notifications
            # No default lead status configured (an admin never set one): "new leads" has nothing
            # to count against rather than guessing a fallback definition.
            (lambda: self._leads.list_for_workspace(workspace_id, status_id=default_status["id"], limit=1)[1])
            if default_status
            else (lambda: 0),  # 6 new_leads
            lambda: self._follow_ups.count_overdue(workspace_id, _iso(now)),  # 7
            calls_count(lambda: self._calls.count_since(workspace_id, _iso(today_start)), "todays_calls"),  # 8
            # Period analytics (Phase 17)
            lambda: self._leads.list_for_workspace(workspace_id, created_from=since, created_to=created_to, limit=1)[1],  # 9
            lambda: self._leads.count_converted(workspace_id, since=since_iso, until=until_iso),  # 10
            calls_count(
                lambda: self._calls.count_filtered(
                    workspace_id, since=since_iso, until=until_iso, states=["CONNECTED", "ENDED"]
                ),
                "calls_connected_in_range",
            ),  # 11
            calls_count(
                lambda: self._calls.count_filtered(workspace_id, since=since_iso, until=until_iso, states=["ENDED"]),
                "calls_completed_in_range",
            ),  # 12
            lambda: self._follow_ups.count_completed(workspace_id, since=since_iso, until=until_iso),  # 13
        ]
        per_status = [
            (lambda st=st: self._leads.list_for_workspace(
                workspace_id, status_id=st["id"], created_from=since, created_to=created_to, limit=1
            )[1])
            for st in statuses
        ]
        per_member = []
        for member in members:
            member_id = member["id"]
            per_member += [
                (lambda mid=member_id: self._leads.list_for_workspace(
                    workspace_id, assigned_member_id=mid, created_from=since, created_to=created_to, limit=1
                )[1]),
                calls_count(
                    lambda mid=member_id: self._calls.count_filtered(
                        workspace_id, agent_member_id=mid, since=since_iso, until=until_iso
                    ),
                    "team_productivity_calls",
                ),
                (lambda mid=member_id: self._follow_ups.count_completed(
                    workspace_id, assigned_member_id=mid, since=since_iso, until=until_iso
                )),
            ]
        results = _run_all(fixed + per_status + per_member)
        fixed_results = results[: len(fixed)]
        status_counts = results[len(fixed) : len(fixed) + len(per_status)]
        member_counts = results[len(fixed) + len(per_status) :]

        leads_created, converted = fixed_results[9], fixed_results[10]
        summary = {
            "total_active_leads": fixed_results[0],
            "new_leads": fixed_results[6],
            "customers": fixed_results[1],
            "pending_follow_ups": fixed_results[2],
            "overdue_follow_ups": fixed_results[7],
            "completed_follow_ups": fixed_results[3],
            "total_calls": fixed_results[4],
            "todays_calls": fixed_results[8],
            "unread_notifications": fixed_results[5],
            "range": range_key,
            "leads_created_in_range": leads_created,
            "converted_leads_in_range": converted,
            "conversion_rate": (converted / leads_created) if leads_created > 0 else 0.0,
            "calls_connected_in_range": fixed_results[11],
            "calls_completed_in_range": fixed_results[12],
            "completed_follow_ups_in_range": fixed_results[13],
            # Pipeline distribution: of the leads created in the window, how many sit in each stage.
            "leads_by_status": [{"status": st, "count": c} for st, c in zip(statuses, status_counts)],
            "team_productivity": self._productivity_rows(members, member_counts),
        }
        if skipped:
            # Only present when a calls count timed out, so a healthy response is unchanged.
            summary["partial"] = True
        return summary

    def get_funnel(
        self, workspace_id: UUID, *, date_from: date | None = None, date_to: date | None = None
    ) -> dict[str, int]:
        """Distinct-lead funnel: leads allocated, called, connected, then those sitting in the
        Interested / Converted / Not interested statuses. A date window (UTC days, both ends included)
        limits leads by creation date and calls by start time."""
        since = until = created_to = None
        if date_from is not None or date_to is not None:
            start = date_from or date_to
            end = date_to or date_from
            if end < start:
                raise ValidationError("date_to must not be before date_from.")
            since = datetime.combine(start, datetime.min.time(), tzinfo=timezone.utc)
            until = datetime.combine(end, datetime.min.time(), tzinfo=timezone.utc) + timedelta(days=1)
            created_to = until - timedelta(microseconds=1)
        since_iso, until_iso = _iso_or_none(since), _iso_or_none(until)

        statuses, fields = _run_all(
            [
                lambda: self._statuses.list_for_workspace(workspace_id),
                lambda: CustomFieldRepository(self._client).list_for_workspace(workspace_id),
            ]
        )
        by_name = {str(st.get("name", "")).strip().lower(): st for st in statuses}
        status_field = next((f for f in fields if f.get("code") == "status"), None)

        def lead_total(status_name: str, answer_code: str | None):
            """Distinct leads sitting in the lead status called `status_name`, plus (when `answer_code`
            is given) leads whose after-call "Status" answer is that option; limited to the window."""

            def run() -> int:
                ids: set[str] = set()
                status = by_name.get(status_name)
                if status is not None:
                    rows, total = self._leads.list_for_workspace(
                        workspace_id, status_id=status["id"], created_from=since, created_to=created_to, limit=1000
                    )
                    if answer_code is None:
                        return total
                    ids.update(row["id"] for row in rows)
                if answer_code is not None and status_field is not None:
                    answered = self._values.lead_ids_with_value(workspace_id, status_field["id"], answer_code)
                    if since is None:
                        ids.update(answered)
                    else:
                        # Keep only the answered leads created inside the window.
                        pool = sorted(answered - ids)
                        for i in range(0, len(pool), 200):
                            chunk = pool[i : i + 200]
                            rows, _ = self._leads.list_for_workspace(
                                workspace_id, lead_id_in=chunk, created_from=since, created_to=created_to, limit=len(chunk)
                            )
                            ids.update(row["id"] for row in rows)
                return len(ids)

            return run

        allocated, interested, converted, not_interested, called, connected = _run_all(
            [
                lambda: self._leads.list_for_workspace(workspace_id, created_from=since, created_to=created_to, limit=1)[1],
                lead_total("interested", "interested"),
                lead_total("converted", None),
                lead_total("not interested", "not_interested"),
                lambda: len(self._calls.list_called_lead_ids(workspace_id, since=since_iso, until=until_iso)),
                lambda: len(
                    self._calls.list_called_lead_ids(
                        workspace_id, since=since_iso, until=until_iso, states=["CONNECTED", "ENDED"]
                    )
                ),
            ]
        )
        return {
            "allocated": allocated,
            "called": called,
            "connected": connected,
            "interested": interested,
            "converted": converted,
            "not_interested": not_interested,
        }

    @staticmethod
    def _productivity_rows(members: list[dict[str, Any]], counts: list[int]) -> list[dict[str, Any]]:
        """Per-member productivity (Phase 17). No manager-only gate here: every count ran through
        this request's own RLS-scoped client, so a team_mate's counts for every OTHER member come
        back zero automatically; dropping all-zero rows turns that into "a team_mate only ever sees
        their own row" without this code ever branching on role."""
        rows: list[dict[str, Any]] = []
        for i, member in enumerate(members):
            leads_count, calls_count, completed_count = counts[i * 3 : i * 3 + 3]
            if leads_count == 0 and calls_count == 0 and completed_count == 0:
                continue
            rows.append(
                {
                    "member": {"id": member["id"], "full_name": member.get("full_name")},
                    "leads_count": leads_count,
                    "calls_count": calls_count,
                    "completed_follow_ups_count": completed_count,
                }
            )
        return rows

    # ---- recent activity (§"Backend") ----

    def get_recent_activity(self, workspace_id: UUID, *, limit: int, offset: int) -> tuple[list[dict[str, Any]], int]:
        """Same bounded-window merge-and-sort strategy as
        `CustomerService.get_timeline` (Phase 8) — see that method's own
        docstring for why it's correct and why it's a fixed number of
        queries regardless of table size — just workspace-wide instead
        of scoped to one lead, and with `notifications` added as a sixth
        source (Phase 8's timeline predates Phase 10's notifications
        feature, so it never included them).

        Reuses `CustomerService`'s own item-formatting static methods
        (`_call_item`, `_follow_up_item`, `_interaction_item`,
        `_allocation_item`) instead of re-implementing the same
        summary-string logic a second time — Phase 11's own "reuse
        instead of duplicating logic" rule. Only `notifications`, which
        Phase 8 never had, gets a new formatter here.
        """
        recipient_member_id = self._current_member_id(workspace_id)
        window = offset + limit

        # Nine independent reads: side by side instead of one after another.
        (
            (calls, calls_total),
            follow_ups,
            interactions,
            allocations,
            (notifications, notifications_total),
            (_, follow_ups_total),
            interactions_total,
            allocations_total,
        ) = _run_all(
            [
                # A timed-out calls read just leaves calls out of the feed instead of failing it.
                _degrade_on_timeout(
                    lambda: self._calls.list_for_workspace(workspace_id, limit=window, offset=0),
                    ([], 0),
                    [],
                    "recent_activity_calls",
                ),
                lambda: self._follow_ups.list_recent_for_workspace(workspace_id, limit=window),
                lambda: self._interactions.list_recent_for_workspace(workspace_id, limit=window),
                lambda: self._allocations.list_recent_for_workspace(workspace_id, limit=window),
                lambda: self._notifications.list_for_workspace(workspace_id, recipient_member_id, limit=window, offset=0),
                lambda: self._follow_ups.list_for_workspace(workspace_id, limit=1),
                lambda: self._interactions.count_for_workspace(workspace_id),
                lambda: self._allocations.count_for_workspace(workspace_id),
            ]
        )

        # follow_ups/interactions/allocations don't have their own
        # `list_for_workspace`-with-count method the way calls does
        # (list_recent_for_workspace, added just above, is
        # bounded-window-only, matching its lead-scoped sibling) — reuse
        # the existing `list_for_workspace(limit=1)` trick for follow-ups'
        # total, and the count_for_workspace() added alongside
        # list_recent_for_workspace for interactions/allocations.

        total = calls_total + follow_ups_total + interactions_total + allocations_total + notifications_total

        items: list[dict[str, Any]] = []
        items += [CustomerService._call_item(r) for r in calls]
        items += [CustomerService._follow_up_item(r) for r in follow_ups]
        items += [CustomerService._interaction_item(r) for r in interactions]
        items += [CustomerService._allocation_item(r) for r in allocations]
        items += [self._notification_item(r) for r in notifications]

        actor_ids = {i["_actor_id"] for i in items if i.get("_actor_id")}
        member_names = self._members.map_names(workspace_id, list(actor_ids))
        for item in items:
            actor_id = item.pop("_actor_id", None)
            item["actor_member"] = {"id": actor_id, "full_name": member_names.get(actor_id)} if actor_id else None

        items.sort(key=lambda i: i["occurred_at"], reverse=True)
        page = items[offset : offset + limit]
        return page, total

    @staticmethod
    def _notification_item(row: dict[str, Any]) -> dict[str, Any]:
        """The one source `CustomerService.get_timeline` (Phase 8) never
        had — notifications didn't exist until Phase 10 — so this is the
        only item formatter that isn't reused from there. No actor: a
        notification's `recipient_member_id` is always "me" (RLS-scoped),
        and it carries no separate "who caused this" field the way
        calls/follow-ups/allocations do."""
        return {
            "id": f"notification:{row['id']}",
            "type": "notification",
            "occurred_at": _parse(row["created_at"]),
            "_actor_id": None,
            "summary": row.get("title") or "Notification",
            "details": {"body": row.get("body"), "notification_type": row.get("type"), "is_read": row.get("is_read")},
        }

    # ---- helpers ----

    def _current_member_id(self, workspace_id: UUID) -> str:
        result = self._client.rpc("current_member_id", {"p_workspace_id": str(workspace_id)}).execute()
        member_id = result.data
        if not member_id:
            raise ValidationError("Could not resolve your workspace membership.")
        return member_id

    def _default_status_id(self, workspace_id: UUID) -> str | None:
        statuses = self._statuses.list_for_workspace(workspace_id)
        default_status = next((s for s in statuses if s.get("is_default")), None)
        return default_status["id"] if default_status else None


_parse = parse_supabase_datetime
