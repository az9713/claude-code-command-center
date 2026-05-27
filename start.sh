#!/usr/bin/env bash
# AI Command Center — Local Development Server
# Usage: ./start.sh
# Usage with custom port: ./start.sh 3000

set -e

PORT="${1:-8080}"
DIR="$(cd "$(dirname "$0")" && pwd)"

echo ""
echo "  ╔═══════════════════════════════════════════╗"
echo "  ║       AI Command Center                   ║"
echo "  ║       http://localhost:${PORT}                 ║"
echo "  ╚═══════════════════════════════════════════╝"
echo ""
echo "  Press Ctrl+C to stop the server"
echo ""

cd "$DIR"

# Try Python 3
if command -v python3 &>/dev/null; then
    echo "  Using python3"
    python3 -m http.server "$PORT"
elif command -v python &>/dev/null && python --version 2>&1 | grep -q "Python 3"; then
    echo "  Using python"
    python -m http.server "$PORT"
# Try Node.js npx serve
elif command -v npx &>/dev/null; then
    echo "  Python 3 not found — using npx serve"
    npx serve -l "$PORT" .
else
    echo ""
    echo "  ERROR: Could not start server."
    echo "  Please install Python 3 (python.org) or Node.js (nodejs.org)"
    echo ""
    exit 1
fi
