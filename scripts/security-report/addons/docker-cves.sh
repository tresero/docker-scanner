# security-report add-on: known CVEs in the images of running Docker containers, scanned with
# Trivy (trivy.dev). Lists only CVEs that have a fix (an updated package exists), so every row
# is something a newer or rebuilt image can solve. Takes about 3 seconds per image.
# Config (all optional):
#   DOCKER_CVE_SEVERITY   Trivy severities to report, comma-separated (default CRITICAL)
#   DOCKER_CVE_SKIP_PKGS  packages never reported, space-separated (default linux-libc-dev: kernel
#                         headers, which a container never runs)
#   DOCKER_CVE_ACCEPT     known CVEs you have decided to live with, one "image|CVE|reason" per
#                         line; image is a pattern such as mariadb:* (yellow, not in the subject)
#   TRIVY_CACHE_DIR       Trivy's database and cache folder (default: Trivy's own, ~/.cache/trivy)
section_docker_cves() {
    local sev=${DOCKER_CVE_SEVERITY:-CRITICAL} skip=${DOCKER_CVE_SKIP_PKGS-linux-libc-dev}
    local cache=() id name cves line pat c reason cve why open acc n_bad=0 n_clean=0 n_acc=0
    [ -n "${TRIVY_CACHE_DIR:-}" ] && cache=(--cache-dir "$TRIVY_CACHE_DIR")
    section "Docker image CVEs"
    if ! command -v trivy >/dev/null; then
        table_start '    %-14s %s' "Status|Detail"; row "ERROR" "trivy is not installed"; table_end
        ERRORS+=("Docker image CVEs: trivy is not installed"); return 0
    fi
    if ! trivy image --download-db-only "${cache[@]}" --quiet 2>>"$TMP/errors"; then
        table_start '    %-14s %s' "Status|Detail"; row "ERROR" "could not update Trivy's database"; table_end
        ERRORS+=("Docker image CVEs: could not update Trivy's database"); return 0
    fi
    # Running containers grouped by image ID (a tag can move on to a newer build)
    declare -A NAMES=() LABEL=()
    while IFS=$'\t' read -r name id line; do
        NAMES[$id]+="${NAMES[$id]:+, }$name"; LABEL[$id]=${LABEL[$id]:-$line}
    done < <(docker ps --format '{{.Names}}' | while read -r name; do
        printf '%s\t%s\t%s\n' "$name" "$(docker inspect -f '{{.Image}}' "$name")" "$(docker inspect -f '{{.Config.Image}}' "$name")"
    done)
    table_start '    %-14s %-38s %s' "Status|Image|Fixable CVEs"
    for id in $(for id in "${!LABEL[@]}"; do printf '%s\t%s\n' "${LABEL[$id]}" "$id"; done | sort | cut -f2); do
        if ! trivy image "${cache[@]}" --skip-db-update --scanners vuln --ignore-unfixed --severity "$sev" \
                --format json --quiet "$id" > "$TMP/trivy.json" 2>>"$TMP/errors"; then
            row "ERROR" "${LABEL[$id]}" "scan failed (containers: ${NAMES[$id]})"
            ERRORS+=("Docker image CVEs: could not scan ${LABEL[$id]}"); continue
        fi
        # One line per CVE: id, then "package version -> fixed"
        cves=$(jq -r --arg skip " $skip " '[.Results[]?.Vulnerabilities[]?
                | select(.PkgName as $p | $skip | contains(" " + $p + " ") | not)]
                | group_by(.VulnerabilityID)[]
                | "\(.[0].VulnerabilityID)\t\(.[0].PkgName) \(.[0].InstalledVersion) -> \(.[0].FixedVersion)"' "$TMP/trivy.json")
        if [ $? -ne 0 ]; then
            row "ERROR" "${LABEL[$id]}" "could not read the scan result (containers: ${NAMES[$id]})"
            ERRORS+=("Docker image CVEs: could not read the scan of ${LABEL[$id]}"); continue
        fi
        open="" acc=""
        while IFS=$'\t' read -r cve line; do
            [ -n "$cve" ] || continue
            why=""
            while IFS='|' read -r pat c reason; do
                [ "$c" = "$cve" ] && [[ ${LABEL[$id]} == $pat ]] && { why=$reason; break; }
            done <<< "${DOCKER_CVE_ACCEPT:-}"
            if [ -n "$why" ]; then acc+="${acc:+; }$cve ($line): $why"
            else open+="${open:+; }$cve ($line)"; fi
        done <<< "$cves"
        if [ -n "$open" ]; then
            row "SECURITY" "${LABEL[$id]}" "$open (containers: ${NAMES[$id]})"
            add_action bad "Update the image ${LABEL[$id]} (containers: ${NAMES[$id]}): fixable $sev CVE(s) $open. Pull a newer version, or rebuild a locally built image with --pull."
            n_bad=$((n_bad + 1))
        fi
        if [ -n "$acc" ]; then row "IGNORED" "${LABEL[$id]}" "accepted: $acc"; n_acc=$((n_acc + 1)); fi
        [ -z "$open$acc" ] && n_clean=$((n_clean + 1))
    done
    [ $((n_bad + n_acc)) -eq 0 ] && row "OK" "-" "no fixable $sev CVEs"
    table_end
    para "$n_clean of ${#LABEL[@]} running image(s) have no fixable $sev CVEs. Only CVEs with a fix are listed; accepted ones are set in DOCKER_CVE_ACCEPT."
    [ $n_bad -gt 0 ] && report_bad "$n_bad image(s) with fixable $sev CVEs"
    return 0
}
register_section section_docker_cves
