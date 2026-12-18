{{ config(meta={'baseline': ['id']}, store_failures=true) }}
select id, status{% if var('extra_column', false) %}, amount{% endif %} from {{ ref('orders') }} where status = 'bad'
