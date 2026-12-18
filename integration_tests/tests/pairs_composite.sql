{{ config(meta={'baseline': ['a', 'b']}, store_failures=true) }}
select a, b from {{ ref('pairs') }}
