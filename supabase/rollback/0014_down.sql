-- Rollback 0014: remove the demo seed function. Data it created stays; it is tagged source = 'synthetic' and '(demo)'.
drop function if exists private.seed_demo_data(uuid, uuid, uuid);
