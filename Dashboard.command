#!/bin/sh
# Bank statement dashboard launcher for macOS and Linux.
#
# Double-click this file in Finder for a menu, or run it with a command:
#   ./Dashboard.command update    import new statements, publish, then open the editor
#   ./Dashboard.command import    choose downloaded PDFs (or pass their paths), then update
#   ./Dashboard.command refresh   import and publish without opening the editor
#   ./Dashboard.command build     import new statements and rebuild the dashboard only
#   ./Dashboard.command publish   publish the current dashboard to Cloudflare
#   ./Dashboard.command edit      open the dashboard with editable categories
#   ./Dashboard.command sync      only sync the code with GitHub
#
# Every run first syncs the code with GitHub (see sync below), so this Mac
# always has the latest version.
#
# Statements, the ledger and the generated dashboard live in data/, which is
# git-ignored.
set -u

ROOT="$(cd -- "$(dirname -- "$0")" && pwd)"
DATA="$ROOT/data"
# The separate Investment project (holdings for the Net worth section) sits
# next to this folder on the Desktop.
INVESTMENT="$(dirname -- "$ROOT")/Investment"
cd "$ROOT" || exit 1

PYTHON=python3
if [ -x "$ROOT/.venv/bin/python" ]; then
    PYTHON="$ROOT/.venv/bin/python"
fi

# Block commits that contain anything listed in the git-ignored
# data/private_terms.txt (names, account numbers, address, employer...).
# Reinstalled on every run so the hooks stay in place.
install_privacy_hooks() {
    HOOKS="$(git rev-parse --git-path hooks 2>/dev/null)" || return 0
    mkdir -p "$HOOKS"
    for HOOK in pre-commit commit-msg; do
        ARGS='--staged'
        [ "$HOOK" = commit-msg ] && ARGS='--message "$1"'
        cat > "$HOOKS/$HOOK" <<HOOK
#!/bin/sh
# Installed by Dashboard.command: keep personal details out of this public repo.
PY=python3
[ -x .venv/bin/python ] && PY=.venv/bin/python
exec "\$PY" src/privacy_check.py $ARGS
HOOK
        chmod +x "$HOOKS/$HOOK"
    done
}
install_privacy_hooks

# Keep this Mac's copy of the code in step with GitHub before every run: offer
# to commit and push local code changes, then bring in anything new from GitHub.
# data/ is git-ignored, so statements, the ledger and the dashboard never leave
# this machine. Any problem only prints a warning; the dashboard still runs.
sync() {
    if ! command -v git >/dev/null 2>&1 || ! git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
        return 0
    fi
    if ! git rev-parse --abbrev-ref '@{u}' >/dev/null 2>&1; then
        echo "Code sync skipped: this branch does not track a GitHub branch."
        echo
        return 0
    fi
    echo "Syncing the code with GitHub..."

    if [ -n "$(git status --porcelain)" ]; then
        echo "Local code changes:"
        git status --short
        if [ "${1:-}" = "--non-interactive" ]; then
            echo "Using local code changes for this refresh."
        else
            printf "Commit and push them to GitHub? [Y/n]: "
            read -r ANSWER
            case "${ANSWER:-y}" in
                [Yy]*)
                    printf "Describe the change [Update from Mac]: "
                    read -r MESSAGE
                    git add -A
                    # Belt and braces for a public repo: nothing private may be committed.
                    if git diff --cached --name-only | grep -Eq '^data/|\.pdf$|(^|/)index\.html$|\.csv$|statement_password'; then
                        git reset -q
                        echo "Stopped: a private file was about to be committed. Nothing was committed." >&2
                    else
                        git commit -q -m "${MESSAGE:-Update from Mac}" && echo "Committed."
                    fi
                    ;;
                *) echo "Left uncommitted." ;;
            esac
        fi
    fi

    if ! git fetch -q 2>/dev/null; then
        echo "Could not reach GitHub, so the code was not synced. Continuing with this copy."
        echo
        return 0
    fi
    BEHIND=$(git rev-list --count 'HEAD..@{u}')
    AHEAD=$(git rev-list --count '@{u}..HEAD')
    if [ "$BEHIND" -gt 0 ]; then
        if [ -n "$(git status --porcelain)" ]; then
            echo "GitHub has $BEHIND new commit(s), but they were not pulled because of the uncommitted changes above."
        elif git merge -q --ff-only '@{u}' 2>/dev/null || git merge -q --no-edit '@{u}' 2>/dev/null; then
            echo "Pulled $BEHIND new commit(s) from GitHub."
        else
            git merge --abort 2>/dev/null
            echo "GitHub's changes conflict with this copy, so nothing was pulled. Ask for help merging them." >&2
        fi
        AHEAD=$(git rev-list --count '@{u}..HEAD')
    fi
    if [ "$AHEAD" -gt 0 ]; then
        if git push -q 2>/dev/null; then
            echo "Pushed $AHEAD commit(s) to GitHub."
        else
            echo "Could not push to GitHub; the commits stay on this Mac and will be pushed next time." >&2
        fi
    fi
    if [ "$BEHIND" -eq 0 ] && [ "$AHEAD" -eq 0 ]; then
        echo "Code is already up to date with GitHub."
    fi
    echo
}

build() {
    mkdir -p "$DATA/inbox"
    echo "Updating bank statement dashboard..."
    echo
    "$PYTHON" src/bank_statement_dashboard.py \
        --statement-dir "$DATA" \
        --archive --bulk \
        --history-file "$DATA/bank_transactions.csv" \
        --categories-file "$DATA/merchant_categories.json" \
        --reconciliation-file "$DATA/statement_reconciliation.json" \
        --import-log-file "$DATA/statement_import_log.json" \
        --output-html "$DATA/index.html" \
        --investment-dir "$INVESTMENT" \
        --price-cache-file "$DATA/price_history.json" \
        --net-worth-settings "$DATA/net_worth_settings.json" "$@"
}

select_pdfs() {
    osascript <<'APPLESCRIPT'
set selectedFiles to choose file with prompt "Select your downloaded bank statement PDFs" of type {"com.adobe.pdf"} default location (path to downloads folder) with multiple selections allowed
set filePaths to {}
repeat with selectedFile in selectedFiles
    set end of filePaths to POSIX path of selectedFile
end repeat
set text item delimiters of AppleScript to linefeed
return filePaths as text
APPLESCRIPT
}

import_pdfs() {
    if [ "$#" -eq 0 ]; then
        if [ "$(uname -s)" != Darwin ]; then
            echo "Drop PDF statements into data/inbox, then run Update."
            return 0
        fi
        SELECTED=$(select_pdfs) || return 0
        while IFS= read -r FILE; do
            [ -n "$FILE" ] && set -- "$@" "$FILE"
        done <<EOF
$SELECTED
EOF
    fi
    [ "$#" -gt 0 ] || return 0
    update --copy-statements "$@"
}

check_pdfs() {
    if [ "$#" -eq 0 ] && [ "$(uname -s)" = Darwin ]; then
        SELECTED=$(select_pdfs) || return 0
        while IFS= read -r FILE; do
            [ -n "$FILE" ] && set -- "$@" "$FILE"
        done <<EOF
$SELECTED
EOF
        [ "$#" -gt 0 ] || return 0
    fi
    if [ "$#" -gt 0 ]; then
        set -- --statement-file "$@"
    fi
    "$PYTHON" src/bank_statement_dashboard.py --check --statement-dir "$DATA" \
        --categories-file "$DATA/merchant_categories.json" \
        --history-file "$DATA/bank_transactions.csv" \
        --reconciliation-file "$DATA/statement_reconciliation.json" \
        --import-log-file "$DATA/statement_import_log.json" "$@"
}

# Upload data/index.html to Cloudflare. The dashboard embeds every transaction,
# so it is published from this machine and never committed. Needs Node.js; the
# first run opens a browser to sign in to Cloudflare.
publish() {
    if [ ! -f "$DATA/index.html" ]; then
        echo "data/index.html not found. Run the dashboard update first." >&2
        return 1
    fi
    if ! command -v npx >/dev/null 2>&1; then
        echo "Node.js (npx) is not installed, so the dashboard was not published." >&2
        echo "Install it from https://nodejs.org and run this again." >&2
        return 1
    fi
    # Publish from a folder that holds nothing but the page and its headers.
    rm -rf deploy/site
    mkdir deploy/site
    cp "$DATA/index.html" deploy/_headers deploy/site/
    npx --yes wrangler@4 deploy --config deploy/wrangler.jsonc
}

# Serve the dashboard on localhost so category edits save back to data/.
edit() {
    if [ ! -f "$DATA/index.html" ]; then
        echo "data/index.html not found. Run the dashboard update first." >&2
        return 1
    fi
    # Ask the OS for a free local port so an old dashboard process cannot block
    # a new launch. The server is still bound to localhost only.
    PORT=$("$PYTHON" -c 'import socket; s = socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1]); s.close()' 2>/dev/null)
    if [ -z "$PORT" ]; then
        echo "Could not find an available local port for the dashboard server." >&2
        return 1
    fi

    "$PYTHON" src/dashboard_server.py --directory "$DATA" --port "$PORT" &
    SERVER_PID=$!
    trap 'kill "$SERVER_PID" 2>/dev/null || true' EXIT INT TERM
    sleep 1
    if ! kill -0 "$SERVER_PID" 2>/dev/null; then
        wait "$SERVER_PID"
        STATUS=$?
        echo "Dashboard server failed to start (exit code $STATUS)." >&2
        return "$STATUS"
    fi

    URL="http://127.0.0.1:${PORT}/index.html"
    if command -v open >/dev/null 2>&1 && open "$URL"; then
        echo "Dashboard opened in your browser at $URL. Category edits save automatically."
    elif command -v xdg-open >/dev/null 2>&1 && xdg-open "$URL"; then
        echo "Dashboard opened in your browser at $URL. Category edits save automatically."
    else
        echo "Open $URL in your browser. Category edits save automatically."
    fi
    echo
    echo "Leave this window open while using the editable dashboard. Press Ctrl+C to stop."
    wait "$SERVER_PID"
}

# Rebuild and publish in one operation. Return a failing status if publishing
# fails, so unattended refreshes cannot report success with a stale online copy.
refresh() {
    build "$@"
    BUILD_STATUS=$?
    if [ "$BUILD_STATUS" -ne 0 ] && [ "$BUILD_STATUS" -ne 3 ]; then
        echo
        echo "Dashboard update failed (exit code $BUILD_STATUS)."
        echo "Review the message above, correct the issue, and run the update again."
        return "$BUILD_STATUS"
    fi
    echo
    if [ "$BUILD_STATUS" -eq 3 ]; then
        echo "Validated statements are saved. Some files need attention; see the import report."
    else
        echo "Dashboard update completed successfully."
    fi
    echo "Publishing the dashboard to Cloudflare..."
    if ! publish; then
        echo "Publishing failed; the online dashboard was not updated." >&2
        echo "Choose Publish from the menu to try again." >&2
        return 4
    fi
    echo "Dashboard published."
    return "$BUILD_STATUS"
}

update() {
    refresh "$@"
    REFRESH_STATUS=$?
    if [ "$BUILD_STATUS" -ne 0 ] && [ "$BUILD_STATUS" -ne 3 ]; then
        return "$BUILD_STATUS"
    fi
    if [ -f "$DATA/import_report.html" ] && command -v open >/dev/null 2>&1; then
        open "$DATA/import_report.html" || true
    fi
    # A publishing failure only affects the online copy; the local editor still opens.
    echo
    echo "Starting the local dashboard server with editable categories..."
    edit
    EDIT_STATUS=$?
    if [ "$REFRESH_STATUS" -ne 0 ]; then
        return "$REFRESH_STATUS"
    fi
    return "$EDIT_STATUS"
}

COMMAND="${1:-}"
[ "$#" -eq 0 ] || shift
PAUSE=0
if [ -z "$COMMAND" ]; then
    # Started by double-clicking: offer a menu and keep the window open at the end.
    PAUSE=1
    echo "Bank statement dashboard"
    echo
    echo "  1) Update   import new statements, publish, and open the editor"
    echo "  2) Publish  publish the current dashboard to Cloudflare"
    echo "  3) Edit     open the dashboard with editable categories"
    echo "  4) Import   select downloaded statement PDFs and update"
    echo "  5) Check    verify PDFs without importing them"
    echo
    printf "Choose 1, 2, 3, 4 or 5 [1]: "
    read -r CHOICE
    case "${CHOICE:-1}" in
        1) COMMAND=update ;;
        2) COMMAND=publish ;;
        3) COMMAND=edit ;;
        4) COMMAND=import ;;
        5) COMMAND=check ;;
        *) echo "Unknown choice: $CHOICE"; COMMAND=none ;;
    esac
fi

case "$COMMAND" in
    check) ;;
    refresh) sync --non-interactive ;;
    *) sync ;;
esac

case "$COMMAND" in
    update|refresh|build|publish|edit) "$COMMAND" "$@"; STATUS=$? ;;
    import) import_pdfs "$@"; STATUS=$? ;;
    check) check_pdfs "$@"; STATUS=$? ;;
    sync) STATUS=0 ;;
    none) STATUS=2 ;;
    *)
        echo "Usage: $0 [update|refresh|build|publish|edit|sync|import [PDF ...]|check [PDF ...]]" >&2
        STATUS=2
        ;;
esac

if [ "$COMMAND" = publish ] && [ "$STATUS" -eq 0 ]; then
    echo
    echo "Dashboard published."
fi
if [ "$PAUSE" -eq 1 ]; then
    echo
    printf "Press Return to close this window..."
    read -r _
fi
exit "$STATUS"
