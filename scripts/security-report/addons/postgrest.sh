# security-report add-on: PostgREST installed as a release binary.
# Compares the installed version with the newest GitHub release in its major version
# (older majors still get releases); a newer major is mentioned in the notes. "security"
# or a CVE in the notes of a newer release in the branch makes it a security update.
# Config: POSTGREST_BIN, the binary's path (it prints its version with --version).
hostapp_postgrest() {
    local bin=${POSTGREST_BIN:-} cur new="" sec=no br top notes v s
    if [ -z "$bin" ]; then ERRORS+=("PostgREST add-on: set POSTGREST_BIN in the config"); return 0; fi
    cur=$("$bin" --version 2>/dev/null | grep -oE '[0-9]+(\.[0-9]+)+' | head -1)
    br=${cur%%.*} notes="branch $br (github.com/PostgREST/postgrest/releases)"
    if [ -n "$cur" ] && fetch "https://api.github.com/repos/PostgREST/postgrest/releases?per_page=50" "$TMP/postgrest.json"; then
        new=$(jq -r --arg b "v$br." '.[] | select(.prerelease | not) | .tag_name | select(startswith($b)) | ltrimstr("v")' "$TMP/postgrest.json" 2>/dev/null | sort -V | tail -1)
        top=$(jq -r '.[] | select(.prerelease | not) | .tag_name | ltrimstr("v")' "$TMP/postgrest.json" 2>/dev/null | sort -V | tail -1)
        [ -n "$top" ] && [ "${top%%.*}" != "$br" ] && dpkg --compare-versions "$top" gt "$cur" && notes="$notes; newer major: $top"
        if [ -n "$new" ] && dpkg --compare-versions "$new" gt "$cur"; then
            while read -r v s; do
                dpkg --compare-versions "$v" gt "$cur" && [ "$s" = true ] && sec=yes
            done < <(jq -r --arg b "v$br." '.[] | select(.prerelease | not) | select(.tag_name | startswith($b)) | "\(.tag_name | ltrimstr("v")) \((.body // "") | test("(?i)security|CVE-"))"' "$TMP/postgrest.json" 2>/dev/null)
        fi
    fi
    hostapp_row PostgREST "$cur" "$new" "$sec" "$notes"
}
register_hostapp hostapp_postgrest
