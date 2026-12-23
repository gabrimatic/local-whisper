# SPDX-License-Identifier: LicenseRef-PolyForm-Strict-1.0.0
# Copyright (c) 2025-2026 Soroush Yousefpour. All rights reserved.
"""One memory rule for everything in the service that runs on MLX."""

from .utils import log

# MLX keeps freed buffers for reuse and, left alone, never gives them back.
# Work that frees a new buffer size on every step (Qwen3-ASR decoding, Kokoro
# reading a long text) then parks tens of gigabytes there: two minutes of
# Qwen3 audio held about 20 GB, and ten minutes ran a 48 GB Mac out of memory.
# The models reuse far less than this limit, and they run no slower with it.
BUFFER_CACHE_LIMIT_BYTES = 1 << 30

_limited = False


def limit_buffer_cache() -> None:
    """Cap MLX's cache of freed buffers for this process. Safe to call often."""
    global _limited
    if _limited:
        return
    try:
        import mlx.core as mx

        mx.set_cache_limit(BUFFER_CACHE_LIMIT_BYTES)
        _limited = True
    except Exception as e:
        log(f"Could not limit the MLX buffer cache: {e}", "WARN")
