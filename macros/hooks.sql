{#
  on-run-end hook: post-process every baselined test that just ran.

    on-run-end:
      - "{{ dbt_test_baseline.on_run_end(results) }}"
#}
{% macro on_run_end(results) %}
  {%- if execute -%}
    {%- for result in results -%}
      {%- if result.node.resource_type == 'test' and (result.status | string | lower) in ['pass', 'fail', 'warn']
            and result.node.unique_id in graph.nodes -%}
        {#- graph.nodes gives the same dict representation everywhere (hooks, operations, v1, v2) -#}
        {%- set node = graph.nodes[result.node.unique_id] -%}
        {%- set cfg = dbt_test_baseline._baseline_config(node) -%}
        {%- if cfg is not none -%}
          {%- do dbt_test_baseline._process_test(node, cfg) -%}
        {%- endif -%}
      {%- endif -%}
    {%- endfor -%}
  {%- endif -%}
{% endmacro %}
