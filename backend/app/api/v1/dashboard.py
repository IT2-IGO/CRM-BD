import hashlib
import itertools
from typing import Annotated
from uuid import UUID

from datetime import date

from fastapi import APIRouter, Depends, Query
from supabase import Client

from app.api.dependencies import require_workspace_member
from app.core.singleflight import SingleFlight
from app.schemas.customer360 import TimelineResponse
from app.schemas.dashboard import DashboardFunnelOut, DashboardSummaryOut
from app.services.dashboard import DashboardService

# Nested under /workspaces/{workspace_id}/... same as every other feature
# router. Gated on plain workspace membership (require_workspace_member),
# not a specific permission — every role, including team_mate, needs a
# working home-screen dashboard (§"Flutter" — "Integrate Dashboard as the
# authenticated app's main/home screen"), and `reports.read` is NOT
# granted to team_mate (000013_reference_data.sql), so gating on it would
# lock reps out of their own home screen. The underlying data is already
# governed by the existing leads.read/followups.read/calls.read/
# notifications.read permissions (and RLS beneath those regardless), so
# no separate dashboard-specific permission is needed — matches
# list_call_outcomes/list_lead_statuses's existing "plain membership"
# gating for workspace-wide reference reads.
router = APIRouter(tags=["dashboard"])


def _service(client: Client) -> DashboardService:
    return DashboardService(client)


# The app asks for the summary again and again (screen opens, realtime events, finished syncs, retries of
# a request that timed out) and each one is about fifty database queries. Identical requests from the same
# user now share one run, and a successful result is reused for a few seconds. See app/core/singleflight.py.
_summary_flight: SingleFlight[dict] = SingleFlight(ttl_seconds=5.0)
_funnel_flight: SingleFlight[dict] = SingleFlight(ttl_seconds=5.0)
_anonymous = itertools.count()


def _caller_key(client: Client) -> str:
    """Who is asking, as a hash of their token (results are limited per user by row-level security, so
    they must never be shared between users). A client with no token never shares anything."""
    auth = getattr(getattr(client, "options", None), "headers", {}).get("Authorization")
    if not isinstance(auth, str) or not auth:
        return f"anonymous-{next(_anonymous)}"
    return hashlib.sha256(auth.encode()).hexdigest()


@router.get("/workspaces/{workspace_id}/dashboard/summary", response_model=DashboardSummaryOut)
def get_dashboard_summary(
    workspace_id: UUID,
    client: Annotated[Client, Depends(require_workspace_member)],
    range: str = Query(default="all", pattern="^(all|today|this_week|this_month)$"),
    date_from: date | None = Query(default=None),
    date_to: date | None = Query(default=None),
) -> DashboardSummaryOut:
    """`range` (Phase 17 §"Date Range") is optional and defaults to
    `"all"` — omitting it (every pre-Phase-17 client, and every
    pre-Phase-17 test) reproduces the exact Phase 11 response for the
    9 original fields; only the additive Phase 17 fields exist to be
    computed differently per range. Same plain-membership gate as
    before — this is still a read of data the caller can already see,
    not a new capability."""
    summary = _summary_flight.run(
        (workspace_id, _caller_key(client), range, date_from, date_to),
        lambda: _service(client).get_summary(workspace_id, range_key=range, date_from=date_from, date_to=date_to),
    )
    return DashboardSummaryOut(**summary)


@router.get("/workspaces/{workspace_id}/dashboard/funnel", response_model=DashboardFunnelOut)
def get_dashboard_funnel(
    workspace_id: UUID,
    client: Annotated[Client, Depends(require_workspace_member)],
    date_from: date | None = Query(default=None),
    date_to: date | None = Query(default=None),
) -> DashboardFunnelOut:
    """Distinct-lead sales funnel (allocated, called, connected, interested, converted, not interested),
    optionally limited to a custom date range. Same plain-membership gate as the summary."""
    funnel = _funnel_flight.run(
        (workspace_id, _caller_key(client), date_from, date_to),
        lambda: _service(client).get_funnel(workspace_id, date_from=date_from, date_to=date_to),
    )
    return DashboardFunnelOut(**funnel)


@router.get("/workspaces/{workspace_id}/dashboard/recent-activity", response_model=TimelineResponse)
def get_dashboard_recent_activity(
    workspace_id: UUID,
    client: Annotated[Client, Depends(require_workspace_member)],
    limit: int = Query(default=20, ge=1, le=50),
    offset: int = Query(default=0, ge=0),
) -> TimelineResponse:
    """Reuses Phase 8's `TimelineResponse`/`TimelineItemOut` schemas
    unchanged (see app/schemas/dashboard.py's own note) — same shape as
    Customer 360's `GET /customers/{id}/timeline`, just workspace-wide."""
    items, total = _service(client).get_recent_activity(workspace_id, limit=limit, offset=offset)
    return TimelineResponse(items=items, total=total, limit=limit, offset=offset)
