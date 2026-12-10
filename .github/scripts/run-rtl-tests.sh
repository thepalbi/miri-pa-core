#!/usr/bin/env bash
# Runs the RTL test suite inside the Verilator container used by CI.
#
# The verilator/verilator image ships Verilator, a C++ toolchain, make and
# Python. On top of that we need:
#   - uv, to install the Python dependencies pinned in uv.lock (and Python
#     itself, since the image only has 3.12 and the project targets 3.13),
#   - the Docker CLI, because the test harness assembles RISC-V programs by
#     running the toolchain image through the host Docker daemon (the socket
#     is mounted into this container by the workflow).

set -euo pipefail

export DEBIAN_FRONTEND=noninteractive
apt-get update -qq
apt-get install -y -qq --no-install-recommends curl ca-certificates >/dev/null

if ! command -v docker >/dev/null 2>&1; then
    case "$(uname -m)" in
        x86_64) docker_arch=x86_64 ;;
        aarch64 | arm64) docker_arch=aarch64 ;;
        *)
            echo "unsupported architecture: $(uname -m)" >&2
            exit 1
            ;;
    esac
    curl -fsSL "https://download.docker.com/linux/static/stable/${docker_arch}/docker-27.5.1.tgz" -o /tmp/docker.tgz
    tar -xzf /tmp/docker.tgz -C /tmp
    install -m 0755 /tmp/docker/docker /usr/local/bin/docker
fi

if ! command -v uv >/dev/null 2>&1; then
    curl -LsSf https://astral.sh/uv/install.sh | sh
fi
export PATH="${HOME}/.local/bin:${PATH}"

docker version --format 'docker client {{.Client.Version}}'
verilator --version
uv --version

uv sync --frozen

cd rtl_tests
uv run make
