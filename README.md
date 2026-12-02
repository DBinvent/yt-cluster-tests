```
╔════════════════════════════╗
║   ███████╗  ███████╗   2 2 ║
║   ██╔═══██╗ ██╔═══██╗  0 0 ║
║   ██║   ██║ ███████╔╝  1 2 ║
║   ██║   ██║ ██╔═══██╗  9 6 ║
║ _ ███████╔╝ ███████╔╝  _(c)║
║(_)╚══════╝  ╚══════╝  | |  ║
║___  ____   _____ _ __ | |_ ║
║| | '_ \ \ / / _ \ '_ \| __|║
║| | | | \ V /  __/ | | | |_ ║
║|_|_| |_|\_/ \___|_| |_|\__|║
╚════════════════════════════╝
```

# YT Cluster Integration Tests

**YT Cluster** [![trivy](https://github.com/DBinvent/yt-cluster-tests/actions/workflows/trivy.yml/badge.svg)](https://github.com/DBinvent/yt-cluster-tests/actions/workflows/trivy.yml)
[![docker](https://img.shields.io/docker/v/dbinvent/yt?sort=semver&label=docker)](https://hub.docker.com/r/dbinvent/yt)
· [Trivy's result and the SBOMs](security/trivy-yt-cluster.md)
\
**Schema Guard** [![trivy](https://github.com/DBinvent/sge/actions/workflows/trivy.yml/badge.svg)](https://github.com/DBinvent/sge/actions/workflows/trivy.yml)
[![docker scout](https://github.com/DBinvent/sge/actions/workflows/scout.yml/badge.svg)](https://github.com/DBinvent/sge/actions/workflows/scout.yml)
[![docker](https://img.shields.io/docker/v/dbinvent/sge?sort=semver&label=docker)](https://hub.docker.com/r/dbinvent/sge)
· [its SBOM](https://github.com/DBinvent/sge/tree/sbom) · [libraries and licenses](https://dbinvent.com/licenses)

Each image as Docker Hub serves it, scanned by Trivy: YT Cluster's every day after the nightly
([.github/workflows](.github/workflows)), Schema Guard's after each publish and
weekly (its own). Before a nightly run publishes YT Cluster, the same gate stops it: Trivy on
the crates of the tested source and on an image of the build, `cargo audit` over ytserv's tree
and its own crates compiled with unsafe code forbidden - a HIGH or CRITICAL finding with a fix,
or a high or critical advisory, or unsafe code publishes nothing (nightly/security.sh
`security_gate`; findings accepted go in [.trivyignore](.trivyignore), each with why). After
each green nightly run each product's SBOMs - CycloneDX, its crates and its image - and Trivy's
result go into its public repository (nightly/security.sh): YT Cluster's in [security/](security/).

We run our tests on Debian-based Linux distributions and can’t give any promises about the compatibility with many other versions and distros, except for those we use ourselves in development now. The suites below run in docker on Ubuntu 24.04 and 26.04 with PostgreSQL 18, and the package suites (lxc/, migrate/) on Ubuntu 24.04; the cargo-make test further down runs in an Ubuntu 22.04 container with PostgreSQL 14 (`./docker.sh`).

YT Cluster is written in Rust and out of habit we use cargo-make in the integration tests.

## News

**2026-10-25 - YT Cluster under Jepsen: 51 findings, every one fixed and retested, none critical from the first run on.** Jepsen is the industry standard for testing data consistency in a cluster, designed to compromise data integrity on purpose: very picky and very aggressive, it forces the very rare cases a production cluster is very unlikely to meet. Its faults on five nodes - partitions, ytserv killed and paused, damaged packets - with Elle checking every transaction, found 49 defects, and the nightly two more. None of the first 30 was a crash or left the cluster going on from a divergent state; the retests found rarer ones, two of which stopped a node from starting after a kill at the wrong moment. Every one is fixed - in YT Cluster 1.20, published on 2026-10-25 (build 1.20.2) - and most of the fixes improve usability: they remove the need for workaround solutions, to meet the expectation of a high level of user-friendly experience. We continue improving and monitoring YT Cluster as new features come, and the Jepsen test project is updated with them. The findings by severity: [jepsen/findings.html](jepsen/findings.html) (to view: [dbinvent.com](https://www.dbinvent.com/cluster/articles/jepsen-findings)), a copy of [the page shared on 2026-10-23](https://claude.ai/artifact/Dtu2vx8WUyNm19J8NBjRFH) brought up to date; every finding and retest: [jepsen/findings.md](jepsen/findings.md); the news: [dbinvent.com](https://www.dbinvent.com/news/yt-cluster-under-jepsen).

## Other tests and reports

Besides the cargo-make integration tests below, this repository holds these
tests, each with its write-up:

| | |
|---|---|
| [llm/](llm/README.md) | `yt_llm`: questions in plain language, answered by PostgreSQL, DataFusion or ClickHouse, on a docker cluster of three YT Cluster and three ClickHouse nodes. The article: [llm/report.md](llm/report.md); the run: [llm/results.md](llm/results.md) |
| [rmc/](rmc/README.md) | resilience and membership under change: three linked clusters (one above two) keep every acknowledged write and their boundaries while nodes are added at runtime on every level, leadership moves, nodes restart, and a whole cluster is replaced one node at a time. The plan: [rmc/plan.md](rmc/plan.md); the run: [rmc/results.md](rmc/results.md) |
| [cluster-test1.md](cluster-test1.md) | where the time goes in a 3-node cluster, against PostgreSQL's own synchronous replication; harness [cluster-test1-matrix.sh](cluster-test1-matrix.sh) |
| [cluster-test2.md](cluster-test2.md) | HPC: subterm leases against the per-statement checkin round trip |
| [cluster-test3.md](cluster-test3.md) | the leader forced onto the node that originates the writes; harness [cluster-test3-matrix.sh](cluster-test3-matrix.sh) |
| [pgbench_single.md](pgbench_single.md) | one plain PostgreSQL per host: TPS per CPU TFLOPS |
| [BENCH.md](BENCH.md) | the plan for pgbench on one PostgreSQL against a cluster, not yet run; its tools are in [bench/](bench/), the multi-host driver in [bench/cluster/](bench/cluster/README.md) |
| [pipeline/](pipeline/README.md) | the on-commit chain pgbench → Python → etcd queue → Python → ClickHouse, and an etcd queue written straight into ClickHouse |
| [topology/](topology/README.md) | one cluster of seven nodes in docker (fixture A, `run_all.sh`): az, tier, shard, write zones, reshape, recon, alerts, blocking, recovery, partitions, rppd server functions, the etcd API, the ClickHouse sink, MPP and DataFusion, jsonb merge, SKV join, the commit path, concurrency, network splits, peer streaming. The plan: [topology/PLAN.md](topology/PLAN.md) |
| [hier/](hier/run_all.sh) | three linked clusters on one network: relations, quorum, dialling, tables across the boundary, neighbours, failover |
| [lxc/](lxc/README.md) | the package in a disposable LXC container: install, `ytctl --batch`, purge and reinstall, the failure cases of each |
| [migrate/](migrate/README.md) | a running database migrated into a four-node cluster in LXC containers: the package on the application's server and its one PostgreSQL restart, then each node joined from a dump of the one before it while every node writes; the databases compared at the end |
| [topo/](topo/README.md) | the runtime topology jobs on the rmc layout: the job layer, az create/delete, moves with purge, approval from above and locks, split/combine, faults, refusals, membership |
| [llm/lab/](llm/lab/test-yt-llm.sh) | `yt_llm` and the models against a live cluster (`YT_LLM_NODES`), not docker - run by hand |
| [mongodb/](mongodb/README.md) | YCSB on two clusters of four CPU-limited nodes over two docker hosts, one after the other: MongoDB (a replica set, every write through its primary) and YT Cluster with DocumentDB and its gateway (every node written, each document merged path by path) - one document, each node's client writing its own path of it; throughput, latency and failed writes per client, and every node the same document at the end; by hand under the nightly's lock (`mongodb/run.sh`), results in [mongodb/results.yaml](mongodb/results.yaml) |
| [pgbench-m2m/](pgbench-m2m/README.md) | many writers to many copies: six nodes over two docker hosts, pgbench on every node's own tables (two clients on one branch row, 0-400 ms apart), `nodes=0` and `nodes=2` by a database and by a schema per node; each cell heals within 100 x the SQL timeout of its load's end - in the nightly, last, after the lanes |
| [jepsen/](jepsen/README.md) | Jepsen: jepsen-io/sql's list-append and rw workloads written on every node at once under partitions, packet faults, ytserv killed and paused, the histories judged by Elle - correctness, no performance graphs; a docker host of five nodes and a control node - run by hand (`jepsen/run.sh`), and four of its cases in the nightly (`jepsen/nightly_cases.sh`). The findings, every one fixed, none critical: [jepsen/findings.md](jepsen/findings.md), one list by severity; one by one in [jepsen/findings.html](jepsen/findings.html); the latest run: [jepsen/results.yaml](jepsen/results.yaml) |
| ytctl's TUI | apart from the nightly: yt-pgxt's `ytctl/tests/tui_test.sh`, a suite per feature (the live tests, then a scripted walk of every screen, `--analyze`: an AI agent answers five questions per feature) - by hand. The nightly runs ytctl's unit tests (unit) and its simple use (lxc) |
| [nightly/](nightly/nightly.sh) | every suite above but llm/lab and ytctl's TUI, and four of jepsen's cases, each night a watched repository changed; publishes the deb and the EL9 rpm when all pass. Results: [nightly/results.yaml](nightly/results.yaml); code coverage: [nightly/coverage.md](nightly/coverage.md), from [nightly/coverage.yaml](nightly/coverage.yaml) |

All of them build from a yt-pgxt checkout next to this one (`YT_PGXT` to point
elsewhere) and read their settings from `.env` (see [env.example](env.example));
rmc/ and llm/ keep their own `.env`.

## Nightly

`nightly/nightly.sh`, from cron at 05:00 UTC on the build host:

1. fingerprints the `.rs` files of every watched repository (yt-pgxt and the
   local repositories its build uses - rppd, sge, diff-doc-rs - plus etcd,
   ytcluster_dist, infra_apt, and ytproxy and ytcluster_ui, which the packages ship;
   never this one), committed or not, and stops when no
   `.rs` file changed since the last tested run - then nothing is built, nothing
   appended to results.yaml, no package made, no message sent, however it was
   started, unless coverage is due (see Coverage): then it runs for that alone;
2. bumps the deb's patch version when it is already published, and sets ytserv's
   version to it: one number for the package and the daemon;
3. builds the extension for every PostgreSQL major and the PostgreSQL 18 package,
   and runs unit (the workspace's unit tests, ytctl's TUI among them), topology (on the regular ytserv), topology-py (fixture A's
   server-function scripts, on ytserv-all, the build with Python functions), hier,
   lxc, migrate (a running database into a cluster), llm, topo (t0-t4, t6), topo
   faults (t5), topo membership (t7) and rmc;
4. when every suite passed - a test of a known gap fails until the gap is fixed,
   so it blocks too - builds the release (every glibc target, EL9, musl) and
   publishes it: the deb to the apt repository, the rpm to its `yum/el9`, the
   tarball of the static binaries to its `dist/`, and the image
   [`dbinvent/yt`](https://hub.docker.com/r/dbinvent/yt) to Docker Hub, built from
   the deb as the repository serves it and started once before it is pushed. Schema
   Guard too, when its version is new to the repository: its deb, its tarball and
   [`dbinvent/sge`](https://hub.docker.com/r/dbinvent/sge);
5. appends the run to `nightly/results.yaml`, oldest first, for a page to read in
   reverse.

`nightly.sh --dry-run` says what a run would do; `--no-publish` tests only. There
is no run without a code change, whatever was asked, but for coverage that is due.

### Coverage

Coverage comes after the release: a night with new code runs plain, and the first
night without any measures code coverage, when `nightly/coverage.yaml` is missing,
written by a run of fewer suites, or outdated: the newest run was all ok and tested
other sources than the last measurement. So the coverage badge is a day late at best.
It counts the lines of YT Cluster's Rust workspace that the unit tests and the
end-to-end suites ran, migrate and jepsen apart, and only a green run counts. That run
is for coverage alone, without those two, and publishes nothing. Each sources get one
try: rename or delete the file and the next such night measures again, unless that
just failed. `--coverage` measures in the run started by hand, new code too: published
if green, and if it fails the next night runs it plain; add `--no-publish` to one with
`--suites`. [nightly/coverage.sh](nightly/coverage.sh) does the work:

- an instrumented ytserv and ytctl (yt-pgxt's own crates only) in a second
  package, which every suite installs instead of the plain one - topology, hier,
  llm, rmc and topo mount a docker volume per suite where the processes write their
  counts, every 5 s so a killed node keeps them; lxc pushes the instrumented
  binaries and copies the counts out before deleting its container;
- the unit tests under `cargo llvm-cov`;
- the report: `nightly/coverage.yaml` (total, per crate, per suite) and a
  `coverage:` percent in the run's results.yaml entry; per-file tables and HTML in
  the run's logs. ytserv's figure goes on the coverage badge (`nightly/badge.py`, served
  as https://apt.dbinvent.com/paks/nightly/coverage.svg, beside `badge.svg` with the
  version and the tests), which dbinvent.com shows and links to the table
  [nightly/coverage.md](nightly/coverage.md).

Needs `cargo-llvm-cov` and `rustup component add llvm-tools-preview` on the build host.

A run that published also renews the regular ytserv's own badge
(`nightly/safety_badge.py`, https://apt.dbinvent.com/paks/nightly/ytserv-safety.svg):
`cargo audit` over the crates in ytserv's tree, and `cargo check -p ytserv` with
unsafe code forbidden (`-F unsafe_code`; cargo caps the lints of registry crates, so
it fails only on unsafe code in ytserv's own crates). Needs `cargo-audit` on the
build host. Both holding, it reads `audit | passed`; otherwise it says what was found. Each
advisory is graded by its CVSS score and named on the badge ("1 medium advisory"): red only
for a high or critical one or unsafe code, yellow for a medium, low or unrated one. The badge is the regular ytserv's only: ytserv-all, the build with Python
functions, holds unsafe code - pyo3, libpython and one call of its own.

## Preparations

This instruction assumes that you have _sudo_ command installed and there is a sudo user in your system. If you have a fresh system installed, no sudo command, or no sudo user in the system, additional steps will be required.

Make sure the _sudo_ command is installed. Under _root_ user, run:

```shell
apt install -y sudo
```

Then create a new user and add it to the sudo group.

```shell
adduser username
adduser username sudo
```

After the log-in with the user created, you can copy-and-paste commands from the next steps and everything should go nice and smooth. To log in with the user created, please run:

```shell
su - username
```

Before you can start YT Cluster Integration Tests, you'll need to install [PostgreSQL](https://www.postgresql.org/download/linux/debian/) server with psql frontend, Rust, cargo-make tool with several dependencies and a few utilities we have adopted in the test scripts. Please run the following command:

```shell
sudo apt update && sudo apt install -y build-essential curl git uuid lsb-release postgresql
```

Now we can install Rust. To save time, we took the instructions from https://rustup.rs for supported Linux distributions. Run the following command:

```shell
curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh
```

![Installing Cargo](https://github.com/DBinvent/yt-cluster-tests/blob/main/images/cargo-installation.jpg?raw=true)

Before Rust will be installed, the script will ask you to specify the settings. Default settings should be OK, you can press ```Enter``` here.

![Configuring the current shell](https://github.com/DBinvent/yt-cluster-tests/blob/main/images/configure-shell-for-cargo.jpg?raw=true)

After Rust is installed, we need to configure current shell:

```shell
source "$HOME/.cargo/env"
```

In our last preparation step we need to install the _cargo-make_ tool that we heavily use in testing.

```shell
cargo install cargo-make
```

Now, everything is ready for the YT Cluster installation and running the integration tests.

## Installing YT Cluster

Please download and install the public signing key:

```shell
curl -fsSL https://apt.dbinvent.com/dev.gpg.key | sudo gpg --dearmor -o /usr/share/keyrings/yt-cluster.gpg
```

Add our repository to your sources.list:

```shell
echo "deb [arch=amd64 signed-by=/usr/share/keyrings/yt-cluster.gpg] https://apt.dbinvent.com yt-cluster restricted" | sudo tee /etc/apt/sources.list.d/yt-cluster.list
```

The repository is served over HTTPS, so `ca-certificates` must be installed; it is on a stock Ubuntu 20.04+ / Debian 10+.

Install the YT Cluster package - the same command updates it: every build of a release carries the release's version (1.20), so `apt upgrade` can miss a new one - `--reinstall` always fetches the newest build:

```shell
sudo apt update && sudo apt install --reinstall yt-cluster
```

The package is dual-licensed: see [License](#license).

Then run `ytctl` to install the PostgreSQL extension, create the configuration table and register the service:

```shell
sudo ytctl
```

And now we are ready to perform the YT Cluster integration tests.

### Without the deb: Docker images and static binaries

Each build the nightly publishes is also an image and a tarball - and Schema
Guard's, when its version is new:

| | |
|---|---|
| [`dbinvent/yt`](https://hub.docker.com/r/dbinvent/yt) | one node: PostgreSQL 18 (the official `postgres:18` image) with the package, and ytserv beside it. Tags: the build, the release (`1.20`), `latest` |
| [`dbinvent/sge`](https://hub.docker.com/r/dbinvent/sge) | Schema Guard: a static `sge` and `psql`, on Alpine |
| [yt-cluster-latest.tar.gz](https://apt.dbinvent.com/paks/yt-cluster-latest.tar.gz) | `ytctl` and `ytserv` static (musl, no glibc), the extension for PostgreSQL 14 to 18, laid out for `/usr/local` |
| [sge-latest.tar.gz](https://apt.dbinvent.com/paks/sge-latest.tar.gz) | `sge`, static |

```shell
docker run -d --name yt1 --hostname yt1 -e POSTGRES_PASSWORD=secret -e POSTGRES_DB=app \
    -p 5441:5432 -v yt1:/var/lib/postgresql dbinvent/yt:1.20
docker exec yt1 psql -U postgres -c "select * from yt_info('o')"    # Term: 1, ..., Leader

docker run --rm -v "$PWD:/work" dbinvent/sge \
    --db_url=postgres://app:secret@db.example.com/app --source_dir=. migrate
```

The image sets a node up by itself, from its environment (`YT_PEERS`,
`YT_CLUSTER`, ...); `ytctl` is in it, not needed for that. A cluster of three with
Docker Compose, adding a node while every node writes, and the settings:
[Running in Docker](https://www.dbinvent.com/cluster/guide/docker). The tarballs:

```shell
curl -fsSLO https://apt.dbinvent.com/paks/yt-cluster-latest.tar.gz
curl -fsSL https://apt.dbinvent.com/paks/yt-cluster-latest.tar.gz.sha256 | sha256sum -c
sudo tar -xzf yt-cluster-latest.tar.gz -C /usr/local
```

## Running the tests

Clone the repository:

```shell
git clone https://github.com/DBinvent/yt-cluster-tests.git
```

Then cd into the yt-cluster-tests directory.

```shell
cd yt-cluster-tests
```

Now you can run an integration test that will locally create three copies of PostgreSQL, run them on different ports as if they were three independent cluster nodes, then run some tests and shut down all nodes.

> Note: the `PG_VER` parameter specifies the PostgreSQL major version installed. Different Linux distributions have different PostgreSQL versions onboard, for example, Debian 12 comes with PostgreSQL 15 and Ubuntu 24.04 with 16; the container of `./docker.sh` has 18.

To run several nodes in parallel:

```shell
cargo make --env PG_VER=18 --env CNT=3
```

To run an individual node with ID=$NODE_ID and psql:
```shell
cargo make --makefile node.toml --env NID=$NODE_ID --env psql=1
```

To run a single node with ID=1 and psql:
```shell
cargo make --makefile node.toml --env NID=1 --env psql=1 --env CNT=1 --env INIT=it_init_single.sql
```

### The database is rebuilt every run

Nothing here keeps a database between runs, on purpose - a test that starts
from whatever the last run left behind is a test whose result depends on the
last run. There is no volume to mount and nothing to clean up: every node is
created from nothing each time, and the schema is created by SQL that runs
as part of starting the node.

Each node gets its own PostgreSQL data directory under `cluster/nodeN`,
created by `initdb` on first use and reused as-is afterwards. `cluster/` is
git-ignored. To start completely fresh - a different `PG_VER`, or a data
directory left in a bad state - delete it:

```shell
rm -rf cluster/
```

The schema is not in the data directory's lineage at all; it is three SQL
scripts, run in this order:

| script | what it creates |
|---|---|
| `it_init.sql` | the `public.yt_config` table, the cluster roster and settings rows in it, the `yt` schema, and `CREATE EXTENSION yt_cluster` |
| `it_prepare_test.sql` | the `yt_config_test_trigger` on `yt_config`, which calls `yt_synchronize()` on every insert, update and delete - this is what puts a row on the wire |
| `it_test.sql` | a sample transaction, for running by hand. The automated cases in `testcases/` do their own inserts instead |

`it_init.sql` is run for you by `node.toml`'s `yt` task before the YT server
starts, so `cargo make` needs no separate setup step. Override which one
with `--env INIT=`; `it_init_single.sql` is the same thing with a one-node
roster, for `--env CNT=1`.

Two rows in `it_init.sql` are worth knowing about before you change
anything:

- the `'N'` rows are the **roster** - one per node, naming every node the
  cluster should expect. They are the same on every node, and a node missing
  from them is a node nobody talks to.
- the `'C'` rows are settings: `log_level`, `verbose`, `ping_tick_sleep_ms`
  and so on. Turning up the logging for a debugging session means editing
  this file, and it takes effect on the next run because the database is
  rebuilt.

### Running manually

You can also play around with the tests, make changes to the scripts, and run the tests manually. For example, you can change the debug level in the `it_init.sql` file.

In general, the script are executed in the following order:

1. `it_init.sql`
2. `it_prepare_test.sql`
3. `it_test.sql`

In three consoles, start a node with different `NID` by executing the following commands:

```shell
cargo make --env PG_VER=18 --makefile node.toml --env psql=1 --env YTSERV_BIN=$(./ytserv_locator.sh) --env NID=1
```
```shell
cargo make --env PG_VER=18 --makefile node.toml --env psql=1 --env YTSERV_BIN=$(./ytserv_locator.sh) --env NID=2
```
```shell
cargo make --env PG_VER=18 --makefile node.toml --env psql=1 --env YTSERV_BIN=$(./ytserv_locator.sh) --env NID=3
```

```shell
#
echo "PG_VER=18" > test.env
echo "psql=1" >> test.env
echo "YTSERV_BIN=$(./ytserv_locator.sh)" >> test.env

cargo make --makefile node.toml --env-file=test.env  --env NID=3
```

to bounce one node use this command to start: (after close psql by \q)
```shell
# for the node ID#3:
cargo make --makefile node.toml --env-file=test.env --env NID=3 --env INIT=select.sql
```


As a result, you should get the following:

- No ERROR messages when nodes have been started.
- You’ll get the node configuration listed in a table-like representation and a psql command line prompt.
- One of the consoles will display its node Leader status:
    ```
    cluster   | E  	| Term: 3, for 6sec., Leader
    ```
  
    While others will display the leader address and port:
    ```
    cluster   | E  	| Term: 3, for 6sec., Leader: 6e..65316e:127.0.0.1:28771
    ```

You can query current cluster state by running:
```
select * from json_to_recordset(yt_info('E')) as x(name text, module text, value text);
```
  
Now, you can run any SQL queries you like on one node and see how it affects the other nodes.

#### Playing with cluster

After you managed to successfully start three nodes of the cluster in the previous section, you can execute any SQL queries you like. [YT Cluster](https://www.dbinvent.com/cluster/) does not have a dedicated master node, so you can start on any node.

You can also execute an existed SQL script, for example, try running a simple test:

```
\i it_test.sql
```

Below is an example of a transaction. Here we will not go into details on how the cluster works, but basically every transaction in the cluster looks like this. On the transaction initiator node, simulate the following transaction:

```
begin;
insert into yt_config(name, value) values ('test0', 'test10');
select yt.yt_complete(true);
commit;
```

Now, check the result on other cluster nodes:

```
select * from yt_config where value = 'test10';
```

To stop a node, run this in the PostgreSQL command prompt:

``` 
\q
```

#### If something goes wrong

To abort tests, run:

```
cargo make killall
```

### Docker

If you have Docker installed, you can play around with tests in a container without messing up the system - the tests' own container, not the node image `dbinvent/yt` above. In order to deploy the container with these tests, run:
```shell
./docker.sh
```

It builds the image and starts a container with this directory bind-mounted
at `/home/rust`, so the nodes' data directories land in `cluster/` on your
machine and the SQL and scripts you edit are the ones that run.

The container declares **no volume for PostgreSQL**, which is deliberate:
see "The database is rebuilt every run" above. The container is disposable,
and so is everything in it - `docker rm` leaves nothing behind but the
`cluster/` directory on your side of the mount.

The image installs the `yt-cluster` package from the apt repository at build
time, so a container is only as current as the image. Rebuild it to pick up
a new package:

```shell
./docker.sh                      # rebuilds; the layers before apt are cached
APT_HOST=<host> ./docker.sh      # another apt repo; APT_HOST_IP=<address> if DNS doesn't know it
```

## License

This repository is dual-licensed the same way as the package: see
[LICENSE](LICENSE) and [PolyForm-Noncommercial-1.0.0.md](PolyForm-Noncommercial-1.0.0.md).

The suites install and test the `yt-cluster` deb package from apt.dbinvent.com; the
nightly also publishes it as an EL9 rpm. The package is dual-licensed:

1. **Free for noncommercial use**, under the
   [PolyForm Noncommercial License 1.0.0](https://polyformproject.org/licenses/noncommercial/1.0.0).
2. **A paid commercial license** from DBinvent for commercial use, on the
   DBinvent Commercial License terms.

Both texts ship in the package, in `/usr/share/doc/yt-cluster/`: `LICENSE` states
the dual license and holds the commercial terms, and
`PolyForm-Noncommercial-1.0.0.md` is the noncommercial license. Beside them,
`lib-licenses.txt` lists the third-party libraries the binaries are built from,
by license. See also
[Licensing](https://www.dbinvent.com/cluster/guide/licensing) on dbinvent.com.
