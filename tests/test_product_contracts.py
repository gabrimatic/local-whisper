# SPDX-License-Identifier: LicenseRef-PolyForm-Strict-1.0.0
# Copyright (c) 2025-2026 Soroush Yousefpour. All rights reserved.
"""
Product contract checks for user-facing copy and source-of-truth metadata.
"""

import re
import tomllib
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def _read(relative_path: str) -> str:
    return (ROOT / relative_path).read_text(encoding="utf-8")


def test_configuration_reference_matches_generated_default_config():
    """The full TOML reference should stay aligned with generated config files."""
    from whisper_voice.config.schema import DEFAULT_CONFIG

    docs = _read("doc/reference/configuration.mdx")
    match = re.search(r"```toml\n(.*?)\n```", docs, re.DOTALL)
    assert match is not None

    default_config = tomllib.loads(DEFAULT_CONFIG)
    documented_config = tomllib.loads(match.group(1))

    assert documented_config.keys() == default_config.keys()
    for section in default_config:
        assert documented_config[section].keys() == default_config[section].keys(), section
