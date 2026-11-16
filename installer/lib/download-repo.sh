# download-repo.sh
#
# Shared helpers that download and install the AIPrivateSearch repository zip.
#
# This file is INCLUDED AT BUILD TIME into the generated launcher scripts by
# build-install-app.sh and build-manager-app.sh (via $(cat ...) inside their unquoted
# heredocs), so the installer and the manager always use identical logic. It is plain
# bash 3.2 shell (the macOS system bash), NOT a template: write `$` normally here, with
# no escaping. Keep it free of double quotes inside any text that could reach an
# AppleScript dialog.
#
# Why it exists. The repository zip is ~30 MB and GitHub serves it as a streamed archive:
# no Content-Length and no resume (a Range request returns the whole file again). On a slow
# link (about 35 KB/s was measured on a remote machine) the download takes half an hour. The
# previous code deleted the working installation BEFORE downloading, ran curl without
# --fail/timeouts/retry, never verified the zip, and carried on installing after errors.
#
# Contract:
#   download_repo_zip URL DEST [ATTEMPTS]   -> 0 only if DEST is a complete, valid zip
#   install_repo_from_zip ZIP APP_SUPPORT    -> 0 only if the new tree is in place; an existing
#                                               installation is left untouched or restored on failure

# Tunables. Each can be overridden from the environment (used by the test suite).
REPO_ZIP_URL_DEFAULT="https://github.com/brucetroutman-gmail/AIPrivateSearch-master/archive/refs/heads/main.zip"
REPO_ZIP_TOP_DIR="AIPrivateSearch-master-main"
# A real archive is tens of MB; HTML error pages and truncated bodies are far smaller.
REPO_ZIP_MIN_BYTES="${REPO_ZIP_MIN_BYTES:-1000000}"
# Abort only if the link STALLS (below ~1 KB/s for this long), never because it is merely slow.
REPO_DL_SPEED_TIME="${REPO_DL_SPEED_TIME:-120}"
REPO_DL_CONNECT_TIMEOUT="${REPO_DL_CONNECT_TIMEOUT:-30}"
REPO_DL_RETRY_DELAY="${REPO_DL_RETRY_DELAY:-5}"

# verify_repo_zip FILE
# Succeeds only if FILE exists, is plausibly sized, and every entry passes the zip CRC check
# (this is what catches a download that was cut off part-way).
verify_repo_zip() {
    local file="$1" size
    [ -f "$file" ] || return 1
    size=$(stat -f%z "$file" 2>/dev/null || echo 0)
    [ "$size" -ge "$REPO_ZIP_MIN_BYTES" ] || return 1
    unzip -tq "$file" >/dev/null 2>&1
}

# download_repo_zip URL DEST [ATTEMPTS]
# Downloads URL to DEST, verifying it, retrying from scratch on failure (the archive cannot
# be resumed). Leaves nothing behind at DEST on failure.
download_repo_zip() {
    local url="$1" dest="$2" max="${3:-3}" attempt=1 rc=0
    while [ "$attempt" -le "$max" ]; do
        rm -f "$dest"
        echo "📥 Download attempt $attempt of $max (about 30 MB; this can take a while on a slow connection, please keep this window open)..."
        # --fail: an HTTP error is a failure instead of a saved error page.
        # --speed-limit/--speed-time: give up only if the transfer stalls.
        curl -L --fail --connect-timeout "$REPO_DL_CONNECT_TIMEOUT" \
             --speed-limit 1024 --speed-time "$REPO_DL_SPEED_TIME" \
             -o "$dest" "$url"
        rc=$?
        if [ "$rc" -eq 0 ] && verify_repo_zip "$dest"; then
            echo "✅ Download verified ($(stat -f%z "$dest" 2>/dev/null || echo 0) bytes)"
            return 0
        fi
        if [ "$rc" -eq 0 ]; then
            echo "⚠️  The download finished but the file is incomplete or corrupt"
        else
            echo "⚠️  Download failed (curl exit code $rc)"
        fi
        rm -f "$dest"
        attempt=$((attempt + 1))
        if [ "$attempt" -le "$max" ]; then
            echo "⏳ Retrying in $REPO_DL_RETRY_DELAY seconds..."
            sleep "$REPO_DL_RETRY_DELAY"
        fi
    done
    return 1
}

# install_repo_from_zip ZIP APP_SUPPORT
# Extracts ZIP into a staging folder, checks it looks like the app, and only then swaps it
# in as APP_SUPPORT/repo/aiprivatesearch. The previous installation is kept aside until the
# swap succeeds and is put back if anything goes wrong.
install_repo_from_zip() {
    local zip="$1" root="$2"
    local stage="$root/.repo-staging"
    local dest="$root/repo/aiprivatesearch"
    local old="$root/repo/aiprivatesearch.previous"

    rm -rf "$stage"
    mkdir -p "$stage" "$root/repo" || return 1

    if ! unzip -q "$zip" -d "$stage"; then
        echo "❌ Failed to extract the repository zip"
        rm -rf "$stage"
        return 1
    fi

    if [ ! -f "$stage/$REPO_ZIP_TOP_DIR/package.json" ] || [ ! -d "$stage/$REPO_ZIP_TOP_DIR/server" ]; then
        echo "❌ The downloaded repository does not have the expected structure"
        rm -rf "$stage"
        return 1
    fi

    rm -rf "$old"
    if [ -d "$dest" ]; then
        if ! mv "$dest" "$old"; then
            echo "❌ Could not set the existing installation aside"
            rm -rf "$stage"
            return 1
        fi
    fi

    if ! mv "$stage/$REPO_ZIP_TOP_DIR" "$dest"; then
        echo "❌ Could not move the new version into place"
        if [ -d "$old" ] && mv "$old" "$dest"; then
            echo "↩️  Previous installation restored"
        fi
        rm -rf "$stage"
        return 1
    fi

    rm -rf "$old" "$stage"
    return 0
}
