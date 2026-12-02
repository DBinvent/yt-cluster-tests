# demo/labac/fixture.sh: demo 3's groups and people at the identity provider, over the labac fixture's
# (labac/env.sh sources it when LABAC_FIXTURE names it). A long list of groups, as a company has; the
# demo's four people - operator and manager1 of dept1, manager2 and boss of dept2 - and the fixture's
# alice and erin, whose sign-ins labac/20_ferriskey.sh checks.
LX_GROUPS=(dept dept/dept1 dept/dept2 dept/dept3 dept/sales dept/eng dept/hr dept/finance dept/legal
	clearance clearance/1 clearance/2 clearance/3 clearance/4 enc enc/2 enc/3 exec review review/1)
LX_PEOPLE=(
	"operator dept/dept1 clearance/1 enc/3"
	"manager1 dept/dept1 clearance/2 enc/2"
	"manager2 dept/dept2 clearance/2 enc/2"
	"boss dept/dept2 exec clearance/3 enc/2"
	"alice dept/sales clearance/2 review/1"
	"erin"
)
# its run folder, apart from the fixture's own (env.sh makes it)
LABAC_RUN="${LABAC_RUN:-${TMPDIR:-/tmp}/yxdemo3-$(id -un)}"
# ytproxy with column encryption (--features colenc), where it was built for the demo
LX_YTPROXY_BIN="${DEMO_YTPROXY_BIN:-$LX_YTPROXY_BIN}"
