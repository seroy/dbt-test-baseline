{#
  Rebuild inbox tables and resolved markers from the existing audit tables,
  without running the tests (e.g. after editing a baseline by hand).

    dbt run-operation dbt_test_baseline.refresh
#}
{% macro refresh(test=none) %}
  {%- for item in dbt_test_baseline._baselined_tests(test) -%}
    {%- if dbt_test_baseline._process_test(item.node, item.cfg) is none -%}
      {%- do log("dbt_test_baseline: " ~ item.node.name ~ ": no audit table, run the test with store_failures first", info=true) -%}
    {%- endif -%}
  {%- endfor -%}
{% endmacro %}
