{#
  Dispatch override of dbt's `get_test_sql`.

  Enable it once in the root project:

    dispatch:
      - macro_namespace: dbt
        search_order: ['<your_project>', 'dbt_test_baseline', 'dbt']

  Tests without `meta.baseline` are delegated untouched to dbt's implementation.
  For baselined tests the failure count (and therefore `fail_calc`, `warn_if`,
  `error_if` and the test status) only considers rows that are NOT in the baseline.
  `--store-failures` is not affected: dbt stores the audit table before calling
  this macro, so it always holds every failing row.
#}
{% macro default__get_test_sql(main_sql, fail_calc, warn_if, error_if, limit) -%}
  {%- set cfg = dbt_test_baseline._baseline_config(model) -%}
  {%- if cfg is none -%}
    {{ return(dbt_test_baseline._builtin_get_test_sql(main_sql, fail_calc, warn_if, error_if, limit)) }}
  {%- endif -%}

  {%- if not should_store_failures() -%}
    {{ exceptions.raise_compiler_error(
        "dbt_test_baseline: test '" ~ model.name ~ "' has meta.baseline but does not store failures. "
        ~ "Set `store_failures: true` for it (e.g. for a whole folder in dbt_project.yml).") }}
  {%- endif -%}

  {%- if dbt_test_baseline._relation_exists(cfg.baseline) -%}
    {%- set filtered -%}
      select dbt_test_baseline_rows.*
      from (
        {{ main_sql }}
        {{ "limit " ~ limit if limit != none }}
      ) dbt_test_baseline_rows
      where not {{ dbt_test_baseline._baselined_predicate(cfg, 'dbt_test_baseline_rows') }}
    {%- endset -%}
    {{ return(dbt_test_baseline._builtin_get_test_sql(filtered, fail_calc, warn_if, error_if, none)) }}
  {%- endif -%}
  {{ return(dbt_test_baseline._builtin_get_test_sql(main_sql, fail_calc, warn_if, error_if, limit)) }}
{%- endmacro %}


{#- dbt's own implementation: adapter-specific one if the adapter ships it, else the default. -#}
{% macro _builtin_get_test_sql(main_sql, fail_calc, warn_if, error_if, limit) %}
  {%- set adapter_impl = dbt.get(adapter.type() ~ '__get_test_sql') if dbt.get is defined else none -%}
  {%- if adapter_impl -%}
    {{ return(adapter_impl(main_sql, fail_calc, warn_if, error_if, limit)) }}
  {%- endif -%}
  {{ return(dbt.default__get_test_sql(main_sql, fail_calc, warn_if, error_if, limit)) }}
{% endmacro %}
