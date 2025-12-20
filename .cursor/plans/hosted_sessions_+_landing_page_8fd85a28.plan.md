---
name: Hosted sessions + landing page
overview: Add per-connection session isolation for hosted multi-user usage, and add a landing page that shows MCP setup instructions unless a session query param is present (in which case the CFG debugger UI loads).
todos:
  - id: backend-session-storage
    content: Scope contexts/ and instructions/ reads/writes by session across graph generation and HTTP endpoints.
    status: pending
  - id: backend-byok-api-key
    content: Require BYOK LLM API key (per session) and use it for all LLM calls (no server-owned keys).
    status: pending
  - id: mcp-deeplink-session
    content: Inject MCP SSE connection_id into tool args and return UI link with ?session=... in the tool response.
    status: pending
  - id: frontend-landing-page
    content: Add setup landing screen when no session param; show debugger UI when session param exists.
    status: pending
  - id: frontend-session-api
    content: Append session param to frontend API requests so UI reads the right session data.
    status: pending
---

## Hosted sessions + landing page plan

### Goal

- Make the hosted backend safe for multiple simultaneous IDE users by scoping stored artifacts (CFG contexts, instructions) to a **session**.
- Make the hosted frontend show a **Setup / How to use** screen at `/` when no `?session=...` is provided, and show the existing CFG debugger UI when `?session=...` exists.

### Definition of done

- Two concurrent sessions do not overwrite or read each other’s files (contexts + instructions).
- The UI at `/` shows a setup/landing page unless `?session=...` is present.
- All frontend requests that read/write session data include `?session=...`.
- The backend uses a per-session BYOK API key for LLM calls (not a shared env var key).
- The tool response contains a deep link to the UI with `?session=<connection_id>`.

### Current behavior (why sessions are needed)

- The backend returns the **single most recent** file in `contexts/` to everyone (global state), via `get_most_recent_context_json()`.
- The backend saves instructions into a single global `instructions/` directory.

These are shared across all users, so users will overwrite/see each other’s results.

### Design

- **Session identifier**: query parameter `session` (string).
- **Session source**: MCP SSE `connection_id` becomes the `session` value.
- **Storage layout** (relative to repo root `mcp/`):
- `mcp/contexts/<session>/YYYY-MM-DD_HH-MM.json`
- `mcp/instructions/<session>/YYYY-MM-DD_HH-MM.txt`
- **BYOK API key**:
- Provided by the IDE user via MCP config (recommended: header `X-BugPoint-LLM-API-Key`).
- Stored **in-memory** keyed by session; never written to disk.
- Must be redacted from logs and exception output.
- Has TTL (e.g. 60 minutes since last use) and is removed on SSE disconnect.

### API contract (what calls what)

- **Frontend → Backend**:
- `GET /get_control_flow_diagram?session=<session>`
- `POST /execute_test_cases?session=<session>`
- `POST /send_debugger_response?session=<session>` (or whichever endpoint writes instructions)
- **MCP tool call → Backend**:
- Tool receives `session_id` injected from SSE `connection_id`
- Tool resolves API key (tool arg OR header) and stores it in session store
- Tool returns a UI link: `${BUGPOINT_UI_URL}?session=<session_id>`

## Backend changes (Python)

### 0) Add per-session in-memory store (BYOK API key + TTL)

Problem today:

- Graph generation currently reads `GROQ_API_KEY` from backend environment (server-owned key).

Target behavior:

- The user supplies their own API key once per session (via MCP tool call).
- Backend stores it in memory keyed by `session` (SSE `connection_id`).
- Subsequent backend work for that session resolves the stored key and uses it for LLM calls (UI requests only need `?session=...`).

Implementation sketch:

- Add a small in-memory session store (new module), e.g. `mcp/core/session_store.py`:
- `set_session_api_key(session_id: str, api_key: str) -> None`
- `get_session_api_key(session_id: str) -> str` (raises if missing/expired)
- `delete_session(session_id: str) -> None`
- Track `last_used_at` and expire keys after TTL (e.g. 60 minutes).
- Logging/security requirements:
- Never log the raw key (mask as `sk-...<last4>` or similar).
- Ensure exception traces do not include headers/tool args with secrets.

### 1) Thread `session_id` + `api_key` into graph generation and file IO

- Update [`mcp/core/create_ctrlflow_json.py`](mcp/core/create_ctrlflow_json.py)
- Update the main entry point to accept both:
- `session_id: str | None`
- `api_key: str` (required in hosted mode)
- Replace environment-key usage (e.g. `os.getenv("GROQ_API_KEY")`) with the explicit `api_key` parameter.
- If `session_id` is present, write under `contexts/<session_id>/...`.

### 2) Read “most recent CFG” per session (query param)

- Update [`mcp/api/control_flow.py`](mcp/api/control_flow.py)
- Change `get_control_flow_diagram()` to accept `session: str | None` (from query param).
- When session is present, call `get_most_recent_context_json(contexts_dir=os.path.join("contexts", session))`.
- When session is missing, return the current empty-graph fallback (so the landing page doesn’t error).

### 3) Save / fetch instructions per session

- Update [`mcp/api/debug_fix_instructions.py`](mcp/api/debug_fix_instructions.py)
- Extend `send_debugger_response(..., output_dir="instructions")` and `get_most_recent_instructions(instructions_dir="instructions")` to optionally scope to `instructions/<session>`.

### 4) Plumb `session` through FastAPI endpoints (query param)

- Update [`mcp/main.py`](mcp/main.py)
- `/get_control_flow_diagram`: accept `session` query param and pass it to `get_control_flow_diagram()`.
- `/execute_test_cases`: accept `session` query param and write instruction files into `instructions/<session>`.
- `/send_debugger_response`: accept `session` query param and pass into `send_debugger_response()`.

### 5) Make the MCP tool deep-link into the UI with the correct session + store BYOK key

- Update [`mcp/main.py`](mcp/main.py)
- Modify the MCP tool handler to accept:
- `session_id: str | None = None` (injected from `connection_id`)
- `api_key: str | None = None` (optional tool arg override)
- Resolve the BYOK key in this order:
- `api_key` tool arg if provided, else
- HTTP header `X-BugPoint-LLM-API-Key`
- Validate:
- `session_id` is present
- a key was resolved
- Store the key in the session store under `session_id`.
- Run graph generation for the session using the stored key.
- Return UI deep link: `${BUGPOINT_UI_URL}?session=${session_id}`

### 6) Ensure the MCP SSE transport injects `session_id` reliably

- Update [`mcp/core/mcp_routes.py`](mcp/core/mcp_routes.py)
- In `process_mcp_request()` when handling `tools/call`, inject the extracted `connection_id` into the tool arguments as `session_id` if not already present.
- Remove/disable the unsafe fallback that picks the “first available connection” when `connection_id` is missing (multi-user correctness).
- On SSE disconnect: delete the in-memory session entry (at least the BYOK key).

## Frontend changes (React)

### 1) Add landing screen when no `?session=...`

- Update [`client/src/App.tsx`](client/src/App.tsx)
- Wrap the existing debugger UI with a top-level check:
- If `new URLSearchParams(window.location.search).get("session")` is falsy → render `SetupScreen`
- Else → render the existing debugger UI
- Optional cleanup: extract existing app UI into `DebuggerApp` to keep `App.tsx` small.

### 2) Implement `SetupScreen` content

- Add a component like [`client/src/components/SetupScreen.tsx`](client/src/components/SetupScreen.tsx)
- Show:
- What BugPoint is (2–4 sentences)
- A numbered workflow:

    1. Add MCP server config
    2. Restart IDE
    3. Ask the agent to call the BugPoint tool
    4. Click the returned UI link (contains `?session=...`)
    5. Use the CFG + timeline UI as normal

- A single copy/paste-friendly `mcp.json` snippet with placeholders (do not hardcode deployment URLs elsewhere on the page):
```json
{
  "mcpServers": {
    "bugpoint": {
      "type": "sse",
      "url": "YOUR_BUGPOINT_MCP_SSE_URL",
      "env": {
        "BUGPOINT_LLM_API_KEY": "YOUR_LLM_API_KEY"
      },
      "headers": {
        "X-BugPoint-LLM-API-Key": "${BUGPOINT_LLM_API_KEY}"
      }
    }
  }
}
```




- Add one short instruction line near the snippet:
- “Replace `YOUR_BUGPOINT_MCP_SSE_URL` and `YOUR_LLM_API_KEY` with your values.”

### 3) Scope UI API calls by session

- Update [`client/src/lib/api.ts`](client/src/lib/api.ts)
- Add a small helper to read `session` from `window.location.search`.
- Append `?session=...` to:
- `fetchControlFlow()` request path
- `executeTestCases()` request path
- Any other backend calls that read/write session-scoped artifacts (e.g. debugger response endpoints)

## Deployment notes (Dokploy)

- Configure frontend env var:
- `VITE_API_BASE_URL=https://api.<your-domain>`
- Backend env var:
- `BUGPOINT_UI_URL=https://<your-ui-domain>`
- Backend should **not** require a shared `GROQ_API_KEY` env var in BYOK mode.
- Optional hardening:
- Add retention/cleanup for old `contexts/<session>` and `instructions/<session>` folders (e.g. delete after 24h–7d) to avoid unbounded disk growth.

## Test plan

- Open UI without `?session=` → setup screen renders and no backend errors.
- Open UI with `?session=abc` before any run → shows “No diagram available” (or similar) without crashing.
- Trigger MCP tool call from IDE → tool returns UI link containing `?session=<connection_id>`.
- Two separate IDE clients run concurrently → each sees only their own CFG/instructions.
```mermaid
sequenceDiagram
participant IDE_A
participant IDE_B
participant MCP_API
participant UI

IDE_A->>MCP_API: GET /sse
MCP_API-->>IDE_A: connection_id=A
IDE_B->>MCP_API: GET /sse
MCP_API-->>IDE_B: connection_id=B

IDE_A->>MCP_API: POST /sse/message tools/call (X-Connection-ID=A)
MCP_API->>MCP_API: save contexts/A/<timestamp>.json
MCP_API-->>IDE_A: UI_link?session=A

IDE_B->>MCP_API: POST /sse/message tools/call (X-Connection-ID=B)
MCP_API->>MCP_API: save contexts/B/<timestamp>.json
MCP_API-->>IDE_B: UI_link?session=B

UI->>MCP_API: GET /get_control_flow_diagram?session=A
MCP_API-->>UI: contexts/A latest
UI->>MCP_API: GET /get_control_flow_diagram?session=B
MCP_API-->>UI: contexts/B latest





```