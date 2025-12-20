"""
MCP tool functions for the debug context server.
"""
from __future__ import annotations

import json
import subprocess
import sys
from typing import Dict, List, Optional
from .debug_types import BasicBlock
from .storage import save_code_context

RUNNER_MODULE = "core.block_trace_runner"


def submit_code_context(text: str) -> str:
    """
    Submit code context as raw text.

    Args:
        text: Raw text containing code chunks, explanations, and relationships

    Returns:
        Success message with filename
    """

    return save_code_context(text)


def build_runner_payload(
    *,
    sources: List[Dict[str, str]],
    blocks: List[BasicBlock],
    tests: str = "",
    max_steps: Optional[int] = None,
) -> Dict[str, object]:
    """
    Prepare the JSON payload understood by the tracing subprocess.
    
    Args:
        sources: Required list of source file entries (file_path, code)
        blocks: Required list of BasicBlock objects
        tests: Test code to execute
        max_steps: Optional maximum number of steps
        
    Returns:
        Payload dict for the tracing subprocess
        
    Raises:
        ValueError: If sources or blocks are empty
    """
    if not sources:
        raise ValueError("sources is required for build_runner_payload")
    if not blocks:
        raise ValueError("blocks is required for build_runner_payload")
    
    payload = {
        "sources": sources,
        "blocks": [block.to_dict() for block in blocks],
        "tests": tests,
    }
    if max_steps is not None:
        payload["max_steps"] = max_steps
    return payload


def run_with_block_tracing_subprocess(
    payload: Dict[str, object],
    timeout: float = 5.0,
) -> Dict[str, object]:
    """
    Execute the tracing runner as a subprocess and return its JSON response.
    
    Args:
        payload: Required payload from build_runner_payload
        timeout: Subprocess timeout in seconds
        
    Returns:
        Response dict from the tracing subprocess
    """
    
    # Log payload summary before subprocess execution
    sources_count = len(payload.get("sources", []))
    blocks_count = len(payload.get("blocks", []))
    tests_preview = str(payload.get("tests", ""))[:200]
    print(
        f"[mcp_tools] Starting block tracing subprocess:",
        f"sources={sources_count}, blocks={blocks_count}, "
        f"tests_preview={tests_preview}...",
        file=sys.stderr,
    )
    
    encoded = json.dumps(payload)
    print(f"[mcp_tools] Subprocess payload size: {len(encoded)} bytes", file=sys.stderr)
    
    print(f"[mcp_tools] Executing subprocess: {sys.executable} -m {RUNNER_MODULE}", file=sys.stderr)
    process = subprocess.run(
        [sys.executable, "-m", RUNNER_MODULE],
        input=encoded,
        capture_output=True,
        text=True,
        timeout=timeout,
        check=False,
    )

    print(
        f"[mcp_tools] Subprocess completed: returncode={process.returncode}, "
        f"stdout_len={len(process.stdout)}, stderr_len={len(process.stderr or '')}",
        file=sys.stderr,
    )

    stdout = process.stdout.strip()
    try:
        response = json.loads(stdout or "{}")
    except json.JSONDecodeError as e:
        print(
            f"[mcp_tools] ERROR: Failed to parse subprocess JSON response: {e}",
            file=sys.stderr,
        )
        print(f"[mcp_tools] Raw stdout: {stdout[:500]}", file=sys.stderr)
        response = {"ok": False, "error": {"message": f"Failed to parse subprocess response: {e}"}}
    
    response["returncode"] = process.returncode
    if process.stderr:
        response["stderr"] = process.stderr
        print(f"[mcp_tools] Subprocess stderr captured ({len(process.stderr)} chars)", file=sys.stderr)
    
    # Log response summary
    trace_count = len(response.get("trace", []))
    has_error = response.get("error") is not None
    has_source_errors = response.get("source_loading_errors", [])
    print(
        f"[mcp_tools] Subprocess response summary: trace_entries={trace_count}, "
        f"has_error={has_error}, source_loading_errors={len(has_source_errors)}",
        file=sys.stderr,
    )
    
    return response



