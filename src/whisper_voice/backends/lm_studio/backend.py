# SPDX-License-Identifier: LicenseRef-PolyForm-Strict-1.0.0
# Copyright (c) 2025-2026 Soroush Yousefpour. All rights reserved.
"""
LM Studio backend implementation for grammar correction.

Handles grammar correction via LM Studio's OpenAI-compatible API.
"""

import time

import requests

from ...config import get_config
from ...engines.remote_support import LOCATION_INTERNET
from ...utils import SERVICE_CHECK_TIMEOUT, log
from ..base import GrammarBackend, endpoint_location, safe_url
from ..modes import get_mode, get_mode_lm_studio_messages


class LMStudioBackend(GrammarBackend):
    """Grammar correction backend using LM Studio's OpenAI-compatible API."""

    def __init__(self):
        self._session = requests.Session()

    @property
    def name(self) -> str:
        return "LM Studio"

    def close(self) -> None:
        """Clean up resources."""
        try:
            self._session.close()
        except Exception:
            pass

    def running(self) -> bool:
        """Check if LM Studio server is running."""
        config = get_config()

        _, error = endpoint_location(config.lm_studio.check_url)
        if error:
            log(f"LM Studio check address refused ({safe_url(config.lm_studio.check_url)}): {error}", "ERR")
            return False

        try:
            r = self._session.get(
                config.lm_studio.check_url,
                timeout=SERVICE_CHECK_TIMEOUT,
                allow_redirects=False,
            )
            return r.status_code == 200
        except (requests.RequestException, ConnectionError):
            return False

    def start(self) -> bool:
        """Check LM Studio availability and verify model."""
        if not self.running():
            log("LM Studio not running - start LM Studio and load a model", "WARN")
            return False

        # Verify model is available
        model_ok, model_info = self._check_model()
        if model_ok:
            log(f"LM Studio ready ({model_info})", "OK")
            return True
        else:
            log(f"LM Studio: {model_info}", "WARN")
            return False

    def fix(self, text: str) -> tuple[str, str | None]:
        """Fix grammar using LM Studio. Delegates to transcription mode."""
        return self.fix_with_mode(text, "transcription")

    def fix_with_mode(self, text: str, mode_id: str) -> tuple[str, str | None]:
        """Fix text using a specific transformation mode."""
        # Validate mode exists before processing
        mode = get_mode(mode_id)
        if not mode:
            log(f"Unknown mode requested: {mode_id}", "ERR")
            return text, f"Unknown mode: {mode_id}"

        config = get_config()

        location, address_error = endpoint_location(config.lm_studio.url)
        if address_error:
            log(f"LM Studio address refused ({safe_url(config.lm_studio.url)}): {address_error}", "ERR")
            return text, address_error

        if not text or len(text.strip()) < 3:
            log("Text too short for mode processing, returning as-is", "INFO")
            return text, None

        # Chunk before building any messages: each chunk builds its own.
        max_chars = config.lm_studio.max_chars
        if max_chars > 0 and len(text) > max_chars:
            return self._fix_in_chunks(text, max_chars, mode_id)

        # Build messages with error handling
        try:
            messages = get_mode_lm_studio_messages(mode_id, text)
        except ValueError as e:
            log(f"Failed to build messages for mode {mode_id}: {e}", "ERR")
            return text, f"Prompt error: {e}"

        log(f"LM Studio fix_with_mode: {mode.name} ({len(text)} chars)", "INFO")

        try:
            # Use shared timeout helper
            timeout = self._get_timeout(config.lm_studio.timeout)

            # Get model ID
            model_id = self._get_model_id()
            if not model_id:
                log("LM Studio: No model available for mode processing", "ERR")
                return text, "No model available"

            # Build request payload (OpenAI chat format)
            payload = {
                "model": model_id,
                "messages": messages,
                "temperature": 0.2,
                "max_tokens": config.lm_studio.max_tokens if config.lm_studio.max_tokens > 0 else 2048,
                "stream": False
            }

            headers = {"Content-Type": "application/json"}
            # LM Studio's placeholder key means nothing to anyone else; it is
            # never sent to a host on the internet.
            if location != LOCATION_INTERNET:
                headers["Authorization"] = "Bearer lm-studio"
            # Redirects stay off: a server must never be able to bounce the
            # text on to a host the address check did not approve.
            try:
                r = self._session.post(
                    config.lm_studio.url, json=payload, headers=headers,
                    timeout=timeout, allow_redirects=False,
                )
            except requests.exceptions.ConnectionError:
                # One silent retry for transient connection resets.
                time.sleep(0.5)
                r = self._session.post(
                    config.lm_studio.url, json=payload, headers=headers,
                    timeout=timeout, allow_redirects=False,
                )
            if r.status_code >= 300:
                message = self._http_error_message(r)
                log(f"LM Studio {message} ({safe_url(config.lm_studio.url)})", "ERR")
                return text, message

            # Parse OpenAI chat completion response
            try:
                data = r.json()
            except ValueError as e:
                log(f"Invalid JSON response from LM Studio: {e}", "ERR")
                return text, "Invalid response"

            choices = data.get("choices", [])
            if not choices:
                log("LM Studio returned empty choices array", "WARN")
                return text, "Empty response"

            message = choices[0].get("message", {})
            if not message:
                log("LM Studio response missing message field", "WARN")
                return text, "Invalid response format"

            result = message.get("content", "").strip()
            if not result:
                log("LM Studio returned empty content", "WARN")
                return text, "Empty response"

            result = self._clean_result(result, text)
            result = self._normalize_leading_spaces(result)

            log(f"LM Studio {mode.name} complete: {len(text)} -> {len(result)} chars", "OK")
            return (result if result else text), None

        except requests.exceptions.ConnectionError as e:
            log(f"LM Studio connection error ({safe_url(config.lm_studio.url)}): {type(e).__name__}", "ERR")
            return text, "LM Studio not responding"
        except requests.exceptions.Timeout:
            log(f"LM Studio timeout for mode {mode_id}", "ERR")
            return text, "Timeout"
        except requests.exceptions.HTTPError as e:
            message = self._http_error_message(e.response)
            log(f"LM Studio {message}", "ERR")
            return text, message
        except Exception as e:
            log(f"Unexpected LM Studio error: {type(e).__name__}: {self._truncate_error(e)}", "ERR")
            return text, self._truncate_error(e)

    # ─────────────────────────────────────────────────────────────────
    # Private methods
    # ─────────────────────────────────────────────────────────────────

    def _check_model(self) -> tuple[bool, str]:
        """Check if the configured model is available."""
        config = get_config()

        try:
            # Get list of available models
            models_url = config.lm_studio.check_url.rstrip("/") + "/v1/models"
            r = self._session.get(models_url, timeout=SERVICE_CHECK_TIMEOUT, allow_redirects=False)

            if r.status_code != 200:
                return False, f"Cannot list models ({self._http_error_message(r)})"

            data = r.json()
            models = data.get("data", [])

            if not models:
                return False, "No models loaded - load a model in LM Studio"

            model_ids = [m.get("id", "") for m in models]

            # If user specified a model, check if it's available
            if config.lm_studio.model:
                if config.lm_studio.model in model_ids:
                    return True, config.lm_studio.model
                else:
                    return False, f"Model '{config.lm_studio.model}' not found. Available: {', '.join(model_ids[:3])}"

            # No model specified, use first available
            first_model = model_ids[0] if model_ids else "unknown"
            return True, first_model

        except Exception as e:
            return False, self._truncate_error(e)

    def _get_model_id(self) -> str:
        """Get the model ID to use for requests."""
        config = get_config()

        # If user specified a model, use it
        if config.lm_studio.model:
            return config.lm_studio.model

        # Otherwise, try to get the first available model
        try:
            models_url = config.lm_studio.check_url.rstrip("/") + "/v1/models"
            r = self._session.get(models_url, timeout=SERVICE_CHECK_TIMEOUT, allow_redirects=False)
            if r.status_code == 200:
                data = r.json()
                models = data.get("data", [])
                if models:
                    return models[0].get("id", "")
        except Exception:
            pass

        return ""

