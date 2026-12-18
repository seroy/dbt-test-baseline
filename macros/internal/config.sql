{#
  Reading and validating `meta.baseline` of a test node.

  The key is always explicit: columns of the test output that identify a
  failing row. Nothing is inferred. Accepted forms:
    baseline: col_a              -> single-column key
    baseline: [col_a, col_b]     -> composite key
  Baseline and inbox tables are named after the test alias, like the audit table.

  Returns none when the test is not baselined, otherwise a dict:
    {key: [...], audit: Relation, baseline: Relation, inbox: Relation, status: Relation}
#}

{% macro _baseline_config(node) %}
  {%- set meta = (node.config.meta if node.config else none) or {} -%}
  {%- set raw = meta.get('baseline') -%}
  {%- if raw is none or raw is false -%}
    {{ return(none) }}
  {%- endif -%}

  {%- if raw is mapping -%}
    {{ exceptions.raise_compiler_error(
        "dbt_test_baseline: meta.baseline of test '" ~ node.name ~ "' must be a column name "
        ~ "or a list of column names, e.g. meta: {baseline: [order_id]}.") }}
  {%- elif raw is string -%}
    {%- set key = [raw] -%}
  {%- elif raw is true -%}
    {{ exceptions.raise_compiler_error(
        "dbt_test_baseline: test '" ~ node.name ~ "' has meta.baseline: true. "
        ~ "The key is never inferred: set meta.baseline to the list of key columns "
        ~ "of the test output, e.g. meta: {baseline: [order_id]}.") }}
  {%- else -%}
    {%- set key = raw -%}
  {%- endif -%}

  {%- if key is none or key | length == 0 -%}
    {{ exceptions.raise_compiler_error(
        "dbt_test_baseline: empty key for test '" ~ node.name ~ "'. "
        ~ "Set meta.baseline to the list of key columns of the test output.") }}
  {%- endif -%}

  {{ return({
      'key': key,
      'audit': api.Relation.create(database=node.database, schema=node.schema, identifier=node.alias),
      'baseline': api.Relation.create(
          database=node.database,
          schema=dbt_test_baseline._schema_for('baseline', node),
          identifier=node.alias),
      'inbox': api.Relation.create(
          database=node.database,
          schema=dbt_test_baseline._schema_for('inbox', node),
          identifier=node.alias),
      'status': api.Relation.create(
          database=node.database,
          schema=dbt_test_baseline._schema_for('status', node),
          identifier=node.alias,
          type='view'),
  }) }}
{% endmacro %}


{#
  Schema of the baseline / inbox tables and the status views: same convention as dbt's own
  `<schema>_dbt_test__audit`, overridable with vars.
#}
{% macro _schema_for(kind, node) %}
  {%- set var_name = 'dbt_test_baseline_schema' if kind == 'baseline' else 'dbt_test_baseline_' ~ kind ~ '_schema' -%}
  {%- set override = var(var_name, none) -%}
  {%- if override -%}
    {{ return(override) }}
  {%- endif -%}
  {{ return(generate_schema_name('dbt_test__' ~ kind, node) | trim) }}
{% endmacro %}
