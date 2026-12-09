# YT Cluster integration tests - moved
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

The YT Cluster test suites now live in **[yt-cluster-lite/tests](https://github.com/DBinvent/yt-cluster-lite/tree/main/tests)**,
beside the extension and the lite node they test, under yt-cluster-lite's MIT license.

This repository is archived and read-only. Its history, past releases and Actions runs stay here for
reference; new suites, fixes and nightly results go to yt-cluster-lite.

| was here | now |
|---|---|
| `topology/`, `hier/`, `lxc/`, `migrate/`, `rmc/`, `topo/`, `llm/`, `jepsen/`, `pgbench-m2m/`, ... | [`yt-cluster-lite/tests/`](https://github.com/DBinvent/yt-cluster-lite/tree/main/tests) - the same folders |
| `nightly/` (the nightly run, `results.yaml`) | [`yt-cluster-lite/tests/nightly/`](https://github.com/DBinvent/yt-cluster-lite/tree/main/tests/nightly) |
| the Trivy scan of `dbinvent/yt:latest` (`trivy.yml`) | [`yt-cluster-lite`'s `trivy-image.yml`](https://github.com/DBinvent/yt-cluster-lite/actions/workflows/trivy-image.yml) |

To run them:

```
git clone https://github.com/DBinvent/yt-cluster-lite.git
cd yt-cluster-lite/tests
```
