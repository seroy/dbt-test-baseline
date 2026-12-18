{#- Rows come from the `orders` var so scenarios can add / fix bad rows between runs. -#}
{%- set default_rows = [
    {'id': 1, 'code': 'A', 'status': 'ok',  'amount': 10},
    {'id': 2, 'code': 'B', 'status': 'bad', 'amount': 20},
    {'id': 3, 'code': 'B', 'status': 'bad', 'amount': none},
] -%}
{%- set rows = var('orders', default_rows) -%}
{%- for r in rows %}
select
  cast({{ r.id }} as integer) as id,
  cast('{{ r.code }}' as {{ dbt.type_string() }}) as code,
  cast('{{ r.status }}' as {{ dbt.type_string() }}) as status,
  cast({{ 'null' if r.amount is none else r.amount }} as integer) as amount
{% if not loop.last %}union all{% endif %}
{%- endfor %}
