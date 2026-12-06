# security-report add-on: CiviCRM installed from the release tarball.
# Compares the installed version with the newest stable release on latest.civicrm.org
# (each branch is supported only until the next). A newer release flagged security, or
# whose release message mentions security (the flag is sometimes missing, as for
# 6.20.4), makes it a security update. Config: CIVICRM_DIR, the folder holding
# xml/version.xml (WordPress, Drupal) or core/xml/version.xml (Standalone).
hostapp_civicrm() {
    local dir=${CIVICRM_DIR:-} cur new="" sec=no br st="" v s
    if [ -z "$dir" ]; then ERRORS+=("CiviCRM add-on: set CIVICRM_DIR in the config"); return 0; fi
    cur=$(grep -ohP '<version_no>\K[0-9.]+' "$dir"/xml/version.xml "$dir"/core/xml/version.xml 2>/dev/null | head -1)
    br=${cur%.*}
    if [ -n "$cur" ] && fetch "https://latest.civicrm.org/versions.json" "$TMP/civi.json"; then
        new=$(jq -r '.[] | select(.status == "stable") | .releases[].version' "$TMP/civi.json" 2>/dev/null | sort -V | tail -1)
        st=$(jq -r --arg b "$br" '.[$b].status // "unknown"' "$TMP/civi.json" 2>/dev/null)
        while read -r v s; do
            dpkg --compare-versions "$v" gt "$cur" && [ "$s" = true ] && sec=yes
        done < <(jq -r '.[].releases[] | "\(.version) \(if (.security | tostring) == "true" or ((.message // "") | test("security"; "i")) then "true" else "" end)"' "$TMP/civi.json" 2>/dev/null)
    fi
    hostapp_row CiviCRM "$cur" "$new" "$sec" "branch $br is ${st:-unknown} (latest.civicrm.org; civicrm.org/blog lists security releases)"
}
register_hostapp hostapp_civicrm
