{{ config(meta={'baseline': ['id']}, store_failures=true, error_if='>1', warn_if='>0') }}
select id, status from {{ ref('orders') }} where status = 'bad'
