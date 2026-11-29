#!/bin/bash
set -Eeu

sudo mkdir -p /var/log/yt-cluster/
sudo chmod a+rw /var/log/yt-cluster

sudo apt-get update
echo "refresh yt-cluster..."
# a build of the same release keeps its version (1.20): --only-upgrade alone can miss it
sudo apt-get install --only-upgrade --reinstall yt-cluster
sudo localedef -i en_US -f UTF-8 en_US.UTF-8

sudo service postgresql start # required for ytsetup

echo
echo "Please ignore errors as of systemctl is not working on Docker, and the final"
echo "self-test failing since YtServ isn't actually running until docker_bootstrap.sh does"
echo

# No -g: PgBouncer is optional and the package ships none - with -g ytctl looked for its
# pgbouncerxa, found none and stopped before the extension was installed, which `|| true` hid:
# `create extension yt_cluster` then failed in docker_post_bootstrap.sh. A plain COMMIT is a
# cluster commit by the extension's yt_cluster.auto_complete
sudo /usr/local/bin/ytctl-glibc2_35 --batch -v -s --docker_bootstrap ./docker_bootstrap.sh || true

echo "\$@" | sudo tee -a ./docker_bootstrap.sh > /dev/null
echo
echo "Restarting Postgres to activate YtServ configuration..."
echo

sudo service postgresql restart || bash # activate yt.node


$@
