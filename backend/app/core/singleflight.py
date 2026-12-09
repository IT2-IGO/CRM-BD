"""Share one computation between identical, overlapping requests.

The mobile app asks for the same expensive read several times at once: a screen opens, a realtime event
refreshes it, a sync finishes and refreshes it again, and a request that timed out is retried while the
original is still running on the server. Each copy used to do all of the work (the dashboard summary is
about fifty database queries), so a few copies buried the database and every screen ended on "Retry".

`SingleFlight.run(key, producer)` runs `producer` once for a key. A caller arriving while it is running
waits for that run and gets the same result; one arriving shortly after a successful run gets that result
without running anything. Errors are never kept: the next call runs again.

The key must include everything the result depends on, in particular WHO is asking, because each user's
data is limited by row-level security.
"""

import threading
import time
from collections.abc import Callable
from typing import Any, Generic, TypeVar

T = TypeVar("T")

_MAX_ENTRIES = 512


class _Entry:
    __slots__ = ("done", "value", "error", "finished_at")

    def __init__(self) -> None:
        self.done = threading.Event()
        self.value: Any = None
        self.error: BaseException | None = None
        self.finished_at = 0.0


class SingleFlight(Generic[T]):
    def __init__(self, ttl_seconds: float = 5.0, wait_seconds: float = 120.0, clock: Callable[[], float] = time.monotonic):
        self._ttl = ttl_seconds
        self._wait = wait_seconds
        self._clock = clock
        self._lock = threading.Lock()
        self._entries: dict[Any, _Entry] = {}

    def run(self, key: Any, producer: Callable[[], T]) -> T:
        with self._lock:
            entry = self._entries.get(key)
            leader = False
            if entry is not None and entry.done.is_set():
                if entry.error is None and self._clock() - entry.finished_at < self._ttl:
                    return entry.value
                entry = None  # finished with an error, or too old: run again
            if entry is None:
                entry = _Entry()
                self._entries[key] = entry
                leader = True
                self._prune()

        if leader:
            try:
                entry.value = producer()
            except BaseException as e:  # noqa: BLE001 - handed to the waiting callers, then re-raised
                entry.error = e
                raise
            finally:
                entry.finished_at = self._clock()
                entry.done.set()
                if entry.error is not None:
                    with self._lock:
                        if self._entries.get(key) is entry:
                            del self._entries[key]
            return entry.value

        if not entry.done.wait(self._wait):
            # The run is taking far too long: don't hang this caller forever, do the work itself.
            return producer()
        if entry.error is not None:
            raise entry.error
        return entry.value

    def _prune(self) -> None:
        """Called with the lock held. Drops finished entries once the table gets large."""
        if len(self._entries) <= _MAX_ENTRIES:
            return
        now = self._clock()
        for k in [k for k, e in self._entries.items() if e.done.is_set() and now - e.finished_at >= self._ttl]:
            del self._entries[k]
