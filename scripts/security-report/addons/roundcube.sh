# security-report add-on: Roundcube installed from the release tarball.
# Compares the installed version with the newest non-prerelease in its branch on GitHub;
# "security" in the notes of a release newer than the installed one makes it a security update.
# Config: ROUNDCUBE_DIR, the install folder (holds program/include/iniset.php).
hostapp_roundcube() {
    local dir=${ROUNDCUBE_DIR:-} cur new="" sec=no br v s
    if [ -z "$dir" ]; then ERRORS+=("Roundcube add-on: set ROUNDCUBE_DIR in the config"); return 0; fi
    cur=$(grep -oP "RCMAIL_VERSION', '\K[0-9.]+" "$dir"/program/include/iniset.php 2>/dev/null)
    br=${cur%.*}
    if [ -n "$cur" ] && fetch "https://api.github.com/repos/roundcube/roundcubemail/releases?per_page=30" "$TMP/rc.json"; then
        new=$(jq -r --arg b "$br" '.[] | select(.prerelease | not) | .tag_name | select(startswith($b + "."))' "$TMP/rc.json" 2>/dev/null | sort -V | tail -1)
        if [ -n "$new" ] && dpkg --compare-versions "$new" gt "$cur"; then
            while read -r v s; do
                dpkg --compare-versions "$v" gt "$cur" && [ "$s" = true ] && sec=yes
            done < <(jq -r --arg b "$br" '.[] | select(.prerelease | not) | select(.tag_name | startswith($b + ".")) | "\(.tag_name) \((.body // "") | test("(?i)security"))"' "$TMP/rc.json" 2>/dev/null)
        fi
    fi
    hostapp_row Roundcube "$cur" "$new" "$sec" "branch $br (github.com/roundcube/roundcubemail/releases)"
}
register_hostapp hostapp_roundcube
