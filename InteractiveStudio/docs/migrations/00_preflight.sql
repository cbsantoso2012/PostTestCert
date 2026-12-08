-- Run before 01 on first install. Expected: no rows. If rows exist, inspect ownership/structure before migrating.
select table_name from information_schema.tables where table_schema='public' and left(table_name,4)='ips_' order by table_name;
