{{ config(meta={'baseline': true}, store_failures=true, enabled=var('include_baseline_true', false)) }}
select id from {{ ref('orders') }} where status = 'bad'
