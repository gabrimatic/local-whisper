# SPDX-License-Identifier: LicenseRef-PolyForm-Strict-1.0.0
# Copyright (c) 2025-2026 Soroush Yousefpour. All rights reserved.
"""
Product contract checks for user-facing copy and source-of-truth metadata.
"""

import re
import tomllib
from importlib import metadata
from pathlib import Path

from packaging.requirements import Requirement

ROOT = Path(__file__).resolve().parents[1]


def _read(relative_path: str) -> str:
    return (ROOT / relative_path).read_text(encoding="utf-8")


def _uses(workflow: str, action: str, version: str) -> bool:
    """True when the workflow uses the action at this version, by tag or by commit SHA pinned to it."""
    pattern = rf"uses: {re.escape(action)}@(?:{re.escape(version)}\b|[0-9a-f]{{40}} # {re.escape(version)}\b)"
    return re.search(pattern, workflow) is not None


def test_apple_intelligence_requirement_is_consistent():
    """Apple Intelligence copy should match the public macOS 26+ requirement."""
    paths = [
        "setup.sh",
        "src/whisper_voice/backends/__init__.py",
        "src/whisper_voice/grammar.py",
        "src/whisper_voice/cli/doctor.py",
        "LocalWhisperUI/Sources/LocalWhisperUI/OnboardingView.swift",
        "LocalWhisperUI/Sources/LocalWhisperUI/GrammarPanel.swift",
    ]

    for path in paths:
        content = _read(path)
        assert "macOS 15+" not in content, path
        # "macOS 26+" and "macOS 26 or later" both state the same requirement;
        # no surface may name any other version.
        stated = re.findall(r"macOS (\d+)(?:\+| or later)", content)
        assert stated, path
        assert set(stated) == {"26"}, path


def test_apple_intelligence_optional_install_is_gated_to_macos_26():
    """Setup and doctor should not install Foundation Models support on unsupported macOS versions."""
    setup = _read("setup.sh")
    doctor = _read("src/whisper_voice/cli/doctor.py")

    assert 'if [[ "$MACOS_MAJOR" -ge 26 ]]' in setup
    assert "macos_major >= 26" in doctor


def test_user_facing_privacy_copy_allows_setup_network_access():
    """Privacy copy should not imply setup, model downloads, or updates never use the network."""
    paths = [
        "src/whisper_voice/__init__.py",
        "LocalWhisperUI/Sources/LocalWhisperUI/AboutView.swift",
        "LocalWhisperUI/Sources/LocalWhisperUI/OnboardingView.swift",
    ]

    for path in paths:
        content = _read(path).lower()
        assert "no internet" not in content, path
        assert "everything runs on your mac" not in content, path


def test_project_does_not_use_mlx_audio_runtime():
    """mlx-audio is the runtime of the optional engines and the Kokoro voice.

    It is declared as a dependency and imported lazily inside
    engines/mlx_engine.py, engines/qwen3_asr.py and tts/kokoro_tts.py; nothing
    on the default path (registry, model status, transcriber, service start,
    setup, Parakeet) touches it, so the default engine never pays for it.
    """
    pyproject = tomllib.loads(_read("pyproject.toml"))
    assert any(
        Requirement(dep).name == "mlx-audio" for dep in pyproject["project"]["dependencies"]
    ), "pyproject.toml must declare mlx-audio"

    checked_paths = [
        "setup.sh",
        "src/whisper_voice/engines/__init__.py",
        "src/whisper_voice/engines/status.py",
        "src/whisper_voice/transcriber.py",
        "src/whisper_voice/app.py",
        "src/whisper_voice/engines/parakeet.py",
    ]
    for path in checked_paths:
        content = _read(path).lower()
        assert "mlx-audio" not in content, path
        assert "mlx_audio" not in content, path

    engine = _read("src/whisper_voice/engines/mlx_engine.py")
    import_lines = [
        line for line in engine.splitlines()
        if re.match(r"\s*(from|import)\s+mlx_audio\b", line)
    ]
    assert import_lines, "engines/mlx_engine.py should load the mlx-audio runtime"
    assert all(line[:1].isspace() for line in import_lines), (
        "mlx_audio must be imported inside a function, not at module import"
    )


def test_qwen3_product_surfaces_offer_both_supported_mlx_models():
    """The two maintained bf16 variants should be explicit in app and CLI configuration."""
    swift_settings = _read("LocalWhisperUI/Sources/LocalWhisperUI/EngineSettingsSections.swift")
    cli_editor = _read("src/whisper_voice/cli/editor.py")
    cli_help = _read("src/whisper_voice/cli/main.py")

    for content in (swift_settings, cli_editor):
        assert "mlx-community/Qwen3-ASR-1.7B-bf16" in content
        assert "mlx-community/Qwen3-ASR-0.6B-bf16" in content

    assert "Higher quality" in swift_settings
    assert "Lower memory" in swift_settings
    assert "lw engine qwen3_asr [1.7b|0.6b]" in cli_help


def test_qwen3_docs_state_runtime_boundary_and_variant_tradeoff():
    """Public docs must distinguish the community MLX path from Qwen's official runtime."""
    paths = [
        "README.md",
        "doc/product/engines.mdx",
        "doc/reference/configuration.mdx",
    ]

    for path in paths:
        content = _read(path)
        assert "mlx-community/Qwen3-ASR-1.7B-bf16" in content, path
        assert "mlx-community/Qwen3-ASR-0.6B-bf16" in content, path
        assert "community-maintained" in content, path
        assert "official PyTorch" in content, path
        assert "memory" in content.lower(), path
        assert "latency" in content.lower(), path


def test_qwen3_vocabulary_context_is_visible_and_capability_gated():
    """Product surfaces must explain the bounded local Vocabulary integration."""
    swift_settings = _read("LocalWhisperUI/Sources/LocalWhisperUI/EngineSettingsSections.swift")
    vocabulary_panel = _read("LocalWhisperUI/Sources/LocalWhisperUI/VocabularyPanel.swift")
    cli_editor = _read("src/whisper_voice/cli/editor.py")
    pyproject = tomllib.loads(_read("pyproject.toml"))

    assert "Use Vocabulary as context" in swift_settings
    assert "4,096 characters" in swift_settings
    assert "local context before transcription" in vocabulary_panel
    assert "Qwen vocabulary" in cli_editor
    assert any(dep.startswith("mlx-audio") for dep in pyproject["project"]["dependencies"])

    for path in (
        "README.md",
        "doc/product/engines.mdx",
        "doc/reference/configuration.mdx",
        "doc/reference/security.mdx",
    ):
        content = _read(path)
        assert "Vocabulary" in content, path
        assert "context" in content.lower(), path
        assert "4,096" in content, path
        assert "local" in content.lower(), path


def test_recommended_install_path_uses_homebrew_and_guided_setup():
    """Recommended install copy should lead with one command and finish with lw setup."""
    readme = _read("README.md")
    install_doc = _read("doc/reference/installation.mdx")
    installer = _read("install.sh")
    cli = _read("src/whisper_voice/cli/main.py")

    assert "https://gabrimatic.github.io/local-whisper/install.sh" in readme
    assert "https://gabrimatic.github.io/local-whisper/install.sh" in install_doc
    assert "raw.githubusercontent.com/gabrimatic/local-whisper/main/install.sh" not in readme
    assert "raw.githubusercontent.com/gabrimatic/local-whisper/main/install.sh" not in install_doc
    assert "brew install gabrimatic/local-whisper/local-whisper" in install_doc
    assert "lw setup" in install_doc
    assert "brew install gabrimatic/local-whisper/local-whisper" in installer
    assert 'elif cmd in ("setup", "install")' in cli
    combined = "\n".join([readme, install_doc, installer])
    assert "begin" + "ner" not in combined.lower()


def test_service_controls_are_clear_near_setup_docs():
    """Non-technical users should see service control commands before deep CLI details."""
    readme = _read("README.md")
    quickstart = _read("doc/quickstart.mdx")
    install_doc = _read("doc/reference/installation.mdx")

    for content in [readme, quickstart, install_doc]:
        assert "lw status    # Check whether Local Whisper is running" in content
        assert "lw start     # Start it again" in content
        assert "lw stop      # Stop it" in content
        assert "lw restart   # Stop and start cleanly" in content
        assert "Only one service can run at a time" in content


def test_legacy_docs_directory_has_moved_to_mintlify_doc():
    """The old docs directory should be represented only in the Mintlify doc source."""
    assert not (ROOT / "docs").exists()

    for path in [
        "doc/reference/configuration.mdx",
        "doc/reference/installation.mdx",
        "doc/product/mobile.mdx",
    ]:
        assert (ROOT / path).is_file(), path


def test_readme_links_to_published_documentation_site():
    """README should send readers to the published docs, not local source files."""
    readme = _read("README.md")

    assert "https://gabrimatic.github.io/local-whisper/" in readme
    assert "https://gabrimatic.github.io/local-whisper/reference/installation/" in readme
    assert "https://gabrimatic.github.io/local-whisper/reference/configuration/" in readme
    assert "https://gabrimatic.github.io/local-whisper/product/mobile/" in readme
    assert "[doc/" not in readme
    assert "](doc/" not in readme


def test_github_pages_auto_deploys_mintlify_doc_updates():
    """App docs pushes to main should automatically publish the Mintlify export to Pages."""
    workflow = _read(".github/workflows/docs-pages.yml")

    assert "push:" in workflow
    assert "branches: [main]" in workflow
    assert '"doc/**"' in workflow
    assert '"install.sh"' in workflow
    assert '".github/workflows/docs-pages.yml"' in workflow
    assert "runs-on: ubuntu-latest" in workflow
    assert "pages: write" in workflow
    assert "id-token: write" in workflow
    assert "FORCE_JAVASCRIPT_ACTIONS_TO_NODE24" not in workflow
    assert "pull_request:" in workflow
    assert "if: github.event_name != 'pull_request'" in workflow
    assert "cancel-in-progress: true" in workflow
    assert "cp ../install.sh ../_site/install.sh" in workflow
    assert "Deploy GitHub Pages" in workflow
    assert _uses(workflow, "actions/deploy-pages", "v5")


def test_general_ci_does_not_run_expensive_jobs_for_docs_only_changes():
    """Docs-only updates should use the Ubuntu Pages workflow instead of full CI."""
    workflow = _read(".github/workflows/ci.yml")

    assert '      - "doc/**"' in workflow
    assert '      - "README.md"' in workflow
    assert '      - ".github/workflows/docs-pages.yml"' in workflow
    assert "group: ci-${{ github.event_name == 'pull_request' && github.ref || github.sha }}" in workflow
    assert "cancel-in-progress: true" in workflow
    assert "setup.sh syntax check" in workflow
    assert "runs-on: ubuntu-latest" in workflow
    assert "mint " not in workflow
    assert "needs.changes.outputs.swift == 'true'" in workflow
    assert "needs.changes.outputs.flutter == 'true'" in workflow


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


def test_github_actions_use_current_node24_ready_actions():
    """CI should avoid deprecated Node 20 GitHub Actions runtimes."""
    workflow = _read(".github/workflows/ci.yml")
    pages_workflow = _read(".github/workflows/docs-pages.yml")
    dependabot = _read(".github/dependabot.yml")

    combined_workflows = f"{workflow}\n{pages_workflow}"

    assert _uses(workflow, "actions/checkout", "v7")
    assert _uses(pages_workflow, "actions/checkout", "v7")
    assert not _uses(combined_workflows, "actions/checkout", "v6")
    assert _uses(workflow, "actions/setup-python", "v7")
    assert _uses(pages_workflow, "actions/setup-node", "v7")
    assert _uses(workflow, "dorny/paths-filter", "v4")
    assert 'package-ecosystem: "github-actions"' in dependabot
    assert dependabot.count('interval: "monthly"') == dependabot.count("package-ecosystem:")
    assert dependabot.count("groups:") == dependabot.count("package-ecosystem:")


def test_ci_runs_flutter_static_and_widget_gates():
    """The mobile app is a public product surface and should be covered by CI."""
    workflow = _read(".github/workflows/ci.yml")
    dependabot = _read(".github/dependabot.yml")

    assert "src/flutter/local_whisper" in workflow
    assert "flutter analyze" in workflow
    assert "flutter test" in workflow
    assert 'package-ecosystem: "pub"' in dependabot
    assert 'directory: "/src/flutter/local_whisper"' in dependabot


def test_android_release_manifest_allows_model_downloads():
    """Release APKs merge only the main manifest, so it must declare network access for model packs."""
    manifest = _read("src/flutter/local_whisper/android/app/src/main/AndroidManifest.xml")

    assert '<uses-permission android:name="android.permission.INTERNET" />' in manifest
    assert '<uses-permission android:name="android.permission.RECORD_AUDIO" />' in manifest


def test_android_keyboard_honors_quick_insert_setting():
    """The Android input method should match the app's keyboard quick-insert toggle."""
    keyboard = _read(
        "src/flutter/local_whisper/android/app/src/main/kotlin/info/gabrimatic/localwhisper/LocalWhisperInputMethodService.kt"
    )

    # The toggle the app saves gates the quick-insert punctuation row.
    assert 'prefs().getBoolean("quickInsert", true)' in keyboard
    assert "if (quickInsertEnabled())" in keyboard
    gated = keyboard.split("if (quickInsertEnabled())", 1)[1].split("\n        }\n", 1)[0]
    for insert in ('commit(", ")', 'commit(". ")', 'commit("? ")', 'commit("! ")'):
        assert insert in gated
    # Inserting the latest transcript is always offered, whatever the toggle.
    assert '"Insert latest transcript"' in keyboard
    assert '"Insert latest transcript"' not in gated
    # The keyboard is rebuilt each time it shows, so a changed toggle applies.
    assert "override fun onStartInputView(" in keyboard
    assert "setInputView(buildKeyboard())" in keyboard


def test_pydantic_core_pin_matches_pydantic_runtime_requirement():
    """The packaged Kokoro path must not ship mismatched pydantic-core wheels."""
    pyproject = tomllib.loads(_read("pyproject.toml"))
    dependencies = set(pyproject["project"]["dependencies"])
    pydantic_requirement = next(Requirement(value) for value in dependencies if value.startswith("pydantic=="))
    core_requirement = next(
        Requirement(value) for value in metadata.requires("pydantic") or []
        if Requirement(value).name == "pydantic-core"
    )

    assert "pyobjc-framework-AVFoundation>=12.2" in dependencies
    assert "pyobjc-framework-ApplicationServices>=12.2" in dependencies
    assert metadata.version("pydantic") in pydantic_requirement.specifier
    assert not any(dependency.startswith("pydantic-core==") for dependency in dependencies)
    assert metadata.version("pydantic-core") in core_requirement.specifier
