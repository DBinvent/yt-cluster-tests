# Code coverage

The lines of YT Cluster's Rust code that the nightly's tests ran: the unit tests and
the end-to-end suites below, against an instrumented ytserv and ytctl
([coverage.sh](coverage.sh) says what counts). Not counted: migrate and jepsen, whose
counts are not collected. The coverage badge shows ytserv's figure.

Written from [coverage.yaml](coverage.yaml): run 20261205-042014, measured 2026-12-05
on ytserv 1.21.11, run result: pass. The first nightly with no new code measures
again, so the figures can be days behind the newest release.

## By crate

| Crate | Lines | Covered | By unit tests | By end-to-end suites |
|---|--:|--:|--:|--:|
| ytcluster-types | 1,122 | 94.7% | 90.6% | 31.1% |
| ytctl | 27,194 | 78.1% | 75.5% | 9.5% |
| ytserv | 75,653 | 93.6% | 81.8% | 45.3% |
| **All** | **103,969** | **89.6%** | | |

## By suite

The share of all those lines each one ran alone. They overlap, so they do not add up.

| Suite | Lines it ran |
|---|--:|
| unit tests | 80.2% |
| all end-to-end suites together | 35.8% |
| hier | 17.5% |
| llm | 8.5% |
| lxc | 8.5% |
| rmc | 19.3% |
| topo | 20.8% |
| topo-faults | 21.6% |
| topo-membership | 18.3% |
| topology-1 | 15.3% |
| topology-2 | 18.7% |
| topology-3 | 18.0% |
| topology-4 | 16.5% |
| topology-py | 15.5% |
