# sync-command-center.ps1
# SessionEnd hook — classifies session activity and updates AI Command Center data files
# Fires after every Claude Code session (global hook, any project/directory)
# Runs async so it never blocks session teardown
#
# Classification: tries Claude Haiku 4.5 API first; falls back to keyword matching on any error.

$CC_DIR  = "C:\Users\simon\Downloads\claude_code_microapp_jay_E"
$AGENTS  = "$CC_DIR\data\agents.json"
$BACKLOG = "$CC_DIR\data\backlog.json"
$ERR_LOG = "$CC_DIR\data\sync-errors.log"

function Log-Err($msg) {
    $ts = Get-Date -Format "yyyy-MM-ddTHH:mm:ssZ"
    Add-Content -Path $ERR_LOG -Value "[$ts] $msg" -Encoding UTF8
}

# ── Keyword fallback (no API needed) ────────────────────────────────────────
function Get-KeywordClassification($allText) {
    $kw = @{
        researcher = @("research","paper","arxiv","study","analyze","literature","citation",
                       "summarize","findings","model","benchmark","gpt","claude","report")
        builder    = @("build","code","implement","create","fix","debug","html","script",
                       "function","microapp","json","write","edit","deploy","powershell")
        quant      = @("stock","invest","portfolio","signal","market","finance","etf",
                       "dividend","nvda","eqix","smci","nuclear","quant","trading")
        healthops  = @("health","exercise","balance","medicare","fall","physical",
                       "medication","walk","doctor","appointment","caregiver","fitness")
        tutor      = @("learn","teach","explain","quiz","curriculum","understand","concept",
                       "transformer","attention","tutorial","course","lesson")
        archivist  = @("index","archive","tag","memory","organize","document","vault",
                       "markdown","notes","knowledge","categorize")
    }
    $scores = @{}
    foreach ($agent in $kw.Keys) {
        $scores[$agent] = (
            $kw[$agent] | ForEach-Object {
                ([regex]::Matches($allText, [regex]::Escape($_))).Count
            } | Measure-Object -Sum
        ).Sum
    }
    return $scores.GetEnumerator() |
        Where-Object { $_.Value -gt 0 } |
        Sort-Object Value -Descending |
        Select-Object -ExpandProperty Key
}

# ── Haiku API classification ─────────────────────────────────────────────────
function Get-HaikuClassification($userMessages, $toolHints) {
    # Load API key: project .env takes priority, then environment variable
    $apiKey = $env:ANTHROPIC_API_KEY
    $envFile = "C:\Users\simon\Downloads\claude_code_microapp_jay_E\.env"
    if (Test-Path $envFile) {
        Get-Content $envFile | ForEach-Object {
            if ($_ -match '^ANTHROPIC_API_KEY=(.+)$') {
                $val = $matches[1].Trim()
                if ($val -and $val -ne "your-api-key-here") { $apiKey = $val }
            }
        }
    }
    if (-not $apiKey) { return $null }

    # Condense: take first 10 user messages, truncate each to 300 chars
    $condensed = ($userMessages | Select-Object -First 10 | ForEach-Object {
        $m = $_.Trim()
        if ($m.Length -gt 300) { $m = $m.Substring(0, 297) + "..." }
        "- $m"
    }) -join "`n"

    if ($toolHints) { $condensed += "`n`nTools used: $toolHints" }

    $prompt = @"
Classify this Claude Code session. Return ONLY valid JSON, no explanation, no markdown.

Agents available:
- researcher: AI/ML research, papers, arxiv, model comparison, benchmarks, literature review
- builder: coding, implementation, HTML, scripts, debugging, microapps, file editing, PowerShell
- quant: stocks, investments, portfolio, market signals, finance, ETFs, dividends
- healthops: health, exercise, balance drills, Medicare, doctor appointments, fall risk, medications
- tutor: learning, teaching, quizzes, curriculum design, concept explanation, transformers, ML education
- archivist: indexing, archiving, tagging, memory management, organizing documents, notes

User messages from this session:
$condensed

Return JSON with this exact structure (agents array may have 1-3 items, summary max 70 chars):
{"agents":["agent1"],"summary":"What was accomplished this session"}
"@

    $body = @{
        model      = "claude-haiku-4-5-20251001"
        max_tokens = 150
        messages   = @(@{ role = "user"; content = $prompt })
    } | ConvertTo-Json -Depth 5 -Compress

    try {
        $resp = Invoke-RestMethod `
            -Uri "https://api.anthropic.com/v1/messages" `
            -Method Post `
            -Headers @{
                "x-api-key"         = $apiKey
                "anthropic-version" = "2023-06-01"
                "content-type"      = "application/json"
            } `
            -Body $body `
            -TimeoutSec 15

        $raw = $resp.content[0].text.Trim()
        # Strip markdown code fences if Haiku wraps in them
        $raw = $raw -replace '^```json\s*','' -replace '\s*```$',''
        return $raw | ConvertFrom-Json
    } catch {
        Log-Err "Haiku API error: $_"
        return $null
    }
}

# ────────────────────────────────────────────────────────────────────────────
try {
    # Exit gracefully if command center files don't exist
    if (-not (Test-Path $AGENTS)) { exit 0 }

    $data = $input | Out-String | ConvertFrom-Json
    $tp   = $data.transcript_path
    if (-not $tp -or -not (Test-Path $tp)) { exit 0 }

    # ── 1. Parse transcript JSONL ────────────────────────────────────────────
    $userTexts   = @()
    $toolsUsed   = @()
    $firstPrompt = $null

    Get-Content $tp | ForEach-Object {
        try {
            $e = $_ | ConvertFrom-Json
            if ($e.role -eq "user") {
                $txt = if ($e.content -is [string]) {
                    $e.content
                } else {
                    ($e.content | Where-Object { $_.type -eq "text" } | ForEach-Object { $_.text }) -join " "
                }
                if ($txt -and $txt.Length -gt 10) {
                    $userTexts += $txt.Trim()
                    if (-not $firstPrompt -and $txt.Trim().Length -gt 20) {
                        $firstPrompt = $txt.Trim()
                    }
                }
            }
            if ($e.role -eq "assistant" -and $e.content -is [array]) {
                $e.content | Where-Object { $_.type -eq "tool_use" } | ForEach-Object {
                    $toolsUsed += $_.name
                }
            }
        } catch {}
    }

    $allTextLower = ($userTexts -join " ").ToLower()
    if ($allTextLower.Length -lt 30) { exit 0 }  # trivial/empty session

    # ── 2. Build tool hint string for API context ────────────────────────────
    $writeTools  = @("Write", "Edit", "NotebookEdit")
    $searchTools = @("WebSearch", "WebFetch")
    $toolHints   = @()
    if (($toolsUsed | Where-Object { $writeTools  -contains $_ }).Count -gt 0) { $toolHints += "Write/Edit (files modified)" }
    if (($toolsUsed | Where-Object { $searchTools -contains $_ }).Count -gt 0) { $toolHints += "WebSearch/WebFetch (web research)" }
    $toolHintStr = $toolHints -join ", "

    # Also augment allTextLower for keyword fallback
    if (($toolsUsed | Where-Object { $writeTools  -contains $_ }).Count -gt 0) { $allTextLower += " build code implement write edit" }
    if (($toolsUsed | Where-Object { $searchTools -contains $_ }).Count -gt 0) { $allTextLower += " research study arxiv paper" }

    # ── 3. Classify: Haiku API first, keyword fallback ───────────────────────
    $activeAgents = @()
    $summary      = $null
    $usedHaiku    = $false

    $haiku = Get-HaikuClassification -userMessages $userTexts -toolHints $toolHintStr

    if ($haiku -and $haiku.agents -and $haiku.agents.Count -gt 0) {
        # Validate agent names against known set
        $validAgents  = @("researcher","builder","quant","healthops","tutor","archivist")
        $activeAgents = @($haiku.agents | Where-Object { $validAgents -contains $_ })
        $summary      = if ($haiku.summary) { $haiku.summary } else { $null }
        $usedHaiku    = $true
    }

    # Fallback if Haiku returned nothing usable
    if ($activeAgents.Count -eq 0) {
        $activeAgents = @(Get-KeywordClassification -allText $allTextLower)
    }

    if ($activeAgents.Count -eq 0) { exit 0 }

    # ── 4. Build summary string ──────────────────────────────────────────────
    if (-not $summary) {
        $summary = if ($firstPrompt) { $firstPrompt } else { "Session on $(Get-Date -Format 'MMM d')" }
    }
    if ($summary.Length -gt 72) { $summary = $summary.Substring(0, 69) + "..." }
    $now = Get-Date -Format "yyyy-MM-ddTHH:mm:ssZ"

    # ── 5. Update agents.json ────────────────────────────────────────────────
    $agentsData = Get-Content $AGENTS -Raw | ConvertFrom-Json
    foreach ($ag in $agentsData.agents) {
        if ($activeAgents -contains $ag.id) {
            $ag.lastActive  = $now
            $ag.status      = "idle"
            $ag.recentTasks = @(@($summary) + @($ag.recentTasks) | Select-Object -First 5)
        }
    }
    $agentsData.updatedAt = $now
    $agentsData | ConvertTo-Json -Depth 10 | Set-Content -Path $AGENTS -Encoding UTF8

    # ── 6. Update backlog.json: todo → in-progress if 2+ title words match ──
    if (Test-Path $BACKLOG) {
        $bl      = Get-Content $BACKLOG -Raw | ConvertFrom-Json
        $changed = $false
        foreach ($task in $bl.tasks) {
            if ($task.status -eq "todo") {
                $words = ($task.title -split '\s+' | Where-Object { $_.Length -gt 4 }) |
                         ForEach-Object { ($_ -replace '[^a-zA-Z]','').ToLower() } |
                         Where-Object { $_.Length -gt 0 }
                $hits = ($words | Where-Object { $_ -and ($allTextLower -match [regex]::Escape($_)) }).Count
                if ($hits -ge 2) {
                    $task.status    = "in-progress"
                    $task.updatedAt = $now
                    $changed        = $true
                }
            }
        }
        if ($changed) {
            $bl.updatedAt = $now
            $bl | ConvertTo-Json -Depth 10 | Set-Content -Path $BACKLOG -Encoding UTF8
        }
    }

    # ── 7. Write sync log entry (for debugging) ──────────────────────────────
    $syncLog = "$CC_DIR\data\sync-log.jsonl"
    $logEntry = [PSCustomObject]@{
        ts           = $now
        agents       = $activeAgents
        summary      = $summary
        method       = if ($usedHaiku) { "haiku" } else { "keywords" }
        session_id   = $data.session_id
    }
    Add-Content -Path $syncLog -Value ($logEntry | ConvertTo-Json -Compress) -Encoding UTF8

} catch {
    Log-Err "sync-command-center: $_"
}

exit 0
