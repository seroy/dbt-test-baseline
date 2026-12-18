{%- set default_rows = [
    {'a': 1, 'b': 'x'},
    {'a': 2, 'b': none},
] -%}
{%- for r in var('pairs', default_rows) %}
select
  cast({{ r.a }} as integer) as a,
  cast({{ "null" if r.b is none else "'" ~ r.b ~ "'" }} as {{ dbt.type_string() }}) as b
{% if not loop.last %}union all{% endif %}
{%- endfor %}
