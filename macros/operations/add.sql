{#
  Move rows from a test's inbox into its baseline.

    dbt run-operation dbt_test_baseline.add --args '{test: my_test, keys: [3, 5], reason: "legacy data", tags: [legacy]}'

  test        test name or unique_id
  keys        key values to add: scalars for a single-column key, dicts ({col: value}) or lists
              for a composite key. Omit to add every inbox row (optionally narrowed by `where`).
  where       extra SQL predicate over the inbox (test output) columns
  reason      why these rows are accepted
  tags        list of strings
  expires_at  timestamp after which the rows count as new again ("snooze")
  added_by    who accepts the rows; default: env DBT_TEST_BASELINE_USER, then env USER, then target.user
#}
{% macro add(test, keys=none, where=none, reason=none, tags=none, expires_at=none, added_by=none) %}
  {%- set item = dbt_test_baseline._baselined_tests(test)[0] -%}
  {%- set added = dbt_test_baseline._add(item.node, item.cfg, keys, where, reason, tags, expires_at, added_by) -%}
  {%- do log("dbt_test_baseline: added " ~ added ~ " row(s) to the baseline of " ~ item.node.name, info=true) -%}
{% endmacro %}


{% macro _add(node, cfg, keys=none, where=none, reason=none, tags=none, expires_at=none, added_by=none) %}
  {%- set inbox = dbt_test_baseline._get_relation(cfg.inbox) -%}
  {%- if inbox is none -%}
    {{ exceptions.raise_compiler_error(
        "dbt_test_baseline: test '" ~ node.name ~ "' has no inbox table " ~ cfg.inbox ~ ". "
        ~ "Run `dbt test -s " ~ node.name ~ "` first (with the dbt_test_baseline on-run-end hook enabled).") }}
  {%- endif -%}
  {%- if keys is not none and (keys is string or keys is mapping or keys is not sequence) -%}
    {%- set keys = [keys] -%}
  {%- endif -%}

  {%- set ns = namespace(alias_preds=[], self_preds=[]) -%}
  {%- set self_alias = adapter.quote(inbox.identifier) -%}
  {%- if keys is not none -%}
    {%- set ns.alias_preds = ns.alias_preds + [dbt_test_baseline._keys_predicate(cfg.key, keys, 'i')] -%}
    {%- set ns.self_preds = ns.self_preds + [dbt_test_baseline._keys_predicate(cfg.key, keys, self_alias)] -%}
  {%- endif -%}
  {%- if where -%}
    {%- set ns.alias_preds = ns.alias_preds + ["(" ~ where ~ ")"] -%}
    {%- set ns.self_preds = ns.self_preds + ["(" ~ where ~ ")"] -%}
  {%- endif -%}
  {%- set pred = ns.alias_preds | join(' and ') if ns.alias_preds else '1 = 1' -%}
  {%- set self_pred = ns.self_preds | join(' and ') if ns.self_preds else '1 = 1' -%}

  {%- set count = dbt_test_baseline._scalar("select count(*) from " ~ inbox ~ " i where " ~ pred) | int -%}
  {%- if count == 0 -%}
    {{ return(0) }}
  {%- endif -%}

  {%- set now = dbt.current_timestamp() -%}
  {%- set str = dbt.type_string() -%}
  {%- set ts = dbt.type_timestamp() -%}
  {%- set tags_literal = dbt_test_baseline._literal(tags | tojson) if tags else 'null' -%}
  {%- set expires_literal = dbt_test_baseline._literal(expires_at) if expires_at else 'null' -%}
  {%- set bookkeeping = [
      "cast(" ~ dbt_test_baseline._literal(reason) ~ " as " ~ str ~ ") as baseline_reason",
      "cast(" ~ tags_literal ~ " as " ~ str ~ ") as baseline_tags",
      "cast(" ~ now ~ " as " ~ ts ~ ") as baseline_added_at",
      "cast(" ~ dbt_test_baseline._literal(dbt_test_baseline._added_by(added_by)) ~ " as " ~ str ~ ") as baseline_added_by",
      "cast(" ~ expires_literal ~ " as " ~ ts ~ ") as baseline_expires_at",
      "cast(" ~ now ~ " as " ~ ts ~ ") as baseline_last_seen_at",
      "cast(null as " ~ ts ~ ") as baseline_resolved_at",
  ] -%}

  {#- the test output columns, as stored in the inbox -#}
  {%- set output_columns = dbt_test_baseline._columns(inbox, exclude=['baseline_first_seen_at']) -%}
  {%- set ns_cols = namespace(quoted=[]) -%}
  {%- for c in output_columns -%}
    {%- set ns_cols.quoted = ns_cols.quoted + ["i." ~ adapter.quote(c)] -%}
  {%- endfor -%}
  {%- set select_rows -%}
    select {{ (ns_cols.quoted + bookkeeping) | join(',\n           ') }}
    from {{ inbox }} i
    where {{ pred }}
  {%- endset -%}

  {%- set baseline = dbt_test_baseline._get_relation(cfg.baseline) -%}
  {%- if baseline is none -%}
    {#- first entry: the baseline table takes the shape of the test output -#}
    {%- do adapter.create_schema(cfg.baseline) -%}
    {%- do dbt_test_baseline._execute_many([get_create_table_as_sql(False, cfg.baseline.incorporate(type='table'), select_rows)]) -%}
  {%- else -%}
    {#- the test output may have gained columns since the baseline was created -#}
    {%- set existing = dbt_test_baseline._columns(baseline) | map('lower') | list -%}
    {%- set ns_new = namespace(columns=[]) -%}
    {%- for col in adapter.get_columns_in_relation(inbox) -%}
      {%- if (col.name | lower) not in existing and (col.name | lower) != 'baseline_first_seen_at' -%}
        {%- set ns_new.columns = ns_new.columns + [col] -%}
      {%- endif -%}
    {%- endfor -%}
    {%- if ns_new.columns -%}
      {%- do alter_relation_add_remove_columns(baseline, ns_new.columns, none) -%}
    {%- endif -%}
    {%- set ns_q = namespace(names=[]) -%}
    {%- for c in output_columns + dbt_test_baseline._baseline_columns() -%}
      {%- set ns_q.names = ns_q.names + [adapter.quote(c)] -%}
    {%- endfor -%}
    {%- set self_ref = adapter.quote(baseline.identifier) -%}
    {%- do dbt_test_baseline._execute_many([
        "delete from " ~ baseline ~ " where exists (select 1 from " ~ inbox ~ " i where " ~ pred
          ~ " and " ~ dbt_test_baseline._key_match(cfg.key, 'i', self_ref) ~ ")",
        "insert into " ~ baseline ~ " (" ~ (ns_q.names | join(', ')) ~ ")\n" ~ select_rows,
    ]) -%}
  {%- endif -%}
  {%- do dbt_test_baseline._execute_many(["delete from " ~ inbox ~ " where " ~ self_pred]) -%}
  {%- do dbt_test_baseline._build_status_view(cfg) -%}
  {{ return(count) }}
{% endmacro %}


{#- Who accepts the rows: explicit argument, then env DBT_TEST_BASELINE_USER, then env USER, then target.user. -#}
{% macro _added_by(added_by=none) %}
  {%- if added_by -%}
    {{ return(added_by) }}
  {%- endif -%}
  {%- for name in ['DBT_TEST_BASELINE_USER', 'USER'] -%}
    {%- set value = env_var(name, '') -%}
    {%- if value -%}
      {{ return(value) }}
    {%- endif -%}
  {%- endfor -%}
  {{ return(target.user | default(none)) }}
{% endmacro %}
