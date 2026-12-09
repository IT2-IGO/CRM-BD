import threading
import time

import pytest

from app.core.singleflight import SingleFlight


def test_a_second_call_within_the_ttl_reuses_the_result():
    calls = []
    flight = SingleFlight(ttl_seconds=5.0)

    first = flight.run("k", lambda: calls.append(1) or "result")
    second = flight.run("k", lambda: calls.append(1) or "other")

    assert first == second == "result"
    assert len(calls) == 1


def test_a_call_after_the_ttl_runs_again():
    now = [0.0]
    calls = []
    flight = SingleFlight(ttl_seconds=5.0, clock=lambda: now[0])

    flight.run("k", lambda: calls.append(1) or "a")
    now[0] = 5.1
    result = flight.run("k", lambda: calls.append(1) or "b")

    assert result == "b"
    assert len(calls) == 2


def test_different_keys_never_share():
    flight = SingleFlight(ttl_seconds=5.0)

    assert flight.run(("ws", "alice"), lambda: "alice's data") == "alice's data"
    assert flight.run(("ws", "bob"), lambda: "bob's data") == "bob's data"


def test_overlapping_identical_calls_run_the_work_once():
    started = threading.Event()
    release = threading.Event()
    runs = []

    def slow():
        runs.append(1)
        started.set()
        release.wait(5)
        return "shared"

    flight = SingleFlight(ttl_seconds=0.0)  # nothing is reused afterwards: only the overlap is shared
    results: list[str] = []
    threads = [threading.Thread(target=lambda: results.append(flight.run("k", slow))) for _ in range(5)]

    threads[0].start()
    assert started.wait(5)
    for t in threads[1:]:
        t.start()
    time.sleep(0.1)  # let the others reach the wait
    release.set()
    for t in threads:
        t.join(5)

    assert results == ["shared"] * 5
    assert len(runs) == 1


def test_an_error_is_shared_with_the_waiters_but_never_kept():
    started = threading.Event()
    release = threading.Event()

    def failing():
        started.set()
        release.wait(5)
        raise ValueError("boom")

    flight = SingleFlight(ttl_seconds=5.0)
    errors: list[BaseException] = []

    def call():
        try:
            flight.run("k", failing)
        except BaseException as e:  # noqa: BLE001
            errors.append(e)

    leader = threading.Thread(target=call)
    leader.start()
    assert started.wait(5)
    waiter = threading.Thread(target=call)
    waiter.start()
    time.sleep(0.1)
    release.set()
    leader.join(5)
    waiter.join(5)

    assert len(errors) == 2 and all(isinstance(e, ValueError) for e in errors)
    # The failure is not remembered: the next call runs again and can succeed.
    assert flight.run("k", lambda: "recovered") == "recovered"


def test_an_error_from_a_single_call_propagates():
    flight = SingleFlight(ttl_seconds=5.0)

    with pytest.raises(RuntimeError):
        flight.run("k", lambda: (_ for _ in ()).throw(RuntimeError("nope")))
