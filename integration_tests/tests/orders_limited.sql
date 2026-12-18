{{ config(meta={'baseline': ['id']}, store_failures=true, limit=1) }}
select id from {{ ref('orders') }} where status = 'bad'
