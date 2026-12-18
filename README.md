# dbt_test_baseline

**Baseline for dbt data tests: accept the failing rows you know about, get alerted only about new ones.**

Like [mypy-baseline](https://github.com/orsinium-labs/mypy-baseline), but for `dbt test`.

Some tests fail on historical data that can no longer be fixed. The usual workarounds hide real problems:

- `error_if: ">100"` stays green when an old row gets fixed and a new bad row appears in the same run.
- `severity: warn` stops alerting on anything.
- A `where` clause with a list of ids only covers the rows someone remembered to add.

`dbt_test_baseline` keeps a **baseline**: a per-test table of failing rows, identified by a key, that are known and accepted, with a reason and tags.

- A baselined test **fails only on rows that are not in the baseline**. `warn_if`, `error_if` and `fail_calc` work as usual, applied to the new rows.
- The new rows land in an **inbox** table, ready to alert on (Metabase, Slack) without any filtering.
- Every failing row is still in dbt's own audit table, so nothing is hidden.
- When a baselined row stops failing, it is marked **resolved**, and every run warns until it is pruned from the baseline.
- A **status** view shows the whole picture: every failing row with its baseline entry, plus the rows already fixed.

```
dbt test
 ├─ <schema>_dbt_test__audit.<test>      every failing row (dbt's own --store-failures table)
 ├─ <schema>_dbt_test__inbox.<test>      new rows only = audit − baseline  → alert on this
 ├─ <schema>_dbt_test__baseline.<test>   accepted rows: reason, tags, who/when, resolved_at
 └─ <schema>_dbt_test__status.<test>     view: audit + baseline columns + new / baselined / expired / resolved
```

It is built on public dbt extension points only: macro dispatch, `meta`, an `on-run-end` hook and `run-operation`. It does not override materializations, and it works on **dbt v1 (dbt-core)** and **dbt v2**.

## 📦 Installation

```yaml
# packages.yml
packages:
  - git: "https://github.com/<owner>/dbt_test_baseline.git"
    revision: 0.1.0
```

Wire it into `dbt_project.yml` once:

```yaml
dispatch:
  - macro_namespace: dbt
    search_order: ["<your_project_name>", "dbt_test_baseline", "dbt"]

on-run-end:
  - "{{ dbt_test_baseline.on_run_end(results) }}"
```

- `dispatch` lets the package count only new rows. It overrides dbt's `get_test_sql` and passes tests without a baseline through unchanged.
- `on-run-end` builds the inbox tables and tracks resolved rows.

## 🏷️ Marking tests as baselined

A test opts in with `meta.baseline`, and it must store its failures (`store_failures: true`).

`meta.baseline` is the **key**: one or more columns of the test *output* whose values identify a failing row. The package uses the key to match a failing row with its baseline entry. For a test that returns rows of `orders`, the key is `order_id`: the baseline remembers "order 12 is a known problem", and the row of order 12 does not count as new on later runs, while any other order does. Pick columns that stay stable between runs, usually the primary key of the tested model.

**Singular test:**

```sql
-- tests/orders_amount_matches_payments.sql
{{ config(meta={'baseline': ['order_id']}, store_failures=true) }}

select order_id, amount,
       credit_card_amount + coupon_amount + bank_transfer_amount + gift_card_amount as paid
from {{ ref('orders') }}
where amount <> credit_card_amount + coupon_amount + bank_transfer_amount + gift_card_amount
```

**Generic test that returns rows of the model**, such as `not_null` (with `store_failures` it stores whole rows) or [`dbt_utils.expression_is_true`](https://github.com/dbt-labs/dbt-utils#expression_is_true-source):

```yaml
models:
  - name: orders
    data_tests:
      - dbt_utils.expression_is_true:
          arguments:
            expression: "amount >= 0"
          config:
            meta: {baseline: [order_id]}
            store_failures: true
    columns:
      - name: customer_id
        data_tests:
          - not_null:
              config:
                meta: {baseline: [order_id]}
                store_failures: true
```

`store_failures` can be set for a whole folder in `dbt_project.yml` (`data_tests: <project>: <folder>: +store_failures: true`). The key cannot: it depends on what each test returns.

Every form of `meta.baseline`:

```yaml
baseline: order_id                    # single-column key
baseline: [order_id, payment_method]  # composite key
```

The baseline and inbox tables are named after the test, like dbt's audit table. **Give a baselined generic test an explicit `name`**: dbt's generated names contain a hash of the test arguments, so changing an argument would otherwise start a new, empty baseline.

```yaml
      - dbt_utils.expression_is_true:
          name: orders_amount_is_not_negative
```

### 🎯 Which tests fit

A baseline makes sense when the test returns **one row per problem record**: singular tests, `not_null`, `dbt_utils.expression_is_true` and similar tests over model rows.

Tests that return an **aggregate** are not a good fit, and the package has no special support for them:

- `unique` returns `unique_field, n_records`: one row per duplicated value.
- `accepted_values` returns `value_field, n_records`: one row per unexpected value.
- `relationships` returns only `from_field`, the dangling foreign key values, with no key of the row they come from.

Write a singular test that returns the offending rows with their key instead.

## 🔄 Workflow

The examples use the `dbt-test-baseline` command line wrapper (see *Command line wrapper* below); every command has a plain `dbt run-operation` equivalent.

```bash
# 1. Run tests as usual. New failing rows end up in the inbox, and the test fails.
dbt test -s orders_amount_matches_payments

# 2. Triage the inbox. Accept specific rows with a reason:
dbt-test-baseline add orders_amount_matches_payments 12 57 \
  --reason "historical data, cannot be fixed" --tag legacy

# ...or accept the whole current state (the first adoption of a test):
dbt-test-baseline sync orders_amount_matches_payments --reason "initial baseline"

# 3. Next runs fail only on rows that are not in the baseline.
dbt test -s orders_amount_matches_payments

# 4. When a baselined row stops failing, the run prints a warning, like mypy-baseline:
#    the fixed row must leave the baseline, or it stays accepted if it breaks again.
dbt-test-baseline prune orders_amount_matches_payments
```

## ⌨️ Command line wrapper

`dbt run-operation` takes arguments only as YAML in `--args`. The `dbt-test-baseline` wrapper turns ordinary command line arguments into that YAML and runs dbt, so it works with dbt v1 and v2 alike.

```bash
uv tool install dbt-test-baseline     # or run it once: uvx dbt-test-baseline status
```

It is a separate Python package (published to PyPI from `cli/` of this repository), released together with the dbt package under the same version.

| wrapper | the same with dbt |
|---|---|
| `dbt-test-baseline add my_test 12 57 --reason "legacy" --tag legacy` | `dbt run-operation dbt_test_baseline.add --args '{test: my_test, keys: [12, 57], reason: legacy, tags: [legacy]}'` |
| `dbt-test-baseline add my_test order_id=12,line=3` | `... --args '{test: my_test, keys: [{order_id: 12, line: 3}]}'` |
| `dbt-test-baseline remove my_test --where "baseline_reason like '%tmp%'"` | `dbt run-operation dbt_test_baseline.remove --args '{test: my_test, where: "baseline_reason like ''%tmp%''"}'` |
| `dbt-test-baseline status --target prod` | `dbt run-operation dbt_test_baseline.status --target prod` |

- **Keys:** integers, decimals and `null` are typed, anything else is a string. `--string-keys` keeps every value except `null` a string (`0012` stays `0012`). A composite key is `col=value,col=value`.
- **dbt options:** `--target`/`-t`, `--profile`, `--project-dir`, `--profiles-dir` and `--vars` are passed to dbt. Anything else for dbt goes after `--`.
- **dbt executable:** `dbt` from `PATH`, or `--dbt-bin` / `$DBT_BIN`. `--dry-run` prints the dbt command without running it.

## 🛠️ Operations

All operations take `test` as a test name or `unique_id`. Where `test` is optional, leaving it out means every baselined test.

| operation | arguments | what it does |
|---|---|---|
| `add` | `test`, `keys`, `where`, `reason`, `tags`, `expires_at`, `added_by` | Moves rows from the inbox into the baseline. `keys` are scalars for a single-column key, or dicts / lists for a composite key (`[{a: 1, b: x}]`, `[[1, x]]`). `where` is an extra SQL predicate over the test output columns. With neither, the whole inbox is added. `expires_at` snoozes the rows: after that time they count as new again. For `added_by`, see *Tables*. |
| `remove` | `test`, `keys`, `where`, `all` | Deletes baseline entries; they show up in the inbox on the next run. `where` is a predicate over the baseline columns, for example `"baseline_reason like '%tmp%'"`. |
| `prune` | `test?` | Deletes resolved entries. |
| `sync` | `test?`, `reason`, `tags`, `added_by` | Like `mypy-baseline sync`: `add` the whole inbox, then `prune`. |
| `refresh` | `test?` | Rebuilds inboxes, resolved markers and status views from the existing audit tables, without running tests. |
| `status` | `test?` | A table per test: `failing` rows, `new` rows (inbox), `baselined` rows, active baseline `entries`, `resolved` and `expired` entries. |

## 🗄️ Tables

Schemas follow dbt's `<schema>_dbt_test__audit` convention. They are built with `generate_schema_name('dbt_test__baseline' | 'dbt_test__inbox' | 'dbt_test__status', test)`, so a custom `generate_schema_name` is respected. Override them with vars, for example to let every developer's target share the production baseline:

```yaml
vars:
  dbt_test_baseline_schema: analytics_dbt_test__baseline
  dbt_test_baseline_inbox_schema: analytics_dbt_test__inbox
  dbt_test_baseline_status_schema: analytics_dbt_test__status
```

**`<schema>_dbt_test__baseline.<test>`** has the same columns as the audit table (the test output), plus bookkeeping columns. It is created by the first `add` / `sync`. If the test output gains columns later, `add` adds them to the table.

| column | |
|---|---|
| *test output columns* | the failing row as it was when it was accepted |
| `baseline_reason` | why the row is accepted |
| `baseline_tags` | tags, as a JSON array |
| `baseline_added_at`, `baseline_added_by` | when and by whom (see below) |
| `baseline_expires_at` | optional snooze deadline |
| `baseline_last_seen_at` | last run in which the row still failed |
| `baseline_resolved_at` | set when the row stops failing, cleared if it fails again |

`baseline_added_by` is the first of: the `added_by` argument of `add` / `sync` (`--added-by` in the wrapper), the `DBT_TEST_BASELINE_USER` environment variable, the `USER` environment variable, the database user of the dbt target.

**`<schema>_dbt_test__inbox.<test>`** holds the columns of the test output plus `baseline_first_seen_at`, the first run in which the row appeared and was not baselined. It is rebuilt on every run of the test. An empty inbox means everything is triaged.

**`<schema>_dbt_test__status.<test>`** is a view with the whole picture: every row of the audit table with `baseline_reason`, `baseline_tags`, `baseline_added_at`, `baseline_added_by`, `baseline_expires_at`, plus the baseline rows the test no longer returns. `baseline_status` tells them apart:

| `baseline_status` | |
|---|---|
| `new` | failing, not in the baseline (also in the inbox) |
| `baselined` | failing, accepted by the baseline |
| `expired` | failing, its baseline entry has expired (also in the inbox) |
| `resolved` | in the baseline, but no longer failing: prune it |

The view is rebuilt on every run of the test and by `add`. It uses only portable SQL and dbt's own `create view`, so it works on any adapter. Turn it off with a var:

```yaml
vars:
  dbt_test_baseline_status_view: false
```

### 🚨 Alerting (Metabase etc.)

Alert when the inbox table has any rows: `select count(*) from <schema>_dbt_test__inbox.<test>` returns a non-zero count. Show the rows themselves, ordered by `baseline_first_seen_at`.

For a dashboard of every problem, new, accepted or fixed, use the status view:

```sql
select baseline_status, count(*)
from <schema>_dbt_test__status.<test>
group by baseline_status
```

## 🧩 Compatibility

| | Postgres | DuckDB | other adapters |
|---|---|---|---|
| dbt v1 (dbt-core ≥ 1.10) | ✅ tested | ✅ tested | expected to work: the package uses portable SQL only; not tested yet |
| dbt v2 | ⚠️ Postgres is an experimental adapter in v2; v2.0.20 crashes when connecting, before any package code runs | ✅ tested | same |

The integration suite runs the same scenarios on every combination: the dbt CLI is driven as a subprocess.

## ⚠️ Caveats

- **Key columns are compared with `=`**, with `null` matching `null`. If the type of a key column changes, old baseline entries may stop matching or the comparison may fail; re-create the baseline with `remove` + `sync`.
- **A `limit` on a test** truncates the audit table, so resolved tracking is skipped for that test.
- **If your project already overrides `get_test_sql`**, your override wins over the package. Call `dbt_test_baseline.default__get_test_sql` from it.
- **Baselined tests need `store_failures`.** Without it the test raises a clear compile error.
- **Rows in the baseline are known, not hidden**: they stay in the audit table. Use tags and the reason to keep the baseline reviewable, and `expires_at` for "fix later" items.

## 🧑‍💻 Development

```bash
just setup      # .venv with dbt-core + adapters, .venv-v2 with dbt v2
just up         # Postgres in docker
just test-all   # CLI unit tests + scenarios on v1/postgres, v1/duckdb, v2/duckdb
just check-package
just cli-install  # install the local cli/ as the `dbt-test-baseline` command (editable)
just cli-build    # build the CLI wheel and sdist into dist/
```

Only `macros/` ships with the dbt package. `cli/` is the command line wrapper, a separate Python package. `integration_tests/` is a separate dbt project, it is never parsed by consumers, and `.gitattributes` keeps both out of `git archive` tarballs.

Releases:

- **dbt package**: push a plain `X.Y.Z` tag (matching `version` in `dbt_project.yml`); dbt Hub picks it up.
- **CLI**: bump `version` in `cli/pyproject.toml` and push a `cli-vX.Y.Z` tag. The `release-cli` workflow runs CI, builds and publishes to PyPI with trusted publishing. Running the workflow manually publishes to TestPyPI.
