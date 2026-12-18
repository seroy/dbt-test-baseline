"""End-to-end scenarios; run on every engine / adapter combination of the matrix."""

import time

import pytest

AUDIT, INBOX, BASELINE, STATUS = "_dbt_test__audit", "_dbt_test__inbox", "_dbt_test__baseline", "_dbt_test__status"

ORDERS = [
    {"id": 1, "code": "A", "status": "ok", "amount": 10},
    {"id": 2, "code": "B", "status": "bad", "amount": 20},
    {"id": 3, "code": "B", "status": "bad", "amount": None},
]


def orders(*changes):
    """Default orders with some rows replaced / added: orders({'id': 2, 'status': 'ok'})."""
    rows = {r["id"]: dict(r) for r in ORDERS}
    for change in changes:
        rows.setdefault(change["id"], {"id": change["id"], "code": f"C{change['id']}", "status": "ok", "amount": 1})
        rows[change["id"]].update(change)
    return {"orders": list(rows.values())}


def test_tests_without_baseline_are_untouched(dbt):
    res = dbt.build()
    assert res.status("not_null_orders_id") == "pass"
    assert res.status("accepted_values_orders_status__ok") == "fail"
    assert res.failures("accepted_values_orders_status__ok") == 1
    assert not dbt.exists(INBOX, "accepted_values_orders_status__ok")


def test_first_run_everything_is_new(dbt):
    res = dbt.build()
    assert res.failures("orders_bad_status") == 2
    assert dbt.ids("select id from {s}%s.orders_bad_status" % AUDIT) == [2, 3]
    assert dbt.ids("select id from {s}%s.orders_bad_status" % INBOX) == [2, 3]
    assert not dbt.exists(BASELINE, "orders_bad_status")


def test_add_keys_then_only_new_rows_fail(dbt):
    dbt.build()
    dbt.op("add", test="orders_bad_status", keys=[2], reason="legacy import", tags=["legacy", "2024"])

    # `add` moves the rows out of the inbox right away
    assert dbt.ids("select id from {s}%s.orders_bad_status" % INBOX) == [3]
    # the baseline row is the test output row plus bookkeeping columns
    id_, status, reason, tags = dbt.query(
        "select id, status, baseline_reason, baseline_tags from {s}%s.orders_bad_status" % BASELINE)[0]
    assert (id_, status, reason) == (2, "bad", "legacy import")
    assert "legacy" in tags and "2024" in tags

    res = dbt.test("orders_bad_status")
    assert res.status("orders_bad_status") == "fail"
    assert res.failures("orders_bad_status") == 1
    # the audit table still holds every failing row, the inbox only the new one
    assert dbt.ids("select id from {s}%s.orders_bad_status" % AUDIT) == [2, 3]
    assert dbt.ids("select id from {s}%s.orders_bad_status" % INBOX) == [3]


def test_sync_makes_the_test_green(dbt):
    dbt.build()
    dbt.op("sync", test="orders_bad_status", reason="initial baseline")
    res = dbt.test("orders_bad_status")
    assert res.status("orders_bad_status") == "pass"
    assert res.failures("orders_bad_status") == 0
    assert dbt.ids("select id from {s}%s.orders_bad_status" % INBOX) == []
    assert dbt.ids("select id from {s}%s.orders_bad_status" % AUDIT) == [2, 3]


def test_new_row_lands_in_inbox_and_keeps_first_seen(dbt):
    dbt.build()
    dbt.op("sync", test="orders_bad_status")
    data = orders({"id": 4, "status": "bad"})
    res = dbt.build(vars=data)
    assert res.failures("orders_bad_status") == 1
    assert dbt.ids("select id from {s}%s.orders_bad_status" % INBOX) == [4]
    first_seen = dbt.query("select baseline_first_seen_at from {s}%s.orders_bad_status" % INBOX)[0][0]

    time.sleep(1)
    dbt.test("orders_bad_status", vars=data)
    assert dbt.query("select baseline_first_seen_at from {s}%s.orders_bad_status" % INBOX)[0][0] == first_seen


def test_fixed_row_is_resolved_then_pruned(dbt):
    dbt.build()
    dbt.op("sync", test="orders_bad_status")
    res = dbt.build(vars=orders({"id": 2, "status": "ok"}))
    assert "1 baselined row(s) no longer fail" in res.output
    resolved = dict(dbt.query(
        "select id, baseline_resolved_at is not null from {s}%s.orders_bad_status" % BASELINE))
    assert resolved == {2: True, 3: False}

    # failing again before the prune clears the resolved marker
    dbt.build()
    assert dbt.query("select count(*) from {s}%s.orders_bad_status where baseline_resolved_at is not null" % BASELINE)[0][0] == 0

    dbt.build(vars=orders({"id": 2, "status": "ok"}))
    dbt.op("prune", test="orders_bad_status")
    assert dbt.ids("select id from {s}%s.orders_bad_status" % BASELINE) == [3]
    assert "no longer fail" not in dbt.build(vars=orders({"id": 2, "status": "ok"})).output


def test_expired_entries_count_as_new(dbt):
    dbt.build()
    dbt.op("add", test="orders_bad_status", keys=[2], expires_at="2000-01-01")
    dbt.op("add", test="orders_bad_status", keys=[3], expires_at="2999-01-01")
    res = dbt.test("orders_bad_status")
    assert res.failures("orders_bad_status") == 1
    assert dbt.ids("select id from {s}%s.orders_bad_status" % INBOX) == [2]


def test_composite_key_with_null(dbt):
    dbt.build()
    dbt.op("add", test="pairs_composite", keys=[{"a": 2, "b": None}])
    res = dbt.test("pairs_composite")
    assert res.failures("pairs_composite") == 1
    assert dbt.ids("select a from {s}%s.pairs_composite" % INBOX) == [1]
    dbt.op("add", test="pairs_composite", keys=[[1, "x"]])
    assert dbt.test("pairs_composite").status("pairs_composite") == "pass"


def test_generic_test_with_explicit_key(dbt):
    dbt.build()
    assert dbt.ids("select id from {s}%s.not_null_orders_amount" % INBOX) == [3]
    dbt.op("sync", test="not_null_orders_amount")
    assert dbt.ids("select id from {s}%s.not_null_orders_amount" % BASELINE) == [3]
    assert dbt.test("not_null_orders_amount").status("not_null_orders_amount") == "pass"


def test_key_is_never_inferred(dbt):
    res = dbt.run("build", vars={"include_baseline_true": True}, check=False)
    assert "never inferred" in res.output


def test_thresholds_apply_to_new_rows_only(dbt):
    res = dbt.build()
    assert res.status("orders_bad_status_threshold") == "fail"  # 2 new > 1
    dbt.op("add", test="orders_bad_status_threshold", keys=[2])
    res = dbt.test("orders_bad_status_threshold")
    assert res.status("orders_bad_status_threshold") == "warn"  # 1 new: warn_if > 0, error_if > 1
    assert res.failures("orders_bad_status_threshold") == 1


def test_remove(dbt):
    dbt.build()
    dbt.op("sync", test="orders_bad_status", reason="tmp")
    dbt.op("remove", test="orders_bad_status", keys=[3])
    assert dbt.test("orders_bad_status").failures("orders_bad_status") == 1
    dbt.op("remove", test="orders_bad_status", where="baseline_reason = 'tmp'")
    assert dbt.test("orders_bad_status").failures("orders_bad_status") == 2
    assert dbt.op("remove", test="orders_bad_status", check=False).returncode != 0  # nothing selected


def test_limit_disables_resolved_tracking(dbt):
    dbt.build()
    dbt.op("sync", test="orders_limited")
    dbt.build(vars=orders({"id": 2, "status": "ok"}, {"id": 3, "status": "ok"}))
    assert dbt.query("select count(*) from {s}%s.orders_limited where baseline_resolved_at is not null" % BASELINE)[0][0] == 0


def test_status_and_refresh(dbt):
    dbt.build()
    dbt.op("add", test="orders_bad_status", keys=[2])
    status = dbt.op("status").output
    assert "orders_bad_status" in status
    dbt.op("refresh", test="orders_bad_status")
    assert dbt.ids("select id from {s}%s.orders_bad_status" % INBOX) == [3]


def test_sync_all_tests(dbt):
    dbt.build()
    dbt.op("sync", reason="everything known")
    res = dbt.test()
    for name in ("orders_bad_status", "orders_bad_status_threshold", "pairs_composite",
                 "not_null_orders_amount", "orders_limited", "orders_shape_changes"):
        assert res.status(name) == "pass", name
    assert res.status("accepted_values_orders_status__ok") == "fail"  # not baselined


def test_baseline_requires_store_failures(dbt):
    res = dbt.build(vars={"include_misconfigured": True})
    assert res.status("misconfigured_no_store_failures") == "error"
    assert "store_failures" in res.results["misconfigured_no_store_failures"]["message"]


def test_unknown_or_ambiguous_test_name(dbt):
    res = dbt.op("add", test="no_such_test", check=False)
    assert "not found" in res.output


def test_test_output_gains_a_column(dbt):
    dbt.build()
    dbt.op("sync", test="orders_shape_changes")
    data = {**orders({"id": 4, "status": "bad", "amount": 40}), "extra_column": True}
    res = dbt.build(vars=data)
    assert res.failures("orders_shape_changes") == 1
    dbt.op("add", test="orders_shape_changes", keys=[4])
    assert dict(dbt.query("select id, amount from {s}%s.orders_shape_changes" % BASELINE)) == {2: None, 3: None, 4: 40}
    assert dbt.test("orders_shape_changes", vars=data).status("orders_shape_changes") == "pass"


def status_of(dbt, test="orders_bad_status"):
    return dict(dbt.query("select id, baseline_status from {s}%s.%s" % (STATUS, test)))


def test_status_view_shows_the_whole_picture(dbt):
    dbt.build()
    assert status_of(dbt) == {2: "new", 3: "new"}

    dbt.op("add", test="orders_bad_status", keys=[2], reason="legacy")
    # `add` rebuilds the view: the first baseline entry creates the baseline table
    assert status_of(dbt) == {2: "baselined", 3: "new"}
    reason = dbt.query("select baseline_reason from {s}%s.orders_bad_status where id = 2" % STATUS)[0][0]
    assert reason == "legacy"

    dbt.op("add", test="orders_bad_status", keys=[3], expires_at="2000-01-01")
    dbt.build(vars=orders({"id": 2, "status": "ok"}))
    assert status_of(dbt) == {2: "resolved", 3: "expired"}


def test_status_view_can_be_disabled(dbt):
    dbt.build(vars={"dbt_test_baseline_status_view": False})
    assert dbt.exists(INBOX, "orders_bad_status")
    assert not dbt.exists(STATUS, "orders_bad_status")


def test_added_by(dbt):
    dbt.build()
    dbt.op("add", test="orders_bad_status", keys=[2], env={"DBT_TEST_BASELINE_USER": "alice"})
    dbt.op("add", test="orders_bad_status", keys=[3], added_by="bob", env={"DBT_TEST_BASELINE_USER": "alice"})
    assert dict(dbt.query("select id, baseline_added_by from {s}%s.orders_bad_status" % BASELINE)) == {2: "alice", 3: "bob"}


def test_cli(dbt):
    dbt.build()
    dbt.cli("add", "orders_bad_status", "2", "--reason", "legacy import", "--tag", "legacy", "--added-by", "carol")
    reason, tags, added_by = dbt.query(
        "select baseline_reason, baseline_tags, baseline_added_by from {s}%s.orders_bad_status" % BASELINE)[0]
    assert (reason, added_by) == ("legacy import", "carol")
    assert "legacy" in tags
    dbt.cli("add", "pairs_composite", "a=2,b=null")
    assert dbt.ids("select a from {s}%s.pairs_composite" % INBOX) == [1]
    assert "orders_bad_status" in dbt.cli("status").output
    dbt.cli("sync", "--reason", "everything")
    assert dbt.test().status("orders_bad_status") == "pass"
