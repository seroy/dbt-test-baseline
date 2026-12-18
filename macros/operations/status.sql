{#
  Summary of every baselined test (or one), as an aligned table:

    dbt run-operation dbt_test_baseline.status

  failing    rows the test returns now (audit table)
  new        failing rows not covered by the baseline (inbox)
  baselined  failing rows covered by the baseline
  entries    active baseline entries (not resolved, not expired)
  resolved   baseline entries that no longer fail: prune them
  expired    baseline entries past their expires_at
#}
{% macro status(test=none) %}
  {%- set columns = ['failing', 'new', 'baselined', 'entries', 'resolved', 'expired'] -%}
  {%- set ns = namespace(rows=[]) -%}
  {%- for item in dbt_test_baseline._baselined_tests(test) -%}
    {%- set s = dbt_test_baseline._stats(item.cfg) -%}
    {%- set ns.rows = ns.rows + [[item.node.name, s.failing, s.new, s.baselined, s.active, s.resolved, s.expired]] -%}
  {%- endfor -%}

  {%- set header = ['test'] + columns -%}
  {%- set ns_w = namespace(widths=[]) -%}
  {%- for title in header -%}
    {%- set i = loop.index0 -%}
    {%- set ns_m = namespace(width=title | length) -%}
    {%- for row in ns.rows -%}
      {%- if (row[i] | string | length) > ns_m.width -%}{%- set ns_m.width = row[i] | string | length -%}{%- endif -%}
    {%- endfor -%}
    {%- set ns_w.widths = ns_w.widths + [ns_m.width] -%}
  {%- endfor -%}

  {%- do log(dbt_test_baseline._table_line(header, ns_w.widths), info=true) -%}
  {%- set ns_r = namespace(dashes=[]) -%}
  {%- for width in ns_w.widths -%}
    {%- set ns_r.dashes = ns_r.dashes + [dbt_test_baseline._repeat('-', width)] -%}
  {%- endfor -%}
  {%- do log(dbt_test_baseline._table_line(ns_r.dashes, ns_w.widths), info=true) -%}
  {%- for row in ns.rows -%}
    {%- do log(dbt_test_baseline._table_line(row, ns_w.widths), info=true) -%}
  {%- endfor -%}
  {%- if not ns.rows -%}
    {%- do log("(no baselined tests)", info=true) -%}
  {%- endif -%}
{% endmacro %}


{#- One table line: the first cell left-aligned, numbers right-aligned. -#}
{% macro _table_line(cells, widths) %}
  {%- set ns = namespace(parts=[]) -%}
  {%- for cell in cells -%}
    {%- set text = cell | string -%}
    {%- set pad = dbt_test_baseline._repeat(' ', widths[loop.index0] - (text | length)) -%}
    {%- set ns.parts = ns.parts + [text ~ pad if loop.first else pad ~ text] -%}
  {%- endfor -%}
  {{ return(ns.parts | join('  ')) }}
{% endmacro %}


{% macro _repeat(char, count) %}
  {%- set ns = namespace(text='') -%}
  {%- for _ in range(count) -%}{%- set ns.text = ns.text ~ char -%}{%- endfor -%}
  {{ return(ns.text) }}
{% endmacro %}
