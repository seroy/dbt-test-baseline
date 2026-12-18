{{ config(meta={'baseline': ['id']}, store_failures=true) }}
select id, status from {{ ref('orders') }} where status = 'bad'
