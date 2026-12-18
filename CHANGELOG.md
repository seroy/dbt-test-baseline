# Changelog

## 0.1.0 (unreleased)

- Baseline (known failing rows) for dbt data tests, configured with `meta.baseline`.
- Dispatch override of `get_test_sql`: baselined tests count only new rows.
- `on_run_end` hook: per-test inbox tables (`<schema>_dbt_test__inbox`) with only new rows,
  resolved tracking in baseline tables (`<schema>_dbt_test__baseline`).
- Operations: `add`, `remove`, `prune`, `sync`, `refresh`, `status`.
- The key is always explicit (`meta.baseline: [columns]`); `baseline: true` is rejected.
- Baseline tables hold the test output columns plus `baseline_*` bookkeeping columns; keys are compared column by column, no adapter-specific SQL.
- Status views (`<schema>_dbt_test__status`): audit rows with baseline columns and `baseline_status`
  (new / baselined / expired / resolved); disable with `dbt_test_baseline_status_view: false`.
- Warning when baselined rows no longer fail, until they are pruned.
- `added_by`: argument, then env `DBT_TEST_BASELINE_USER`, then env `USER`, then `target.user`.
- `dbt-test-baseline` command line wrapper (`cli/`) for the operations.
- Adapters: Postgres, DuckDB. Engines: dbt v1 (dbt-core >= 1.10) and dbt v2.
