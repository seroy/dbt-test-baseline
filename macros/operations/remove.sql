{#
  Remove entries from a test's baseline; they will show up in the inbox again on the next run.

    dbt run-operation dbt_test_baseline.remove --args '{test: my_test, keys: [3]}'
    dbt run-operation dbt_test_baseline.remove --args '{test: my_test, where: "baseline_reason like ''%tmp%''"}'
    dbt run-operation dbt_test_baseline.remove --args '{test: my_test, all: true}'

  keys   key values, as in `add`
  where  SQL predicate over the baseline table columns (test output columns, baseline_reason, baseline_tags, baseline_added_by, ...)
  all    remove every entry
#}
{% macro remove(test, keys=none, where=none, all=false) %}
  {%- set item = dbt_test_baseline._baselined_tests(test)[0] -%}
  {%- set cfg = item.cfg -%}
  {%- set baseline = dbt_test_baseline._get_relation(cfg.baseline) -%}
  {%- if baseline is none -%}
    {%- do log("dbt_test_baseline: " ~ item.node.name ~ " has no baseline yet", info=true) -%}
    {{ return(none) }}
  {%- endif -%}
  {%- if keys is none and not where and not all -%}
    {{ exceptions.raise_compiler_error("dbt_test_baseline.remove: pass `keys`, `where` or `all: true`") }}
  {%- endif -%}
  {%- if keys is not none and (keys is string or keys is mapping or keys is not sequence) -%}
    {%- set keys = [keys] -%}
  {%- endif -%}

  {%- set ns = namespace(preds=[]) -%}
  {%- if keys is not none -%}
    {%- set ns.preds = ns.preds + [dbt_test_baseline._keys_predicate(cfg.key, keys, adapter.quote(baseline.identifier))] -%}
  {%- endif -%}
  {%- if where -%}
    {%- set ns.preds = ns.preds + ["(" ~ where ~ ")"] -%}
  {%- endif -%}
  {%- set pred = ns.preds | join(' and ') if ns.preds else '1 = 1' -%}

  {%- set count = dbt_test_baseline._scalar("select count(*) from " ~ baseline ~ " where " ~ pred) | int -%}
  {%- do dbt_test_baseline._execute_many(["delete from " ~ baseline ~ " where " ~ pred]) -%}
  {%- do log("dbt_test_baseline: removed " ~ count ~ " row(s) from the baseline of " ~ item.node.name, info=true) -%}
{% endmacro %}
