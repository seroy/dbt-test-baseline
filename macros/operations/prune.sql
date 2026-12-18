{#
  Delete resolved entries (no longer failing) from the baseline of one test, or of every test.

    dbt run-operation dbt_test_baseline.prune
    dbt run-operation dbt_test_baseline.prune --args '{test: my_test}'
#}
{% macro prune(test=none) %}
  {%- for item in dbt_test_baseline._baselined_tests(test) -%}
    {%- set count = dbt_test_baseline._prune(item.cfg) -%}
    {%- if count -%}
      {%- do log("dbt_test_baseline: pruned " ~ count ~ " resolved row(s) of " ~ item.node.name, info=true) -%}
    {%- endif -%}
  {%- endfor -%}
{% endmacro %}

{% macro _prune(cfg) %}
  {%- set baseline = dbt_test_baseline._get_relation(cfg.baseline) -%}
  {%- if baseline is none -%}
    {{ return(0) }}
  {%- endif -%}
  {%- set count = dbt_test_baseline._scalar("select count(*) from " ~ baseline ~ " where baseline_resolved_at is not null") | int -%}
  {%- if count > 0 -%}
    {%- do dbt_test_baseline._execute_many(["delete from " ~ baseline ~ " where baseline_resolved_at is not null"]) -%}
  {%- endif -%}
  {{ return(count) }}
{% endmacro %}
