# security-report add-on: known CVEs in the images of running Docker containers, scanned with
# Trivy (trivy.dev). Lists only CVEs that have a fix (an updated package exists somewhere), and
# says for each image what fixes them here: a newer version, a newer build of the same tag, a
# rebuild, or nothing yet. Newer images are scanned straight from the registry to see which of
# the CVEs they fix. Takes about 3 seconds per image, more the first time a new image is checked.
# Reads docker-scanner's results ($TMP/docker.json, from the Docker images section) to find each
# container's compose folder, service and newer versions; without them the advice is generic.
# A newer image still inside docker-scanner's -safe-days wait is recommended at once (UPGRADE NOW)
# when it fixes a remote CVE that is being exploited (on CISA's KEV list) or likely to be (EPSS at
# or above DOCKER_CVE_EPSS), and the container is public: a web server on this machine proxies to it,
# or Docker publishes one of its ports on all interfaces.
# Config (all optional):
#   DOCKER_CVE_SEVERITY   Trivy severities to report, comma-separated (default CRITICAL)
#   DOCKER_CVE_SKIP_PKGS  packages never reported, space-separated (default linux-libc-dev: kernel
#                         headers, which a container never runs)
#   DOCKER_CVE_ACCEPT     known CVEs you have decided to live with, one "image|CVE|reason" per
#                         line; image is a pattern such as mariadb:* (yellow, not in the subject)
#   DOCKER_CVE_LOCAL      what to do with CVEs only someone already on the machine can exploit
#                         (attack vector local or physical in every CVSS source): ignore (default:
#                         listed, but no action and not in the subject) or report
#   DOCKER_CVE_EPSS       EPSS score (0 to 1) from which a remote CVE counts as likely to be
#                         exploited (default 0.1, a 10% chance in the next 30 days)
#   DOCKER_CVE_PROXY_CONF web server config files to look for proxies to a container in, space-
#                         separated (default: /etc/caddy/Caddyfile, the Caddyfile of any running Caddy
#                         container, /etc/nginx/sites-enabled/*, /etc/apache2/sites-enabled/*)
#   TRIVY_CACHE_DIR       Trivy's database and cache folder (default: Trivy's own, ~/.cache/trivy)

# The fixable CVEs in an image, one "CVE<TAB>package<TAB>remote|local" line each. remote means
# some CVSS source gives a network (or adjacent) attack vector, or none gives a vector at all;
# local means every source that gives one says local or physical. $1 is an image ID (a local image)
# or a registry reference (scanned remotely, without pulling it into Docker).
docker_cve_scan() {
    local src=()
    [[ $1 == sha256:* ]] || src=(--image-src remote)
    trivy image "${DCVE_CACHE[@]}" "${src[@]}" --skip-db-update --scanners vuln --ignore-unfixed \
        --severity "$DCVE_SEV" --format json --quiet "$1" > "$TMP/trivy.json" 2>>"$TMP/errors" || return 1
    jq -r --arg skip " $DCVE_SKIP " '[.Results[]?.Vulnerabilities[]?
        | select(.PkgName as $p | $skip | contains(" " + $p + " ") | not)]
        | group_by(.VulnerabilityID)[]
        | ([.[].CVSS // {} | .[] | (.V40Vector, .V3Vector, .V2Vector) | strings
            | capture("AV:(?<v>[NALP])").v] | unique) as $av
        | (if ($av | length) == 0 or any($av[]; . == "N" or . == "A") then "remote" else "local" end) as $where
        | "\(.[0].VulnerabilityID)\t\(.[0].PkgName)\t\($where)"' "$TMP/trivy.json"
}

# "pkg: CVE (remote), CVE (local); pkg: CVE (remote)" from docker_cve_scan lines
docker_cve_by_pkg() {
    awk -F'\t' 'NF >= 2 { if (!($2 in c)) o[++n] = $2; c[$2] = c[$2] (c[$2] ? ", " : "") $1 (NF > 2 ? " (" $3 ")" : "") }
        END { for (i = 1; i <= n; i++) printf "%s%s: %s", (i > 1 ? "; " : ""), o[i], c[o[i]] }'
}

# The docker_cve_scan lines on stdin whose CVE is (with -v: is not) in file $1 (or $2 with -v)
docker_cve_in() {
    local v=0; [ "$1" = -v ] && { v=1; shift; }
    awk -F'\t' -v v=$v 'NR == FNR { if (NF >= 2) k[$1] = 1; next } NF >= 2 && (($1 in k) != v)' "$1" -
}

# "pkg, pkg" from docker_cve_scan lines
docker_cve_pkgs() { cut -f2 | awk 'NF && !s[$0]++' | paste -sd, | sed 's/,/, /g'; }

# Sets DCVE_HOT to "CVE<TAB>why" lines for the remote CVEs among the docker_cve_scan lines in $1
# that are being exploited (why: "on CISA's exploited list") or likely to be ("EPSS 34%"). The KEV
# list is fetched once per run, EPSS scores once per image.
docker_cve_hot() {
    local list
    DCVE_HOT=""
    list=$(awk -F'\t' '$3 == "remote" { print $1 }' <<< "$1" | sort -u | head -100)
    [ -n "$list" ] || return 0
    if [ ! -e "$TMP/kev.txt" ]; then
        : > "$TMP/kev.txt"
        # cisa.gov refuses some servers; CISA publishes the same file on GitHub
        if fetch https://www.cisa.gov/sites/default/files/feeds/known_exploited_vulnerabilities.json "$TMP/kev.json" ||
            fetch https://raw.githubusercontent.com/cisagov/kev-data/main/known_exploited_vulnerabilities.json "$TMP/kev.json"; then
            jq -r '.vulnerabilities[].cveID' "$TMP/kev.json" > "$TMP/kev.txt" 2>/dev/null
        fi
        [ -s "$TMP/kev.txt" ] || ERRORS+=("Docker image CVEs: could not fetch CISA's list of exploited CVEs")
    fi
    : > "$TMP/epss.tsv"
    if fetch "https://api.first.org/data/v1/epss?cve=$(paste -sd, <<< "$list")" "$TMP/epss.json"; then
        jq -r '.data[]? | "\(.cve)\t\(.epss)"' "$TMP/epss.json" > "$TMP/epss.tsv" 2>/dev/null
    else
        ERRORS+=("Docker image CVEs: could not fetch EPSS scores")
    fi
    DCVE_HOT=$(awk -F'\t' -v min="${DOCKER_CVE_EPSS:-0.1}" -v q="'" '
        FILENAME == ARGV[1] { kev[$1] = 1; next }
        FILENAME == ARGV[2] { epss[$1] = $2; next }
        $1 in kev { print $1 "\ton CISA" q "s exploited list"; next }
        ($1 in epss) && epss[$1] + 0 >= min + 0 { printf "%s\tEPSS %d%%\n", $1, epss[$1] * 100 + 0.5 }
    ' "$TMP/kev.txt" "$TMP/epss.tsv" - <<< "$list")
}

# "CVE-1 (on CISA's exploited list), CVE-2 (EPSS 34%)" from "CVE<TAB>why" lines
docker_cve_why() { awk -F'\t' 'NF == 2 { printf "%s%s (%s)", (n++ ? ", " : ""), $1, $2 }'; }

# The web server config files to search for proxies to containers, one per line
docker_cve_proxy_files() {
    local f c d
    if [ -n "${DOCKER_CVE_PROXY_CONF:-}" ]; then
        for f in $DOCKER_CVE_PROXY_CONF; do [ -r "$f" ] && echo "$f"; done; return 0
    fi
    for f in /etc/caddy/Caddyfile /etc/nginx/sites-enabled/* /etc/apache2/sites-enabled/*; do
        [ -f "$f" ] && [ -r "$f" ] && echo "$f"
    done
    # Caddy in a container: its Caddyfile, or the folder holding it, is mounted from the host.
    # Found by the mount, not the image name, which can be a bare image ID.
    for c in $(docker ps -q); do
        docker inspect -f '{{range .Mounts}}{{.Destination}}{{"\t"}}{{.Source}}{{"\n"}}{{end}}' "$c"
    done | while IFS=$'\t' read -r d f; do
        case $d in
            /etc/caddy/Caddyfile) [ -r "$f" ] && echo "$f" ;;
            /etc/caddy) [ -r "$f/Caddyfile" ] && echo "$f/Caddyfile" ;;
        esac
    done
}

# Sets DCVE_PUBLIC to how the containers named in $1 (comma-separated) can be reached from
# outside: the sites whose proxy points at a container (by its port published on the loopback
# address, its name, or its compose service), and ports Docker publishes on all interfaces.
# Empty when there are none.
docker_cve_public() {
    local name ip port re="" names="" out=""
    local -a ns
    DCVE_PUBLIC=""
    IFS=', ' read -ra ns <<< "$1"
    # Bracket expressions instead of backslashes: the pattern goes to awk unchanged
    for name in "${ns[@]}"; do
        [ -n "$name" ] || continue
        names+="${names:+|}${name//./[.]}"
        [ -n "${CSVC[$name]:-}" ] && names+="|${CSVC[$name]//./[.]}"
        for port in ${CPORTS[$name]:-}; do
            ip=${port%=*} port=${port##*=}
            case $ip in
                127.*|::1) re+="${re:+|}"'(127[.]0[.]0[.]1|localhost|[[]::1[]]):'"$port"'([^0-9]|$)' ;;
                *) out+="${out:+, }port $port open on all interfaces" ;;
            esac
        done
    done
    [ -n "$names" ] && re+="${re:+|}"'(^|[[:space:]/])('"$names"')(:[0-9]+)?([[:space:]/]|$)'
    if [ -n "$re" ] && [ -n "$DCVE_PROXY_FILES" ]; then
        # Caddy: a site is the address before { at the top level; nginx and Apache: server_name
        # or ServerName. A match outside any site names the file.
        name=$(RE="$re" awk '
            FNR == 1 { depth = 0; site = ""; caddy = (FILENAME ~ /Caddyfile|\.caddy$/) }
            { line = $0; sub(/(^|[[:space:]])#.*/, "", line) }
            caddy && depth == 0 && line ~ /\{[[:space:]]*$/ {
                h = line; sub(/\{[[:space:]]*$/, "", h); gsub(/^[[:space:]]+|[[:space:]]+$/, "", h)
                site = (h ~ /^\(/) ? "" : h }
            !caddy && line ~ /^[[:space:]]*(server_name|ServerName)[[:space:]]/ {
                h = line; sub(/^[[:space:]]*[A-Za-z_]+[[:space:]]+/, "", h); sub(/[[:space:]]*;.*/, "", h); site = h }
            line ~ /(reverse_proxy|proxy_pass|ProxyPass|^[[:space:]]*to[[:space:]])/ && line ~ ENVIRON["RE"] {
                k = (site != "" ? site : FILENAME); if (!(k in seen)) { seen[k] = 1; printf "%s%s", (n++ ? ", " : ""), k } }
            caddy { o = gsub(/\{/, "{", line); c = gsub(/\}/, "}", line); depth += o - c; if (depth < 0) depth = 0 }
        ' $DCVE_PROXY_FILES 2>/dev/null)
        [ -n "$name" ] && out="$name${out:+, $out}"
    fi
    DCVE_PUBLIC=$out
}

section_docker_cves() {
    DCVE_SEV=${DOCKER_CVE_SEVERITY:-CRITICAL} DCVE_SKIP=${DOCKER_CVE_SKIP_PKGS-linux-libc-dev} DCVE_CACHE=()
    local sev=${DCVE_SEV,,} n id name line pat c reason cve pkg where why open acc loc n_loc=0 n_bad=0 n_wait=0 n_clean=0 n_acc=0
    local wd svc img label nopen pkgs who cand cand_why left fixed advice cmd kind
    local d s ref tag running rec status nb note file dfile newest pushed safe ports hot hotfix where_cell
    [ -n "${TRIVY_CACHE_DIR:-}" ] && DCVE_CACHE=(--cache-dir "$TRIVY_CACHE_DIR")
    section "Docker image CVEs"
    if ! command -v trivy >/dev/null; then
        table_start '    %-14s %s' "Status|Detail"; row "ERROR" "trivy is not installed"; table_end
        ERRORS+=("Docker image CVEs: trivy is not installed"); return 0
    fi
    if ! trivy image --download-db-only "${DCVE_CACHE[@]}" --quiet 2>>"$TMP/errors"; then
        table_start '    %-14s %s' "Status|Detail"; row "ERROR" "could not update Trivy's database"; table_end
        ERRORS+=("Docker image CVEs: could not update Trivy's database"); return 0
    fi
    # docker-scanner's view of each compose service, keyed by "folder<US>service"
    declare -A SC=()
    if [ -s "$TMP/docker.json" ]; then
        while IFS=$US read -r d s line; do SC[$d$US$s]=$line; done < <(jq -r '.images[]? | [
                (.file // "" | sub("/[^/]*$"; "")), .image.service // "",
                ((.image.registry // "") + "/" + (.image.name // "")), .image.tag // "",
                (.running_resolved_version // .running_version // ""), .recommended_version // "",
                .status // "", (.newer_build_available // false | tostring), .recommendation_note // "",
                .file // "", .dockerfile // ""
            ] | map(tostring | gsub("[\u001f\n]"; " ")) | join("\u001f")' "$TMP/docker.json" 2>/dev/null)
    fi
    # Running containers grouped by image ID (a tag can move on to a newer build), with the
    # compose folder and service of the first one that docker-scanner knows
    # Per container: its compose service and published ports ("hostip=port ..."), to see if it is public
    declare -A NAMES=() LABEL=() WHERE=() CSVC=() CPORTS=()
    local fmt='{{.Image}}{{"\t"}}{{.Config.Image}}{{"\t"}}{{index .Config.Labels "com.docker.compose.project.working_dir"}}{{"\t"}}{{index .Config.Labels "com.docker.compose.service"}}{{"\t"}}{{range $p, $b := .NetworkSettings.Ports}}{{range $b}}{{.HostIp}}={{.HostPort}} {{end}}{{end}}'
    while IFS=$'\t' read -r name id line wd svc ports; do
        NAMES[$id]+="${NAMES[$id]:+, }$name"; LABEL[$id]=${LABEL[$id]:-$line}
        CSVC[$name]=$svc CPORTS[$name]=$ports
        [ -z "${WHERE[$id]:-}" ] && [ -n "$wd" ] && [ -n "${SC[$wd$US$svc]:-}" ] && WHERE[$id]=$wd$US$svc
    done < <(docker ps --format '{{.Names}}' | while read -r name; do
        printf '%s\t%s\n' "$name" "$(docker inspect -f "$fmt" "$name")"
    done)
    DCVE_PROXY_FILES=$(docker_cve_proxy_files | sort -u | tr '\n' ' ')
    table_start '    %-14s %-42s %-22s %-60s %s' "Status|Image|Containers|Fixable CVEs|What to do" notes-below
    for id in $(for id in "${!LABEL[@]}"; do printf '%s\t%s\n' "${LABEL[$id]}" "$id"; done | sort | cut -f2); do
        img=${LABEL[$id]}
        if ! line=$(docker_cve_scan "$id"); then
            if ! docker image inspect "$id" >/dev/null 2>&1; then
                # Removed (rebuilt or pruned) after the container started; nothing left to scan
                row "NOT VERIFIED" "$img" "${NAMES[$id]}" "not scanned" "The image this container runs (${id:7:12}) is no longer in Docker, so it can't be scanned. It was removed after the container started, usually by a rebuild of $img. Recreating the container (docker compose up -d) switches it to the build $img points to now: make sure that's the one you want first."
                report_warn "Docker image CVEs: ${NAMES[$id]} runs an image Docker no longer has"
                continue
            fi
            row "ERROR" "$img" "${NAMES[$id]}" "scan failed" ""
            ERRORS+=("Docker image CVEs: could not scan $img"); continue
        fi
        open="" acc="" loc=""
        while IFS=$'\t' read -r cve pkg where; do
            [ -n "$cve" ] || continue
            why=""
            while IFS='|' read -r pat c reason; do
                [ "$c" = "$cve" ] && [[ $img == $pat ]] && { why=$reason; break; }
            done <<< "${DOCKER_CVE_ACCEPT:-}"
            if [ -n "$why" ]; then acc+="${acc:+; }$cve ($pkg): $why"
            elif [ "$where" = local ] && [ "${DOCKER_CVE_LOCAL:-ignore}" = ignore ]; then loc+="$cve"$'\t'"$pkg"$'\t'"$where"$'\n'
            else open+="$cve"$'\t'"$pkg"$'\t'"$where"$'\n'; fi
        done <<< "$line"
        if [ -n "$acc" ]; then row "IGNORED" "$img" "${NAMES[$id]}" "accepted: $acc" ""; n_acc=$((n_acc + 1)); fi
        if [ -n "$loc" ]; then
            row "LOCAL ONLY" "$img" "${NAMES[$id]}" "$(docker_cve_by_pkg <<< "$loc")" "Exploitable only by someone already running code on this machine or in the container, so not listed under What to do. A newer image clears it in time."
            n_loc=$((n_loc + 1))
        fi
        if [ -z "$open" ]; then [ -z "$acc$loc" ] && n_clean=$((n_clean + 1)); continue; fi

        nopen=$(grep -c . <<< "$open") pkgs=$(docker_cve_pkgs <<< "$open")
        who="${NAMES[$id]} ($img)"
        cand="" cand_why="" advice="" cmd="" kind=bad d="" s="" dfile="" line="" left="" fixed="" label=""
        # Exploited or likely to be, and reachable from outside
        docker_cve_hot "$open"; hot=$DCVE_HOT
        docker_cve_public "${NAMES[$id]}"
        where_cell="${NAMES[$id]}; ${DCVE_PUBLIC:+public: $DCVE_PUBLIC}"
        [ -n "$DCVE_PUBLIC" ] || where_cell+="not public"
        if [ -n "${WHERE[$id]:-}" ]; then
            IFS=$US read -r d s <<< "${WHERE[$id]}"
            IFS=$US read -r ref tag running rec status nb note file dfile <<< "${SC[${WHERE[$id]}]}"
            ref=${ref#docker.io/}; ref=${ref#library/}
            newest="" pushed="" safe=""
            [[ $note =~ newest\ is\ ([^,]+),\ pushed\ (.+)\ ago\;\ waiting\ for\ -safe-days\ ([0-9]+) ]] &&
                newest=${BASH_REMATCH[1]} pushed=${BASH_REMATCH[2]} safe=${BASH_REMATCH[3]}
            if [ -n "$dfile" ]; then
                # Built here: the packages come from the base image in the FROM line, and from the build
                advice="Built here from $dfile. Rebuild it on a fresh base image to pick up the fixed packages."
                [ "$status" = upgrade ] && advice="Built here from $dfile. Set its FROM line to $rec, then rebuild."
                cmd="cd $d && docker compose build --pull $s && docker compose up -d $s"
            elif [ "$status" = upgrade ] && [ -n "$rec" ]; then
                cand=$rec cand_why="upgrade"
            elif [ "$nb" = true ]; then
                cand=$tag cand_why="build"
            elif [ -n "$newest" ]; then
                cand=$newest cand_why="waiting"
            fi
        fi
        if [ -n "$cand" ]; then
            # Which of the open CVEs are still in the newer image
            if left=$(docker_cve_scan "$ref:$cand"); then
                left=$(docker_cve_in <(printf '%s\n' "$left") <<< "$open")
                fixed=$(docker_cve_in -v <(printf '%s\n' "$left") <<< "$open")
                if [ -z "$fixed" ]; then line=""   # it has them all: no way out
                elif [ -z "$left" ]; then line="It fixes all of them."
                else line="It fixes $(docker_cve_pkgs <<< "$fixed"); $(docker_cve_pkgs <<< "$left") stays open until a later image."
                fi
            else
                line="It may fix them; the check of it failed."
                ERRORS+=("Docker image CVEs: could not scan $ref:$cand to see what it fixes")
            fi
            if [ -z "$line" ]; then
                cand_why=none line="$cand is out but has all of them too."
            fi
            case $cand_why in
                upgrade)
                    advice="Upgrade $s to $cand in $file (the Docker images section lists it too). $line"
                    cmd="cd $d && docker compose pull $s && docker compose up -d $s" ;;
                build)
                    advice="A newer build of $tag is out. Pull it. $line"
                    cmd="cd $d && docker compose pull $s && docker compose up -d $s" ;;
                waiting)
                    hotfix=""
                    [ -n "$hot" ] && [ -n "$fixed" ] && hotfix=$(docker_cve_in <(printf '%s\n' "$fixed") <<< "$hot")
                    if [ -n "$hotfix" ] && [ -n "$DCVE_PUBLIC" ]; then
                        # The known risk outweighs the wait's protection against a bad release
                        label="UPGRADE NOW"
                        advice="Upgrade now, without waiting for $cand to be $safe days old (pushed $pushed ago): it fixes $(docker_cve_why <<< "$hotfix"), and ${NAMES[$id]} is public ($DCVE_PUBLIC). Set the tag to $cand in $file, then run the command. $line"
                        cmd="cd $d && docker compose pull $s && docker compose up -d $s"
                    else
                        advice="Nothing to do yet. $cand is out, but it was pushed $pushed ago; upgrade once it is $safe days old, when the Docker images section says UPGRADE. $line"
                        kind=warn
                    fi ;;
            esac
        fi
        if [ -z "$advice" ] && [ -n "$d" ]; then
            advice="Nothing to do yet: no newer $ref image fixes them.${line:+ $line} The fixed packages have to come from the image's maintainers in a new release; this clears when one is out and you upgrade. To stop seeing it, accept it in DOCKER_CVE_ACCEPT."
            kind=warn
        elif [ -z "$advice" ]; then
            advice="Not part of a compose project that docker-scanner checks, so no newer version was looked up. Pull a newer version of the image and recreate the container(s), or rebuild a locally built image with --pull."
        fi
        if [ -n "$hot" ] && [ -z "$label" ]; then
            if [ "$kind" = bad ]; then
                advice+=" Exploited or likely to be: $(docker_cve_why <<< "$hot"). Do it today."
            elif [ -n "$DCVE_PUBLIC" ]; then
                # No image fixes it, and it is reachable: only access can be limited
                kind=bad
                advice="No image fixes $(docker_cve_why <<< "$hot") yet, and ${NAMES[$id]} is public ($DCVE_PUBLIC). Limit who can reach it (for example basic_auth in its Caddy site, or a VPN) or stop it until the image's maintainers release a fixed one.${line:+ $line}"
            else
                advice+=" Exploited or likely to be: $(docker_cve_why <<< "$hot"). Nothing outside reaches ${NAMES[$id]}, so waiting is fine."
            fi
        fi
        [ -n "$label" ] || { label="SECURITY"; [ "$kind" = warn ] && label="WAITING FOR FIX"; }
        # Mark the exploited ones in the CVE list
        line=$(awk -F'\t' -v OFS='\t' 'NR == FNR { if (NF == 2) h[$1] = $2; next } NF >= 3 { if ($1 in h) $3 = $3 ", " h[$1]; print }' \
            <(printf '%s\n' "$hot") - <<< "$open")
        row "$label" "$img" "$where_cell" "$(docker_cve_by_pkg <<< "$line")" "$advice"
        n=$(grep -c $'\tremote$' <<< "$open")
        if [ "$n" = "$nopen" ]; then n="$nopen remote $sev CVE(s)"; else n="$nopen $sev CVE(s), $n of them remote,"; fi
        add_action "$kind" "$who has $n in $pkgs. $advice" "$cmd"
        if [ "$kind" = bad ]; then n_bad=$((n_bad + 1)); else n_wait=$((n_wait + 1)); fi
    done
    [ $((n_bad + n_wait + n_acc + n_loc)) -eq 0 ] && row "OK" "-" "-" "no fixable $sev CVEs" ""
    table_end
    para "$n_clean of ${#LABEL[@]} running image(s) have no $sev CVEs with a fix. A fix means a fixed package exists; it reaches you only in a newer image or a rebuild. Each CVE says remote (exploitable over the network) or local (only by someone already on the machine), and whether it is being exploited (on CISA's KEV list) or likely to be (EPSS ${DOCKER_CVE_EPSS:-0.1} or more). Public means a web server here proxies to the container, or Docker publishes a port on all interfaces. SECURITY: do the step listed. UPGRADE NOW: a newer image fixes an exploited remote CVE in a public container, so don't wait out the safe days. WAITING FOR FIX: no image with the fix is ready yet; nothing to do. LOCAL ONLY: local CVEs only, not acted on. Accepted CVEs are set in DOCKER_CVE_ACCEPT."
    [ $n_bad -gt 0 ] && report_bad "$n_bad image(s) with $sev CVEs you can fix now"
    [ $n_wait -gt 0 ] && report_warn "$n_wait image(s) with $sev CVEs waiting for a fixed image"
    return 0
}
register_section section_docker_cves
