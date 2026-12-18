{#
  `<schema>_dbt_test__status.<test>`: a view with the whole picture of a test.

  Every failing row of the audit table with the baseline bookkeeping columns, plus the
  baseline rows that no longer fail. `baseline_status` is one of:
    new        failing, not in the baseline (also in the inbox)
    baselined  failing, accepted by an active baseline entry
    expired    failing, its baseline entry has expired (also in the inbox)
    resolved   in the baseline, but the test no longer returns it

  Rebuilt by the on-run-end hook and by `add`, since its columns follow the audit table.
  Disable with the var `dbt_test_baseline_status_view: false`.
#}
{% macro _status_view_enabled() %}
  {{ return(var('dbt_test_baseline_status_view', true) | string | lower not in ['false', '0', 'no']) }}
{% endmacro %}


{% macro _build_status_view(cfg) %}
  {%- if not dbt_test_baseline._status_view_enabled() -%}
    {{ return(none) }}
  {%- endif -%}
  {%- set audit = dbt_test_baseline._get_relation(cfg.audit) -%}
  {%- if audit is none -%}
    {{ return(none) }}
  {%- endif -%}
  {%- set baseline = dbt_test_baseline._get_relation(cfg.baseline) -%}
  {%- set now = dbt.current_timestamp() -%}
  {%- set str = dbt.type_string() -%}
  {%- set ts = dbt.type_timestamp() -%}
  {%- set shown = ['baseline_reason', 'baseline_tags', 'baseline_added_at', 'baseline_added_by', 'baseline_expires_at'] -%}

  {%- if baseline is none -%}
    {%- set view_sql -%}
      select
        a.*,
        cast(null as {{ str }}) as baseline_reason,
        cast(null as {{ str }}) as baseline_tags,
        cast(null as {{ ts }}) as baseline_added_at,
        cast(null as {{ str }}) as baseline_added_by,
        cast(null as {{ ts }}) as baseline_expires_at,
        cast('new' as {{ str }}) as baseline_status
      from {{ audit }} a
    {%- endset -%}
  {%- else -%}
    {%- set audit_columns = dbt_test_baseline._columns(audit) -%}
    {%- set baseline_columns = dbt_test_baseline._columns(baseline) | map('lower') | list -%}
    {%- set ns = namespace(resolved_cols=[]) -%}
    {%- for c in audit_columns -%}
      {%- if (c | lower) in baseline_columns -%}
        {%- set ns.resolved_cols = ns.resolved_cols + ["b." ~ adapter.quote(c)] -%}
      {%- else -%}
        {%- set ns.resolved_cols = ns.resolved_cols + ["null as " ~ adapter.quote(c)] -%}
      {%- endif -%}
    {%- endfor -%}
    {%- set view_sql -%}
      select
        a.*,
        {% for c in shown %}b.{{ c }},
        {% endfor -%}
        cast(case
          when b.baseline_added_at is null then 'new'
          when b.baseline_expires_at is not null and b.baseline_expires_at <= {{ now }} then 'expired'
          else 'baselined'
        end as {{ str }}) as baseline_status
      from {{ audit }} a
      left join {{ baseline }} b
        on {{ dbt_test_baseline._key_match(cfg.key, 'a', 'b') }}

      union all

      select
        {{ ns.resolved_cols | join(',\n        ') }},
        {% for c in shown %}b.{{ c }},
        {% endfor -%}
        cast('resolved' as {{ str }}) as baseline_status
      from {{ baseline }} b
      where not exists (
        select 1 from {{ audit }} a where {{ dbt_test_baseline._key_match(cfg.key, 'a', 'b') }}
      )
    {%- endset -%}
  {%- endif -%}

  {%- do adapter.create_schema(cfg.status) -%}
  {%- set existing = dbt_test_baseline._get_relation(cfg.status) -%}
  {%- if existing is not none -%}
    {%- do adapter.drop_relation(existing) -%}
  {%- endif -%}
  {%- do dbt_test_baseline._execute_many([get_create_view_as_sql(cfg.status, view_sql)]) -%}
{% endmacro %}
