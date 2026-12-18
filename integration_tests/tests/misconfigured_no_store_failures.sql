{{ config(meta={'baseline': ['id']}, store_failures=false, enabled=var('include_misconfigured', false)) }}
select id from {{ ref('orders') }} where status = 'bad'
