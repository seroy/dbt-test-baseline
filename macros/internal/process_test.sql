{#
  Post-processing of one baselined test whose audit table (store_failures) exists:
    1. rebuild the inbox table = audit rows not covered by an active baseline entry,
       keeping `baseline_first_seen_at` from the previous inbox;
    2. refresh `baseline_last_seen_at` / `baseline_resolved_at` of baseline entries.
  Returns a dict of counters, or none when the test has no audit table.
#}
{% macro _process_test(node, cfg) %}
  {%- set audit = dbt_test_baseline._get_relation(cfg.audit) -%}
  {%- if audit is none -%}
    {{ return(none) }}
  {%- endif -%}
  {%- set baseline = dbt_test_baseline._get_relation(cfg.baseline) -%}
  {%- set old_inbox = dbt_test_baseline._get_relation(cfg.inbox) -%}
  {%- set now = dbt.current_timestamp() -%}

  {%- set audit_columns = adapter.get_columns_in_relation(audit) | map(attribute='name') | map('lower') | list -%}
  {%- for c in cfg.key -%}
    {%- if (c | lower) not in audit_columns -%}
      {{ exceptions.raise_compiler_error(
          "dbt_test_baseline: key column '" ~ c ~ "' of test '" ~ node.name ~ "' is not in the test output "
          ~ (audit_columns | tojson) ~ ". Fix meta.baseline.") }}
    {%- endif -%}
  {%- endfor -%}

  {#- previous first_seen_at, if the previous inbox is compatible -#}
  {%- set ns = namespace(carry=false) -%}
  {%- if old_inbox is not none -%}
    {%- set inbox_columns = adapter.get_columns_in_relation(old_inbox) | map(attribute='name') | map('lower') | list -%}
    {%- set ns.carry = 'baseline_first_seen_at' in inbox_columns -%}
    {%- for c in cfg.key -%}
      {%- if (c | lower) not in inbox_columns -%}{%- set ns.carry = false -%}{%- endif -%}
    {%- endfor -%}
  {%- endif -%}

  {%- set inbox_sql -%}
    select
      a.*,
      {% if ns.carry -%}
      coalesce((
        select min(p.baseline_first_seen_at)
        from {{ old_inbox }} p
        where {{ dbt_test_baseline._key_match(cfg.key, 'p', 'a') }}
      ), {{ now }})
      {%- else -%} {{ now }} {%- endif %} as baseline_first_seen_at
    from {{ audit }} a
    {%- if baseline is not none %}
    where not {{ dbt_test_baseline._baselined_predicate(cfg, 'a') }}
    {%- endif %}
  {%- endset -%}

  {%- do adapter.create_schema(cfg.inbox) -%}
  {%- set tmp = api.Relation.create(
      database=cfg.inbox.database, schema=cfg.inbox.schema,
      identifier=cfg.inbox.identifier ~ '__dbt_tmp', type='table') -%}
  {%- set stale_tmp = dbt_test_baseline._get_relation(tmp) -%}
  {%- if stale_tmp is not none -%}
    {%- do adapter.drop_relation(stale_tmp) -%}
  {%- endif -%}
  {%- do dbt_test_baseline._execute_many([get_create_table_as_sql(False, tmp, inbox_sql)]) -%}
  {%- if old_inbox is not none -%}
    {%- do adapter.drop_relation(old_inbox) -%}
  {%- endif -%}
  {%- do adapter.rename_relation(tmp, cfg.inbox.incorporate(type='table')) -%}
  {#- drop / rename run in a transaction opened by dbt: commit it, or some adapters roll it back -#}
  {%- do adapter.commit() -%}

  {#- baseline bookkeeping; skipped when `limit` truncates the audit table -#}
  {%- set limited = node.config.get('limit') is not none -%}
  {%- if baseline is not none and not limited -%}
    {#- the baseline table is referenced by its bare name inside its own update -#}
    {%- set self_ref = adapter.quote(baseline.identifier) -%}
    {%- set failing -%}
      exists (select 1 from {{ audit }} a where {{ dbt_test_baseline._key_match(cfg.key, 'a', self_ref) }})
    {%- endset -%}
    {%- do dbt_test_baseline._execute_many([
        "update " ~ baseline ~ " set baseline_last_seen_at = " ~ now ~ ", baseline_resolved_at = null where " ~ failing,
        "update " ~ baseline ~ " set baseline_resolved_at = " ~ now ~ " where baseline_resolved_at is null and not " ~ failing,
    ]) -%}
  {%- elif baseline is not none and limited -%}
    {%- do log("dbt_test_baseline: " ~ node.name ~ " has `limit` set, the audit table is truncated; resolved entries are not tracked.", info=true) -%}
  {%- endif -%}

  {%- do dbt_test_baseline._build_status_view(cfg) -%}

  {%- set stats = dbt_test_baseline._stats(cfg, audit) -%}
  {%- do log("dbt_test_baseline: " ~ node.name ~ ": " ~ stats.new ~ " new, " ~ stats.baselined ~ " baselined, " ~ stats.resolved ~ " resolved", info=true) -%}
  {%- if stats.resolved > 0 -%}
    {#- like mypy-baseline: fixed rows must leave the baseline, or it keeps accepting them if they break again -#}
    {%- do exceptions.warn(
        "dbt_test_baseline: " ~ node.name ~ ": " ~ stats.resolved ~ " baselined row(s) no longer fail. "
        ~ "Remove them from the baseline: dbt run-operation dbt_test_baseline.prune --args '{test: " ~ node.name ~ "}'") -%}
  {%- endif -%}
  {{ return(stats) }}
{% endmacro %}


{% macro _stats(cfg, audit=none) %}
  {%- set audit = audit or dbt_test_baseline._get_relation(cfg.audit) -%}
  {%- set baseline = dbt_test_baseline._get_relation(cfg.baseline) -%}
  {%- set inbox = dbt_test_baseline._get_relation(cfg.inbox) -%}
  {%- set total = dbt_test_baseline._scalar("select count(*) from " ~ audit) if audit is not none else 0 -%}
  {%- set new = dbt_test_baseline._scalar("select count(*) from " ~ inbox) if inbox is not none else total -%}
  {%- if baseline is not none -%}
    {%- set now = dbt.current_timestamp() -%}
    {%- set counts = run_query(
        "select"
        ~ " sum(case when baseline_resolved_at is null and (baseline_expires_at is null or baseline_expires_at > " ~ now ~ ") then 1 else 0 end),"
        ~ " sum(case when baseline_resolved_at is not null then 1 else 0 end),"
        ~ " sum(case when baseline_expires_at <= " ~ now ~ " then 1 else 0 end)"
        ~ " from " ~ baseline) -%}
    {%- set row = counts.rows[0] -%}
    {%- set active = (row[0] or 0) | int -%}
    {%- set resolved = (row[1] or 0) | int -%}
    {%- set expired = (row[2] or 0) | int -%}
  {%- else -%}
    {%- set active = 0 -%}
    {%- set resolved = 0 -%}
    {%- set expired = 0 -%}
  {%- endif -%}
  {{ return({
      'failing': total | int,
      'new': new | int,
      'baselined': (total | int) - (new | int),
      'active': active,
      'resolved': resolved,
      'expired': expired,
  }) }}
{% endmacro %}
