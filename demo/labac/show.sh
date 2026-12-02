#!/usr/bin/env bash
# demo/labac/show.sh mapping|node: demo 3's look behind the screens, in its second window -
#   mapping  the identity provider's groups (the long list), signon's rules that map them to the one
#            access group, labac's entries, the group's encrypted column, and each person's subject
#   node     the table docs on the node u1 itself, not through ytproxy: the file is an envelope
H="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export LABAC_FIXTURE="$H/fixture.sh"
source "$H/../../labac/env.sh" >/dev/null 2>&1; set +euo pipefail
B=$'\e[1m'; C=$'\e[36m'; Y=$'\e[33m'; N=$'\e[0m'
sq() { rh "docker exec -i -e PGPASSWORD=$LX_PG_PW $LX_PG psql -U postgres -h 127.0.0.1 -d signon -X -q -P pager=off -P footer=off"; }
case "${1:-mapping}" in
mapping)
	g=("${LX_GROUPS[@]}")
	echo "${B}At the identity provider (FerrisKey): ${#g[@]} groups${N}"
	printf '  /%s\n' "${g[@]}" | paste -d' ' - - - - - | column -t | sed 's/^/  /'
	echo
	echo "${B}signon: $(echo 'select count(*) from labac_rules' | sq | sed -n 3p | tr -d ' ') rules -> ${C}one access group, staff${N}"
	echo "select match_kind as kind, pattern, coalesce(abac_group, '') as \"group\", coalesce(label_key || ' = ' || label_value, '') as label,
	  coalesce(level_name || ' = ' || level_value, '') as level, coalesce(pg_role, '') as pg_role from labac_rules order by id" | sq
	echo "${B}labac: 2 entries${N} - a department by its label, every department for scope = all"
	echo "select kind, resource_id as resource, abac_group as \"group\", label_cond as \"label condition\", level,
	  case level when 4 then 'select insert update soft-delete' else 'select' end as allows from labac_entries order by level desc" | sq
	echo "${B}column encryption${N}: $(echo "select name || ' seals ' || string_agg(k || ' with the store key ' || (v->>'secret'), ', ')
	  from labac_groups, jsonb_each(config->'columns') as c(k, v) group by name" | sq | sed -n 3p | sed 's/^ *//')"
	echo
	echo "${B}What the rules made of each person${N} (signed in at FerrisKey, mapped by signon - labac_subjects)"
	echo "select split_part(u.email, '@', 1) as who,
	  (select string_agg(g, ', ') from jsonb_array_elements_text(s.body::jsonb->'groups') g) as \"group\",
	  (select string_agg((l->>'key') || ' = ' || (l->>'value'), ', ') from jsonb_array_elements(s.body::jsonb->'labels') l) as labels,
	  (select string_agg(k || ' ' || v, ', ' order by k) from jsonb_each_text(s.body::jsonb->'levels') e(k, v)) as levels
	  from labac_subjects s join users u on u.id = s.user_id
	  where split_part(u.email, '@', 1) in ('operator', 'manager1', 'manager2', 'boss')
	  order by array_position(array['operator', 'manager1', 'manager2', 'boss'], split_part(u.email, '@', 1))" | sq
	;;
node)
	echo "${B}u1 itself - psql on the node, not through ytproxy${N}"
	rh "docker exec -u postgres u1 psql -X -q -P pager=off -d yxhier -c \"select id, dept, sal, title, left(file::text, 42) || case when file is null then '' else '...' end as file from docs order by id\""
	echo "${Y}the file on the node starts \\x5954... - an envelope (AES-256-GCM), not %PDF (\\x2550...)${N}"
	;;
esac
