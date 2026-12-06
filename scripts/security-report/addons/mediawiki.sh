# security-report add-on: MediaWiki installed from the release tarball.
# Compares the installed version with the newest tarball in its branch on
# releases.wikimedia.org. Config: MEDIAWIKI_DIR, the install folder (holds includes/Defines.php).
hostapp_mediawiki() {
    local dir=${MEDIAWIKI_DIR:-} cur new="" br
    if [ -z "$dir" ]; then ERRORS+=("MediaWiki add-on: set MEDIAWIKI_DIR in the config"); return 0; fi
    cur=$(grep -oP "MW_VERSION', '\K[0-9.]+" "$dir"/includes/Defines.php 2>/dev/null)
    br=${cur%.*}
    if [ -n "$cur" ] && fetch "https://releases.wikimedia.org/mediawiki/$br/" "$TMP/mw.html"; then
        new=$(grep -oE "mediawiki-${br//./\\.}\.[0-9]+\.tar\.gz\"" "$TMP/mw.html" | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' | sort -V | tail -1)
    fi
    hostapp_row MediaWiki "$cur" "$new" no "branch $br; point releases usually include security fixes (see RELEASE-NOTES-$br)"
}
register_hostapp hostapp_mediawiki
