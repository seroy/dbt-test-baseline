{#
  SQL helpers. Everything is portable SQL: baseline tables hold the test output
  columns themselves, so keys are compared column by column.
#}

{#- Null-safe match of the key columns of two row aliases. -#}
{% macro _key_match(columns, left, right) -%}
  {%- set ns = namespace(parts=[]) -%}
  {%- for c in columns -%}
    {%- set ns.parts = ns.parts + ["(" ~ left ~ "." ~ c ~ " = " ~ right ~ "." ~ c
        ~ " or (" ~ left ~ "." ~ c ~ " is null and " ~ right ~ "." ~ c ~ " is null))"] -%}
  {%- endfor -%}
  {{ return("(" ~ (ns.parts | join(" and ")) ~ ")") }}
{%- endmacro %}


{#- Python value -> SQL literal. -#}
{% macro _literal(value) %}
  {%- if value is none -%}
    {{ return('null') }}
  {%- elif value is boolean -%}
    {{ return('true' if value else 'false') }}
  {%- elif value is number -%}
    {{ return(value | string) }}
  {%- else -%}
    {{ return("'" ~ (value | string | replace("'", "''")) ~ "'") }}
  {%- endif -%}
{% endmacro %}


{#-
  SQL predicate selecting rows of `alias` whose key is among `keys`.
  `keys` is a list of scalars (single-column key) or of dicts / lists (composite key).
-#}
{% macro _keys_predicate(columns, keys, alias) %}
  {%- set ns = namespace(ors=[], values=[], ands=[]) -%}
  {%- for k in keys -%}
    {%- if k is mapping -%}
      {%- set ns.values = [] -%}
      {%- for c in columns -%}
        {%- if c not in k -%}
          {{ exceptions.raise_compiler_error("dbt_test_baseline: key " ~ (k | tojson) ~ " has no value for column '" ~ c ~ "'") }}
        {%- endif -%}
        {%- set ns.values = ns.values + [k[c]] -%}
      {%- endfor -%}
    {%- elif k is string or k is number or k is none or k is boolean -%}
      {%- set ns.values = [k] -%}
    {%- else -%}
      {%- set ns.values = k -%}
    {%- endif -%}
    {%- if ns.values | length != columns | length -%}
      {{ exceptions.raise_compiler_error(
          "dbt_test_baseline: key " ~ (k | tojson) ~ " does not match key columns " ~ (columns | tojson)) }}
    {%- endif -%}
    {%- set ns.ands = [] -%}
    {%- for c in columns -%}
      {%- set v = ns.values[loop.index0] -%}
      {%- if v is none -%}
        {%- set ns.ands = ns.ands + [alias ~ "." ~ c ~ " is null"] -%}
      {%- else -%}
        {%- set ns.ands = ns.ands + [alias ~ "." ~ c ~ " = " ~ dbt_test_baseline._literal(v)] -%}
      {%- endif -%}
    {%- endfor -%}
    {%- set ns.ors = ns.ors + ["(" ~ (ns.ands | join(" and ")) ~ ")"] -%}
  {%- endfor -%}
  {{ return("(" ~ (ns.ors | join(" or ") if ns.ors else "1 = 0") ~ ")") }}
{% endmacro %}


{#- Execute a statement and commit it (hooks and operations alike). -#}
{% macro _execute(sql) %}
  {%- call statement('dbt_test_baseline', fetch_result=False, auto_begin=True) -%}
    {{ sql }}
  {%- endcall -%}
  {%- do adapter.commit() -%}
{% endmacro %}

{% macro _scalar(sql) %}
  {%- set result = run_query(sql) -%}
  {{ return(result.columns[0].values()[0] if result and result.rows | length > 0 else none) }}
{% endmacro %}


{% macro _relation_exists(relation) %}
  {{ return(dbt_test_baseline._get_relation(relation) is not none) }}
{% endmacro %}


{% macro _execute_block() %}
  {%- do dbt_test_baseline._execute(caller()) -%}
{% endmacro %}


{#- Predicate: row `alias` of a test output is covered by an active baseline entry. -#}
{% macro _baselined_predicate(cfg, alias) -%}
  exists (
    select 1
    from {{ cfg.baseline }} dbt_test_baseline_b
    where {{ dbt_test_baseline._key_match(cfg.key, 'dbt_test_baseline_b', alias) }}
      and (dbt_test_baseline_b.baseline_expires_at is null
           or dbt_test_baseline_b.baseline_expires_at > {{ dbt.current_timestamp() }})
  )
{%- endmacro %}


{#- Run several statements in one transaction. -#}
{% macro _execute_many(statements) %}
  {%- for sql in statements -%}
    {%- call statement('dbt_test_baseline', fetch_result=False, auto_begin=True) -%}
      {{ sql }}
    {%- endcall -%}
  {%- endfor -%}
  {%- do adapter.commit() -%}
{% endmacro %}


{#-
  Look a relation up in the database, bypassing dbt's relation cache: the test
  materialization creates audit tables without registering them in the cache, so
  a cached lookup from the on-run-end hook would not see them.
-#}
{% macro _get_relation(relation) %}
  {%- set schema_relation = api.Relation.create(database=relation.database, schema=relation.schema) -%}
  {%- set listed = list_relations_without_caching(schema_relation) -%}
  {%- for row in listed -%}
    {%- if (row['name'] | lower) == (relation.identifier | lower) -%}
      {{ return(api.Relation.create(
          database=relation.database, schema=relation.schema, identifier=row['name'],
          type=(row['type'] | string | lower))) }}
    {%- endif -%}
  {%- endfor -%}
  {{ return(none) }}
{% endmacro %}


{#- Columns of a relation (lower-cased names), optionally without some. -#}
{% macro _columns(relation, exclude=[]) %}
  {%- set ns = namespace(names=[]) -%}
  {%- for col in adapter.get_columns_in_relation(relation) -%}
    {%- if (col.name | lower) not in exclude -%}
      {%- set ns.names = ns.names + [col.name] -%}
    {%- endif -%}
  {%- endfor -%}
  {{ return(ns.names) }}
{% endmacro %}


{#- Bookkeeping columns of a baseline table, appended to the test output columns. -#}
{% macro _baseline_columns() %}
  {{ return(['baseline_reason', 'baseline_tags', 'baseline_added_at', 'baseline_added_by',
             'baseline_expires_at', 'baseline_last_seen_at', 'baseline_resolved_at']) }}
{% endmacro %}
