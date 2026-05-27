# Automatic Session Logging — Hook System

Every Claude Code session is automatically analyzed when it ends. The dashboard
updates without you asking — open the Agent Map after finishing a session and
the right agent card is already updated.

---

## How it works

```
Claude Code session ends
        │
        ▼
~/.claude/hooks/sync-command-center.ps1 fires (async, background)
        │
        ├─ Reads session transcript JSONL
        ├─ Extracts your typed messages (skips tool outputs)
        │
        ├─ Tries Claude Haiku 4.5 API  ──→  success: AI understands context
        │         │ (fails or no key)
        │         └──────────────────→  fallback: keyword matching
        │
        ├─ Updates data/agents.json
        │     • matched agent(s): lastActive=now, recentTasks prepended, status=idle
        │
        ├─ Updates data/backlog.json
        │     • tasks with 2+ title keywords in session → todo→in-progress
        │
        └─ Appends one line to data/sync-log.jsonl
```

Refresh the browser after a session to see the changes.

---

## Files involved

| File | Purpose |
|------|---------|
| `~/.claude/hooks/sync-command-center.ps1` | Main hook script |
| `~/.claude/settings.json` | Registers the hook under `SessionEnd` |
| `.env` (project root) | Holds `ANTHROPIC_API_KEY` for Haiku classification |
| `data/agents.json` | Updated: lastActive, recentTasks, status |
| `data/backlog.json` | Updated: task status todo→in-progress |
| `data/sync-log.jsonl` | Audit log: one JSON line per session |
| `data/sync-errors.log` | Error log: any hook failures |

---

## Classification: Haiku vs keywords

### Haiku 4.5 (when API key is set)

The hook sends only your user messages (not tool outputs) to Claude Haiku 4.5.
Input is condensed: first 10 messages, each capped at 300 characters.
Output is a tiny JSON: `{"agents":["builder"],"summary":"What was done"}`.

**Cost:** ~$0.003–0.008 per session. Under $0.30/month at daily use.

Haiku understands context — it correctly classifies sessions like:
- "What's the IRMAA bracket?" → **healthops** (no 'health' keyword needed)
- "NVDA earnings look strong" → **quant** (no 'stock' keyword needed)
- "Fix the hook script" → **builder** (understands coding intent)

### Keyword matching (fallback)

Used when no API key is present, or if the Haiku call fails. Scores each agent
domain by counting keyword occurrences in your messages. Free and always works,
but less accurate on ambiguous or shorthand sessions.

The hook never fails silently — if Haiku errors, keywords run automatically.

---

## Configuration

### Setting up the API key

1. Get your key: [console.anthropic.com/settings/keys](https://console.anthropic.com/settings/keys)
2. Edit `.env` in the project root:

```env
ANTHROPIC_API_KEY=sk-ant-api03-your-actual-key-here
```

3. No restart needed — the hook reads `.env` on every session end.

### Priority order for the API key

```
.env file (project root)  ←  checked first
    ↓ (not found or placeholder)
ANTHROPIC_API_KEY env var  ←  checked second
    ↓ (not set)
Keyword fallback            ←  always works
```

---

## What gets updated

### agents.json

For each matched agent:
- `lastActive` → set to now (ISO 8601)
- `status` → reset to `"idle"`
- `recentTasks` → session summary prepended, array capped at 5 entries

### backlog.json

For each `"todo"` task: extracts words >4 chars from the title, checks if ≥2
appear in your session messages. If yes, status moves to `"in-progress"`.

### sync-log.jsonl

One append per session:
```json
{"ts":"2026-05-27T14:32:00Z","agents":["builder","researcher"],"summary":"Implement Haiku classification in session hook","method":"haiku","session_id":"abc123"}
```

`method` is either `"haiku"` or `"keywords"` — useful for debugging.

---

## Agent keyword map (fallback)

| Agent | Trigger keywords |
|-------|-----------------|
| researcher | research, paper, arxiv, study, analyze, literature, citation, benchmark, gpt, claude |
| builder | build, code, implement, create, fix, debug, html, script, microapp, deploy, powershell |
| quant | stock, invest, portfolio, signal, market, finance, etf, dividend, nvda, eqix, nuclear |
| healthops | health, exercise, balance, medicare, fall, physical, medication, walk, doctor, appointment |
| tutor | learn, quiz, curriculum, explain, transformer, attention, tutorial, course, concept |
| archivist | index, archive, tag, memory, organize, document, vault, markdown, notes, knowledge |

Tool signals also feed classification:
- `Write` / `Edit` / `NotebookEdit` used → adds builder signals
- `WebSearch` / `WebFetch` used → adds researcher signals

---

## Debugging

**Nothing updated after a session?**
1. Check `data/sync-errors.log` — errors land here with timestamps
2. Check `data/sync-log.jsonl` — if there's no new entry, the hook didn't fire
3. Verify the hook is registered: open `~/.claude/settings.json`, look for `sync-command-center.ps1` in `SessionEnd`
4. Run a quick syntax check:
   ```powershell
   $e=$null; [System.Management.Automation.Language.Parser]::ParseFile("$HOME\.claude\hooks\sync-command-center.ps1",[ref]$null,[ref]$e); $e
   ```

**Haiku not being used?**
- Check `.env` contains a real key (not `your-api-key-here`)
- Check `data/sync-log.jsonl` — if `"method":"keywords"` every time, the API call is failing
- Errors from the API call appear in `data/sync-errors.log` with prefix `Haiku API error:`

---

## Hook registration in settings.json

```json
"SessionEnd": [
  {
    "hooks": [{
      "type": "command",
      "command": "powershell.exe -NoProfile -ExecutionPolicy Bypass -File \"C:\\Users\\simon\\mms\\scripts\\capture-session-end.ps1\""
    }]
  },
  {
    "hooks": [{
      "type": "command",
      "command": "powershell.exe -NoProfile -ExecutionPolicy Bypass -File \"C:\\Users\\simon\\.claude\\hooks\\sync-command-center.ps1\"",
      "async": true
    }]
  }
]
```

`async: true` means Claude Code doesn't wait for the script — it fires in the background
and the session ends immediately. The dashboard updates a few seconds later.
