{#- Find a test node by name or unique_id. -#}
{% macro _resolve_test(test) %}
  {%- set ns = namespace(matches=[]) -%}
  {%- for node in graph.nodes.values() -%}
    {%- if node.resource_type == 'test' and (node.unique_id == test or node.name == test) -%}
      {%- set ns.matches = ns.matches + [node] -%}
    {%- endif -%}
  {%- endfor -%}
  {%- if ns.matches | length == 0 -%}
    {{ exceptions.raise_compiler_error("dbt_test_baseline: test '" ~ test ~ "' not found (use its name or unique_id)") }}
  {%- elif ns.matches | length > 1 -%}
    {{ exceptions.raise_compiler_error(
        "dbt_test_baseline: test name '" ~ test ~ "' is ambiguous, use one of: "
        ~ (ns.matches | map(attribute='unique_id') | join(', '))) }}
  {%- endif -%}
  {{ return(ns.matches[0]) }}
{% endmacro %}


{#- [(node, cfg)] for `test`, or for every baselined test when `test` is none. -#}
{% macro _baselined_tests(test=none) %}
  {%- set ns = namespace(items=[]) -%}
  {%- if test -%}
    {%- set node = dbt_test_baseline._resolve_test(test) -%}
    {%- set cfg = dbt_test_baseline._baseline_config(node) -%}
    {%- if cfg is none -%}
      {{ exceptions.raise_compiler_error("dbt_test_baseline: test '" ~ test ~ "' has no meta.baseline") }}
    {%- endif -%}
    {{ return([{'node': node, 'cfg': cfg}]) }}
  {%- endif -%}
  {%- for node in graph.nodes.values() -%}
    {%- if node.resource_type == 'test' -%}
      {%- set cfg = dbt_test_baseline._baseline_config(node) -%}
      {%- if cfg is not none -%}
        {%- set ns.items = ns.items + [{'node': node, 'cfg': cfg}] -%}
      {%- endif -%}
    {%- endif -%}
  {%- endfor -%}
  {{ return(ns.items) }}
{% endmacro %}
