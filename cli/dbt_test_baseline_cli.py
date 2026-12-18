"""
dbt-test-baseline: command line wrapper around the dbt_test_baseline operations.

It turns ordinary command line arguments into the YAML of `dbt run-operation --args`
and runs the dbt executable, so it works with dbt v1 (dbt-core) and dbt v2 alike.

    dbt-test-baseline add orders_amount_matches_payments 12 57 --reason "legacy" --tag legacy
    dbt-test-baseline sync orders_amount_matches_payments --reason "initial baseline"
    dbt-test-baseline status --target prod

The common dbt options (--target, --profile, --project-dir, --profiles-dir, --vars) are
passed to dbt; anything else for dbt goes after `--`.
"""

from __future__ import annotations

import argparse
import json
import os
import re
import shlex
import subprocess
import sys

__version__ = "0.1.0"

_INT = re.compile(r"-?(0|[1-9][0-9]*)")
_FLOAT = re.compile(r"-?(0|[1-9][0-9]*)\.[0-9]+")


def parse_value(text: str, as_string: bool = False):
    """A key value from the command line: integers, decimals and `null` are typed, the rest is a string."""
    if text == "null":
        return None
    if as_string:
        return text
    if _INT.fullmatch(text):
        return int(text)
    if _FLOAT.fullmatch(text):
        return float(text)
    return text


def parse_key(text: str, as_string: bool = False):
    """`12` -> 12; `order_id=12,line=3` -> {"order_id": 12, "line": 3} (composite key)."""
    if "=" not in text:
        return parse_value(text, as_string)
    key = {}
    for part in text.split(","):
        column, sep, value = part.partition("=")
        if not sep or not column:
            raise argparse.ArgumentTypeError(f"bad composite key {text!r}: expected col=value,col=value")
        key[column.strip()] = parse_value(value, as_string)
    return key


DBT_OPTIONS = (("-t", "--target"), ("--profile",), ("--project-dir",), ("--profiles-dir",), ("--vars",))


def build_parser() -> argparse.ArgumentParser:
    dbt_options = argparse.ArgumentParser(add_help=False)
    group = dbt_options.add_argument_group("dbt options (passed to dbt)")
    for flags in DBT_OPTIONS:
        group.add_argument(*flags, dest="dbt_" + flags[-1].lstrip("-").replace("-", "_"))

    parser = argparse.ArgumentParser(
        prog="dbt-test-baseline",
        description="Manage dbt_test_baseline baselines. Other dbt options go after `--`.",
    )
    parser.add_argument("--version", action="version", version=f"%(prog)s {__version__}")
    parser.add_argument(
        "--dbt-bin",
        default=os.environ.get("DBT_BIN", "dbt"),
        help="dbt executable (default: $DBT_BIN or `dbt` from PATH)",
    )
    parser.add_argument("--dry-run", action="store_true", help="print the dbt command instead of running it")
    sub = parser.add_subparsers(dest="operation", required=True, metavar="operation")

    def keys_arguments(p):
        p.add_argument("keys", nargs="*", metavar="KEY",
                       help="key values: `12`, or `col=value,col=value` for a composite key; `null` is NULL")
        p.add_argument("--string-keys", action="store_true",
                       help="treat every key value except `null` as a string (`0012` stays `0012`)")
        p.add_argument("--where", help="extra SQL predicate")

    def add_parser(name, **kwargs):
        return sub.add_parser(name, parents=[dbt_options], **kwargs)

    p = add_parser("add", help="move rows from the inbox into the baseline")
    p.add_argument("test", help="test name or unique_id")
    keys_arguments(p)
    p.add_argument("--reason", help="why these rows are accepted")
    p.add_argument("--tag", dest="tags", action="append", help="tag; repeat for several")
    p.add_argument("--expires-at", help="timestamp after which the rows count as new again")
    p.add_argument("--added-by", help="who accepts the rows (default: $DBT_TEST_BASELINE_USER, $USER, target.user)")

    p = add_parser("remove", help="delete baseline entries")
    p.add_argument("test", help="test name or unique_id")
    keys_arguments(p)
    p.add_argument("--all", action="store_true", help="remove every entry")

    p = add_parser("sync", help="add the whole inbox, then prune")
    p.add_argument("test", nargs="?", help="test name or unique_id (default: every baselined test)")
    p.add_argument("--reason")
    p.add_argument("--tag", dest="tags", action="append")
    p.add_argument("--added-by")

    for name, help_text in (
        ("prune", "delete resolved entries"),
        ("refresh", "rebuild inboxes and status views from the audit tables"),
        ("status", "summary per test"),
    ):
        p = add_parser(name, help=help_text)
        p.add_argument("test", nargs="?", help="test name or unique_id (default: every baselined test)")

    return parser


def operation_args(ns: argparse.Namespace) -> dict:
    """The `--args` mapping of the dbt operation; options left out are not sent."""
    args: dict = {}
    if getattr(ns, "test", None):
        args["test"] = ns.test
    if getattr(ns, "keys", None):
        args["keys"] = [parse_key(k, ns.string_keys) for k in ns.keys]
    for name in ("where", "reason", "tags", "expires_at", "added_by"):
        value = getattr(ns, name, None)
        if value:
            args[name] = value
    if getattr(ns, "all", False):
        args["all"] = True
    return args


def dbt_command(ns: argparse.Namespace, passthrough: list[str]) -> list[str]:
    # JSON is valid YAML, and json.dumps quotes every string safely
    cmd = [ns.dbt_bin, "run-operation", f"dbt_test_baseline.{ns.operation}", "--args", json.dumps(operation_args(ns))]
    for flags in DBT_OPTIONS:
        value = getattr(ns, "dbt_" + flags[-1].lstrip("-").replace("-", "_"), None)
        if value is not None:
            cmd += [flags[-1], value]
    return cmd + passthrough


def main(argv: list[str] | None = None) -> int:
    argv = list(sys.argv[1:] if argv is None else argv)
    passthrough: list[str] = []
    if "--" in argv:
        split = argv.index("--")
        argv, passthrough = argv[:split], argv[split + 1:]
    ns = build_parser().parse_args(argv)
    cmd = dbt_command(ns, passthrough)
    if ns.dry_run:
        print(shlex.join(cmd))
        return 0
    try:
        return subprocess.call(cmd)
    except FileNotFoundError:
        print(f"dbt-test-baseline: dbt executable not found: {ns.dbt_bin} (set --dbt-bin or $DBT_BIN)", file=sys.stderr)
        return 127


if __name__ == "__main__":
    sys.exit(main())
