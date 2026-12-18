"""
Scenario harness: drives the dbt CLI as a subprocess, so the very same scenarios run on
dbt v1 (dbt-core) and dbt v2 (Fusion).

Environment:
  DBT_BIN     dbt executable (default: the project's .venv dbt, i.e. dbt-core)
  DBT_TARGET  profile target: postgres | duckdb (default: postgres)
"""

from __future__ import annotations

import json
import os
import re
import subprocess
import sys
import uuid
from pathlib import Path

import pytest

PROJECT_DIR = Path(__file__).resolve().parents[1]
REPO_DIR = PROJECT_DIR.parent
CLI = REPO_DIR / "cli" / "dbt_test_baseline_cli.py"
DBT_BIN = os.environ.get("DBT_BIN", str(REPO_DIR / ".venv" / "bin" / "dbt"))
DBT_TARGET = os.environ.get("DBT_TARGET", "postgres")
PG = {"host": "localhost", "port": int(os.environ.get("POSTGRES_PORT", "55432")),
      "user": "dbt", "password": "dbt", "dbname": "dbt_test_baseline"}


def _engine() -> str:
    out = subprocess.run([DBT_BIN, "--version"], capture_output=True, text=True).stdout
    return "fusion" if re.search(r"\bdbt 2\.", out) else "core"


ENGINE = _engine()


def pytest_report_header(config):
    return f"dbt engine: {ENGINE} ({DBT_BIN}), target: {DBT_TARGET}"


def pytest_collection_modifyitems(config, items):
    for item in items:
        marker = item.get_closest_marker("engine")
        if marker and marker.args[0] != ENGINE:
            item.add_marker(pytest.mark.skip(reason=f"{marker.args[0]}-only scenario"))


class Dbt:
    def __init__(self, schema: str, tmp_path: Path):
        self.schema = schema
        self.env = {
            **os.environ,
            "DBT_PROFILES_DIR": str(PROJECT_DIR),
            "DBT_SCHEMA": schema,
            "DUCKDB_PATH": str(tmp_path / "it.duckdb"),
            "DBT_SEND_ANONYMOUS_USAGE_STATS": "false",
            "DO_NOT_TRACK": "1",
        }
        self.duckdb_path = tmp_path / "it.duckdb"

    # -- running dbt -------------------------------------------------------------
    def run(self, *args: str, vars: dict | None = None, check: bool | None = None,
            env: dict | None = None) -> "DbtResult":
        cmd = [DBT_BIN, *args, "--target", DBT_TARGET]
        if vars is not None:
            cmd += ["--vars", json.dumps(vars)]
        proc = subprocess.run(cmd, cwd=PROJECT_DIR, env={**self.env, **(env or {})}, capture_output=True, text=True)
        result = DbtResult(proc, PROJECT_DIR / "target" / "run_results.json" if args[0] in ("build", "test") else None)
        if check is True:
            assert proc.returncode == 0, result.output
        elif check is False:
            assert proc.returncode != 0, result.output
        return result

    def build(self, vars: dict | None = None) -> "DbtResult":
        return self.run("build", vars=vars)

    def test(self, select: str | None = None, vars: dict | None = None) -> "DbtResult":
        return self.run(*(["test", "--select", select] if select else ["test"]), vars=vars)

    def op(self, macro: str, check: bool | None = True, vars: dict | None = None, env: dict | None = None,
           **args) -> "DbtResult":
        return self.run("run-operation", f"dbt_test_baseline.{macro}", "--args", json.dumps(args),
                        vars=vars, check=check, env=env)

    def cli(self, *args: str, check: bool = True, env: dict | None = None) -> "DbtResult":
        """Run the dbt-test-baseline command line wrapper against this project."""
        cmd = [sys.executable, str(CLI), "--dbt-bin", DBT_BIN, *args, "--target", DBT_TARGET]
        proc = subprocess.run(cmd, cwd=PROJECT_DIR, env={**self.env, **(env or {})}, capture_output=True, text=True)
        result = DbtResult(proc, None)
        if check:
            assert proc.returncode == 0, result.output
        return result

    # -- reading the warehouse ---------------------------------------------------
    def query(self, sql: str) -> list[tuple]:
        sql = sql.format(s=self.schema)
        if DBT_TARGET == "postgres":
            import psycopg2

            with psycopg2.connect(**PG) as conn, conn.cursor() as cur:
                cur.execute(sql)
                return cur.fetchall()
        import duckdb

        with duckdb.connect(str(self.duckdb_path), read_only=True) as conn:
            return conn.execute(sql).fetchall()

    def ids(self, sql: str) -> list:
        return sorted(row[0] for row in self.query(sql))

    def exists(self, schema_suffix: str, table: str) -> bool:
        rows = self.query(
            "select count(*) from information_schema.tables "  # views included
            f"where table_schema = '{self.schema}{schema_suffix}' and table_name = '{table}'"
        )
        return rows[0][0] > 0

    def cleanup(self) -> None:
        if DBT_TARGET == "postgres":
            import psycopg2

            with psycopg2.connect(**PG) as conn, conn.cursor() as cur:
                cur.execute(
                    "select nspname from pg_namespace where nspname like %s", (self.schema + "%",)
                )
                for (name,) in cur.fetchall():
                    cur.execute(f'drop schema "{name}" cascade')


class DbtResult:
    def __init__(self, proc: subprocess.CompletedProcess, run_results: Path | None):
        self.proc = proc
        self.returncode = proc.returncode
        self.output = proc.stdout + proc.stderr
        self.results: dict[str, dict] = {}
        if run_results and run_results.exists():
            for r in json.loads(run_results.read_text())["results"]:
                name = r["unique_id"].split(".")[2]
                self.results[name] = r

    def status(self, test: str) -> str:
        assert test in self.results, f"{test} not in results:\n{self.output}"
        return self.results[test]["status"]

    def failures(self, test: str) -> int:
        assert test in self.results, f"{test} not in results:\n{self.output}"
        return self.results[test]["failures"]


@pytest.fixture(scope="session", autouse=True)
def _deps():
    env = {**os.environ, "DBT_PROFILES_DIR": str(PROJECT_DIR)}
    subprocess.run([DBT_BIN, "deps"], cwd=PROJECT_DIR, env=env, check=True, capture_output=True)


@pytest.fixture
def dbt(tmp_path, request):
    schema = "it_" + uuid.uuid4().hex[:8]
    d = Dbt(schema, tmp_path)
    yield d
    d.cleanup()
