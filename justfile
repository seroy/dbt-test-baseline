# Development tasks. The package itself is only macros/; everything here is dev tooling.

v2_version := "2.0.20"

# start Postgres for the integration tests
up:
    docker compose up -d --wait

down:
    docker compose down -v

# install dev environments: dbt v1 (.venv) and dbt v2 (.venv-v2)
setup:
    uv sync
    uv venv -q --allow-existing .venv-v2
    uv pip install -q --python .venv-v2 "dbt=={{v2_version}}"

# scenarios on dbt v1 (dbt-core): postgres and duckdb
test-v1 *ARGS: up
    DBT_TARGET=postgres uv run pytest {{ARGS}}
    DBT_TARGET=duckdb uv run pytest {{ARGS}}

# scenarios on dbt v2: duckdb (postgres is experimental in v2 and crashes on connect)
test-v2 *ARGS:
    DBT_TARGET=duckdb DBT_BIN={{justfile_directory()}}/.venv-v2/bin/dbt uv run pytest {{ARGS}}

test-all *ARGS: (test-v1 ARGS) (test-v2 ARGS)

# check that development files never ship with the package
check-package:
    #!/usr/bin/env bash
    set -euo pipefail
    files=$(git archive HEAD | tar -t)
    if echo "$files" | grep -Eq '^(integration_tests/|cli/|pyproject.toml|justfile|docker-compose.yml|\.github/)'; then
        echo "development files leak into the package archive:"; echo "$files"; exit 1
    fi
    echo "$files"

# install the local command line wrapper as `dbt-test-baseline` (editable: changes apply at once)
cli-install:
    uv tool install --force --editable ./cli

# build the command line wrapper wheel and sdist into dist/
cli-build:
    uv build ./cli --out-dir dist
