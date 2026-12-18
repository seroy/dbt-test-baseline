{#
  Accept the current state, like `mypy-baseline sync`: move the whole inbox into the
  baseline and prune resolved entries. For one test, or for every baselined test.

    dbt run-operation dbt_test_baseline.sync --args '{test: my_test, reason: "initial baseline"}'
#}
{% macro sync(test=none, reason=none, tags=none, added_by=none) %}
  {%- for item in dbt_test_baseline._baselined_tests(test) -%}
    {%- if dbt_test_baseline._get_relation(item.cfg.inbox) is not none -%}
      {%- set added = dbt_test_baseline._add(item.node, item.cfg, reason=reason, tags=tags, added_by=added_by) -%}
      {%- set pruned = dbt_test_baseline._prune(item.cfg) -%}
      {%- do log("dbt_test_baseline: " ~ item.node.name ~ ": +" ~ added ~ " added, -" ~ pruned ~ " pruned", info=true) -%}
    {%- elif test -%}
      {{ exceptions.raise_compiler_error(
          "dbt_test_baseline: test '" ~ test ~ "' has no inbox table yet, run `dbt test -s " ~ test ~ "` first") }}
    {%- endif -%}
  {%- endfor -%}
{% endmacro %}
