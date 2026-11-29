-- [ext-1.21] the extension makes public.yt_config itself (PRIMARY KEY (module, name)) and refuses
-- one made before it: the table goes with the extension, the extension first, the rows after
drop EXTENSION if exists yt_cluster cascade;
drop table if exists public.yt_config;

create schema if not exists yt;

CREATE EXTENSION yt_cluster;-- schema yt;

delete from public.yt_config where module in ('N', 'T', 'C') and name <> 'term';

-- a node is named by its uuid (ytserv refuses another name): node N is 0000000N-0000-4000-8000-00000000000N,
-- as node.toml's yt.node names it
insert into public.yt_config (name, module, value) values
 ('00000001-0000-4000-8000-000000000001','N','127.0.0.1:28771'),
 ('00000002-0000-4000-8000-000000000002','N','127.0.0.1:28772'),
 ('00000003-0000-4000-8000-000000000003','N','127.0.0.1:28773'),
 ('ping_tick_sleep_ms','C','5000'), -- delay between pings
--  ('log_level','C','debug'),
 ('fs_dir','C','./cluster'),
 ('cfg_level','C','5'), -- use: 'node uuid . IP . port' as logs prefix
 ('verbose','C','true'), -- extra logs
 ('verbose_each','C','0'), -- show ping stat every X pings (0 - do not show)
 ('fs_cache_days', 'C', '99'), -- load logs old days
 ('.'|| current_database() ||'.public.yt_config', 'A', ''), -- prepare test
 ('dir','T','/tmp/'); -- dir not use yet, now just example to show passing values into trigger


\echo "init completed for"
show yt.node;

\echo "select * from json_to_recordset(yt_info('OTI')) as x(name text, module text, value text); select * from yt_config where name = 'term';"
