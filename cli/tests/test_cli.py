"""Unit tests of the argument handling; the end-to-end runs are in integration_tests/scenarios."""

import json
import sys
from pathlib import Path

import pytest

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

import dbt_test_baseline_cli as cli  # noqa: E402


def command(*argv):
    ns = cli.build_parser().parse_args(list(argv))
    return cli.dbt_command(ns, [])


def args_of(*argv):
    cmd = command(*argv)
    return json.loads(cmd[cmd.index("--args") + 1])


@pytest.mark.parametrize("text, expected", [
    ("12", 12), ("-3", -3), ("1.5", 1.5), ("null", None), ("0012", "0012"), ("abc", "abc"),
])
def test_parse_value(text, expected):
    assert cli.parse_value(text) == expected


def test_string_keys_keep_null():
    assert args_of("add", "t", "0012", "12", "null", "--string-keys")["keys"] == ["0012", "12", None]


def test_composite_keys():
    assert args_of("add", "t", "a=2,b=null", "a=1,b=x")["keys"] == [{"a": 2, "b": None}, {"a": 1, "b": "x"}]


def test_add_arguments():
    assert args_of("add", "t", "12", "57", "--reason", "it's legacy", "--tag", "a", "--tag", "b",
                   "--expires-at", "2027-01-01", "--added-by", "me") == {
        "test": "t", "keys": [12, 57], "reason": "it's legacy", "tags": ["a", "b"],
        "expires_at": "2027-01-01", "added_by": "me",
    }


def test_dbt_options_are_passed_and_not_taken_as_keys():
    cmd = command("add", "t", "12", "--target", "prod", "--vars", "{x: 1}")
    assert json.loads(cmd[cmd.index("--args") + 1])["keys"] == [12]
    assert cmd[-4:] == ["--target", "prod", "--vars", "{x: 1}"]


def test_passthrough_after_double_dash(capsys):
    assert cli.main(["--dry-run", "status", "--", "--no-partial-parse"]) == 0
    assert capsys.readouterr().out.strip().endswith("--no-partial-parse")


def test_optional_test():
    assert args_of("sync", "--reason", "init") == {"reason": "init"}
    assert args_of("prune") == {}
